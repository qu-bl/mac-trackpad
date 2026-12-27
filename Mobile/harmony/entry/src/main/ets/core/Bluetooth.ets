import { preferences } from '@kit.ArkData';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { ble, constant } from '@kit.ConnectivityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { sameBytes, validPair } from './Wire';

const SERVICE = '533DCA70-F64B-4E22-9B69-0E2F7CB91C30';
const CHANNEL = '533DCA72-F64B-4E22-9B69-0E2F7CB91C30';

// Keep the permission decision and rejected candidates across reconnect attempts.
// Link only creates a Bluetooth transport after an actual USB enrollment.
export class BluetoothAccess {
  private requested: boolean = false;
  private rejected: Map<string, number> = new Map();

  async allowed(ctx: common.UIAbilityContext): Promise<boolean> {
    if (!canIUse('SystemCapability.Communication.Bluetooth.Core') ||
      !canIUse('SystemCapability.Security.CryptoFramework.Rand') ||
      !canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey') ||
      !canIUse('SystemCapability.Security.CryptoFramework.Mac') ||
      !canIUse('SystemCapability.Security.CryptoFramework.Cipher')) return false;
    const manager = abilityAccessCtrl.createAtManager();
    const status = manager.checkAccessTokenSync(ctx.applicationInfo.accessTokenId, 'ohos.permission.ACCESS_BLUETOOTH');
    if (status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) return true;
    if (this.requested) return false;
    this.requested = true;
    // Check the grant first, so enabling Bluetooth in Settings always takes effect.
    const choices = preferences.getPreferencesSync(ctx, { name: 'pad_permissions' });
    if (choices.getSync('asked_bluetooth', false) === true) return false;
    choices.putSync('asked_bluetooth', true);
    choices.flush().catch(() => {});
    const result = await manager.requestPermissionsFromUser(ctx, ['ohos.permission.ACCESS_BLUETOOTH']);
    return result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  }

  reject(id: string): void {
    this.rejected.set(id, Date.now() + 15000);
  }

  eligible(id: string): boolean {
    const now = Date.now();
    this.rejected.forEach((until: number, device: string) => {
      if (until <= now) this.rejected.delete(device);
    });
    return !this.rejected.has(id);
  }
}

async function derive(key: cryptoFramework.SymKey, label: string, client: Uint8Array,
  server: Uint8Array): Promise<Uint8Array> {
  const prefix = new util.TextEncoder().encodeInto(label);
  const message = new Uint8Array(prefix.length + 32);
  message.set(prefix);
  message.set(client, prefix.length);
  message.set(server, prefix.length + 16);
  const mac = cryptoFramework.createMac('SHA256');
  await mac.init(key);
  await mac.update({ data: message });
  return (await mac.doFinal()).data;
}

// Service advertisements are only hints. Only the Mac with the key transferred
// over USB can authenticate the fresh challenge. No key is sent over BLE.
export class Bluetooth {
  private access: BluetoothAccess;
  private up: () => void;
  private down: () => void;
  private device: ble.GattClientDevice | null = null;
  private channel: ble.BLECharacteristic | null = null;
  private session: cryptoFramework.SymKey | null = null;
  private sequence: number = 0;
  private mtu: number = 23;
  private mtuReady: (() => void) | null = null;
  private scanning: boolean = false;
  private connecting: boolean = false;
  private closed: boolean = false;
  private limit: number = -1;
  private pending: Promise<void> = Promise.resolve();
  private found: (items: ble.ScanResult[]) => void = () => {};

  constructor(access: BluetoothAccess, up: () => void, down: () => void) {
    this.access = access;
    this.up = up;
    this.down = down;
  }

  async start(ctx: common.UIAbilityContext, pair: Uint8Array): Promise<void> {
    try {
      if (!validPair(pair) || !(await this.access.allowed(ctx))) {
        this.fail();
        return;
      }
      if (this.closed) return;
      this.limit = setTimeout(() => this.fail(), 10000);
      this.found = (items: ble.ScanResult[]): void => {
        if (this.closed || !this.scanning) return;
        const candidate = items.find((item: ble.ScanResult) => this.access.eligible(item.deviceId));
        if (candidate) this.connect(candidate.deviceId, pair.slice(32));
      };
      ble.on('BLEDeviceFind', this.found);
      this.scanning = true;
      ble.startBLEScan([{ serviceUuid: SERVICE }], { dutyMode: ble.ScanDuty.SCAN_MODE_BALANCED });
    } catch {
      this.fail();
    }
  }

  private stopScan(): void {
    if (!this.scanning) return;
    this.scanning = false;
    try { ble.off('BLEDeviceFind', this.found); } catch {}
    try { ble.stopBLEScan(); } catch {}
  }

  private connect(id: string, secret: Uint8Array): void {
    this.stopScan();
    clearTimeout(this.limit);
    this.limit = setTimeout(() => {
      this.access.reject(id);
      this.fail();
    }, 8500);
    try {
      const device = ble.createGattClientDevice(id);
      this.device = device;
      device.on('BLEMtuChange', (mtu: number) => {
        if (mtu >= 23) this.mtu = Math.min(mtu, 185);
        this.mtuReady?.();
      });
      device.on('BLEConnectionStateChange', (state: ble.BLEConnectionChangeState) => {
        if (this.closed) return;
        if (state.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
          this.fail();
        } else if (state.state === constant.ProfileConnectionState.STATE_CONNECTED && !this.connecting) {
          this.connecting = true;
          this.authenticate(device, id, secret);
        }
      });
      device.connect();
    } catch {
      this.fail();
    }
  }

  private async authenticate(device: ble.GattClientDevice, id: string, secret: Uint8Array): Promise<void> {
    try {
      // Older devices keep the default ATT MTU. In that case the stack handles
      // the long read and encrypted writes use the smaller negotiated fragments.
      await new Promise<void>((resolve) => {
        const timer = setTimeout(resolve, 850);
        this.mtuReady = (): void => {
          clearTimeout(timer);
          resolve();
        };
        try { device.setBLEMtuSize(185); } catch { this.mtuReady(); }
      });
      this.mtuReady = null;
      if (this.closed) return;
      const services = await device.getServices();
      const service = services.find((item: ble.GattService) => item.serviceUuid.toUpperCase() === SERVICE);
      const channel = service?.characteristics.find((item: ble.BLECharacteristic) =>
        item.characteristicUuid.toUpperCase() === CHANNEL);
      if (!channel) throw new Error('No compatible channel');
      const client = (await cryptoFramework.createRandom().generateRandom(16)).data;
      const hello = new Uint8Array(17);
      hello[0] = 1;
      hello.set(client, 1);
      if (this.closed) return;
      channel.characteristicValue = hello.buffer as ArrayBuffer;
      await device.writeCharacteristicValue(channel, ble.GattWriteType.WRITE);
      if (this.closed) return;
      const response = new Uint8Array((await device.readCharacteristicValue(channel)).characteristicValue);
      if (response.length !== 32) throw new Error('Invalid challenge response');
      const server = response.slice(0, 16);
      const key = await cryptoFramework.createSymKeyGenerator('HMAC').convertKey({ data: secret });
      const proof = await derive(key, 'pad1-auth', client, server);
      if (!sameBytes(proof.slice(0, 16), response.slice(16))) throw new Error('Unknown host');
      const data = await derive(key, 'pad1-data', client, server);
      const session = await cryptoFramework.createSymKeyGenerator('AES256').convertKey({ data: data });
      if (this.closed) return;
      clearTimeout(this.limit);
      this.channel = channel;
      this.session = session;
      this.up();
    } catch {
      if (!this.closed) this.access.reject(id);
      this.fail();
    } finally {
      secret.fill(0);
    }
  }

  write(frames: Uint8Array): Promise<void> {
    // stop() may enqueue a release while a regular write is pending.
    this.pending = this.pending.then(() => this.encryptAndWrite(frames));
    return this.pending;
  }

  private async encryptAndWrite(frames: Uint8Array): Promise<void> {
    const device = this.device;
    const channel = this.channel;
    const session = this.session;
    if (this.closed || !device || !channel || !session || this.sequence >= 0xffffffff ||
      !frames.length || frames.length > 72 || frames.length % 9 !== 0) throw new Error('Invalid BLE write');
    const nonce = new Uint8Array(12);
    new DataView(nonce.buffer).setUint32(8, this.sequence, false);
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec', iv: { data: nonce }, aad: { data: new Uint8Array(0) },
      authTag: { data: new Uint8Array(16) }
    };
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, session, params);
    const sealed = (await cipher.doFinal({ data: frames })).data;
    if (sealed.length !== frames.length + 16) throw new Error('Invalid encrypted packet');
    const size = this.mtu - 4;
    for (let start = 0; start < sealed.length; start += size) {
      if (this.closed) throw new Error('Closed');
      const part = sealed.slice(start, start + size);
      const fragment = new Uint8Array(part.length + 1);
      fragment[0] = start + size < sealed.length ? 2 : 3;
      fragment.set(part, 1);
      channel.characteristicValue = fragment.buffer as ArrayBuffer;
      await device.writeCharacteristicValue(channel, ble.GattWriteType.WRITE);
    }
    this.sequence++;
  }

  private fail(): void {
    if (this.closed) return;
    this.close();
    this.down();
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    clearTimeout(this.limit);
    this.mtuReady?.();
    this.stopScan();
    const device = this.device;
    this.device = null;
    this.channel = null;
    this.session = null;
    if (!device) return;
    try { device.off('BLEConnectionStateChange'); } catch {}
    try { device.off('BLEMtuChange'); } catch {}
    try { device.disconnect(); } catch {}
    try { device.close(); } catch {}
  }
}
