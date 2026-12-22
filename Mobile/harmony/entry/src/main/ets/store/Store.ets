import { common } from '@kit.AbilityKit';
import { iap } from '@kit.IAPKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { APP_ID, SKU, ENVIRONMENT } from './StoreConfig';
import { Order, verifyReceipt } from './Receipt';

const NON_CONSUMABLE = iap.ProductType.NONCONSUMABLE;
const CANCELLED: number = 1001860000;
const OWNED: number = 1001860051;
const UNKNOWN: string = '暂时无法确认购买结果。请先继续使用，稍后恢复购买。';

export class StoreEvent {
  type: string = 'store';
  state: string;
  price: string;
  message: string;
  verified: boolean = false;
  freshPurchase: boolean = false;
  restored: boolean = false;
  paid: boolean = false;
  order: string = '';
  constructor(state: string, price: string = '', message: string = '') {
    this.state = state;
    this.price = price;
    this.message = message;
  }
}

// A signed receipt can belong to a different application or product. Validate
// both before making it eligible for delivery. A revoked purchase has no grant.
export function eligible(order: Order, now: number): boolean {
  if (ENVIRONMENT === 'OFF' || !APP_ID || !order || order.environment !== ENVIRONMENT ||
    order.applicationId !== APP_ID || String(order.productType) !== '1') {
    throw new Error('IAP identity');
  }
  if (order.productId !== SKU) return false;
  if (order.revocationTime !== undefined || order.purchaseOrderRevocationReasonCode !== undefined) return false;
  if (typeof order.purchaseToken !== 'string' || !order.purchaseToken ||
    typeof order.purchaseOrderId !== 'string' || !order.purchaseOrderId || order.purchaseOrderId.length > 256 ||
    !Number.isSafeInteger(order.purchaseTime) || order.purchaseTime <= 0 || order.purchaseTime > now + 300000 ||
    !Number.isSafeInteger(order.price) || order.price < 0 || typeof order.currency !== 'string' ||
    !/^[A-Z]{3}$/.test(order.currency)) throw new Error('Incomplete purchase');
  return true;
}

export class Store {
  private ctx: common.UIAbilityContext;
  private notify: (event: StoreEvent) => void;
  private foreground: () => boolean;
  private busy: boolean = false;
  private last: StoreEvent = new StoreEvent('checking');
  private deferred: StoreEvent | null = null;
  private lastCheck: number = 0;
  private finished: string = '';

  constructor(ctx: common.UIAbilityContext, notify: (event: StoreEvent) => void, foreground: () => boolean) {
    this.ctx = ctx;
    this.notify = notify;
    this.foreground = foreground;
  }

  private publish(event: StoreEvent): void {
    this.last = new StoreEvent(event.state, event.price, event.message);
    this.last.verified = event.verified;
    if (this.foreground()) {
      this.notify(event);
    } else {
      this.deferred = event;
    }
  }

  resume(force: boolean = false): void {
    if (!this.foreground()) return;
    if (this.deferred !== null) {
      const event = this.deferred;
      this.deferred = null;
      this.notify(event);
      return;
    }
    // The checkout window can trigger a second ready event and foreground.
    // Do not replace an in-flight checkout with an old entitlement snapshot.
    if (this.busy) return;
    if (!force && Date.now() - this.lastCheck < 1500) {
      this.notify(this.last);
      return;
    }
    this.perform('refresh');
  }

  private async productPrice(): Promise<string> {
    const request: iap.QueryProductsParameter = { productType: NON_CONSUMABLE, productIds: [SKU] };
    const items = await iap.queryProducts(this.ctx, request);
    const item = items.find((p: iap.Product) => p.id === SKU && p.type === NON_CONSUMABLE);
    if (!item || !Number.isSafeInteger(item.microPrice) || item.microPrice <= 0) return '';
    return (item.localPrice || item.price || '').trim();
  }

  private async current(): Promise<Order | null> {
    const request: iap.QueryPurchasesParameter = {
      productType: NON_CONSUMABLE, queryType: iap.PurchaseQueryType.CURRENT_ENTITLEMENT
    };
    const cursors: Set<string> = new Set<string>();
    while (cursors.size < 100) {
      const page = await iap.queryPurchases(this.ctx, request);
      if (!Array.isArray(page.purchaseDataList)) throw new Error('Incomplete purchase list');
      for (const data of page.purchaseDataList) {
        const order = await verifyReceipt(data);
        if (eligible(order, Date.now())) return order;
      }
      const next = page.continuationToken;
      if (!next) return null;
      if (cursors.has(next)) throw new Error('Repeated purchase cursor');
      cursors.add(next);
      request.continuationToken = next;
    }
    throw new Error('Incomplete purchase history');
  }

  private async grant(order: Order, id: string = '', start: number = 0): Promise<void> {
    const event = new StoreEvent('unlocked', this.last.price);
    event.verified = true;
    event.restored = !id;
    event.paid = order.price > 0;
    // The nonce is unique to an explicit button tap. A background refresh,
    // restoration, sandbox order or zero-price grant cannot start the animation.
    if (id && order.developerPayload === id && order.environment === 'NORMAL' &&
        event.paid && order.purchaseTime >= start && order.purchaseOrderId !== this.finished) {
      event.order = id; // never expose a purchase token, receipt or order ID to the page
      event.freshPurchase = true;
    }
    this.publish(event);
    if (order.finishStatus === '1' || order.needFinish === false || this.finished === order.purchaseOrderId) return;
    const delivery: iap.FinishPurchaseParameter = {
      productType: NON_CONSUMABLE, purchaseToken: order.purchaseToken, purchaseOrderId: order.purchaseOrderId
    };
    try {
      await iap.finishPurchase(this.ctx, delivery);
      this.finished = order.purchaseOrderId;
    } catch {
      // Query CURRENT_ENTITLEMENT on next foreground and retry undelivered orders.
    }
  }

  private async checkout(price: string): Promise<void> {
    const start = Date.now();
    const nonce = util.generateRandomUUID(true);
    const request: iap.PurchaseParameter = {
      productId: SKU, productType: NON_CONSUMABLE, developerPayload: nonce
    };
    let errorCode: number = 0;
    try {
      const result = await iap.createPurchase(this.ctx, request);
      const order = await verifyReceipt(result.purchaseData);
      if (!eligible(order, Date.now()) || order.developerPayload !== nonce) throw new Error('Checkout mismatch');
      await this.grant(order, nonce, start);
      return;
    } catch (e) {
      errorCode = (e as BusinessError).code;
    }
    // Never start a second purchase after a cancel, already-owned or ambiguous result.
    try {
      const found = await this.current();
      if (found) {
        await this.grant(found);
        return;
      }
    } catch {
      this.publish(new StoreEvent('pending', price, UNKNOWN));
      return;
    }
    if (errorCode === CANCELLED) this.publish(new StoreEvent('free', price, '已取消购买。'));
    else this.publish(new StoreEvent('pending', price, errorCode === OWNED ? '正在核对已购项目，请稍后恢复购买。' : UNKNOWN));
  }

  async perform(operation: string): Promise<void> {
    if (this.busy || !this.foreground()) return;
    if (operation !== 'refresh' && operation !== 'buy' && operation !== 'restore') return;
    if (!APP_ID || ENVIRONMENT === 'OFF') {
      this.publish(new StoreEvent('unavailable'));
      return;
    }
    this.busy = true;
    const previous = this.last;
    if (operation === 'refresh') this.publish(new StoreEvent('checking', previous.price));
    try {
      // Check ownership again immediately before presenting a system checkout.
      const owned = await this.current();
      if (owned) {
        await this.grant(owned);
        return;
      }
      const price = await this.productPrice();
      if (!price) {
        this.publish(new StoreEvent('unavailable'));
      } else if (operation === 'buy' && previous.state === 'free' &&
          previous.price === price && this.foreground()) {
        await this.checkout(price);
      } else {
        const msg = operation === 'restore' ? '没有找到购买记录。' :
          (operation === 'buy' ? '价格或购买状态已更新，请重新确认。' : '');
        this.publish(new StoreEvent('free', price, msg));
      }
    } catch {
      if (operation === 'refresh' || !previous.price) this.publish(new StoreEvent('unavailable'));
      else this.publish(new StoreEvent('pending', previous.price, UNKNOWN));
    } finally {
      this.busy = false;
      this.lastCheck = Date.now();
    }
  }
}
