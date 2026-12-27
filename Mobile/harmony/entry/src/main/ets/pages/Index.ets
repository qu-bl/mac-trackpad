import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { preferences } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { OfflineVoice, VoiceStatus } from '../core/OfflineVoice';
import { Link, ConnectionEvent } from '../core/Link';
import { Point, command, contacts } from '../core/Wire';
import { Box, Insets, posture, split } from '../core/Display';

const REPO: string = 'https://github.com/qu-bl/mac-trackpad';
const MAC_DOWNLOAD: string = 'https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg';
const PAGES: string[] = [REPO, REPO + '/blob/main/docs/privacy.md'];

interface Request {
  type: string;
  key?: string;
  enabled?: boolean;
  phase?: string;
  x?: number;
  y?: number;
  points?: Point[];
  text?: string;
  url?: string;
}

class DeviceEvent {
  type: string = 'device';
  platform: string = 'harmony';
  tablet: boolean = false;
  fold: string = 'none';
  division: Box | null = null;
  insets: Insets = { top: 0, bottom: 0, left: 0, right: 0 };
  completed: boolean = false;
}

class Notice {
  type: string = 'notice';
  message: string;
  constructor(message: string) {
    this.message = message;
  }
}

class Active {
  type: string = 'active';
  active: boolean;
  constructor(value: boolean) {
    this.active = value;
  }
}

// No native handles, host credentials, clipboard reads or arbitrary URLs are exposed.
class NativePort {
  private callback: (request: Request) => void;
  constructor(callback: (request: Request) => void) {
    this.callback = callback;
  }
  post(raw: string): void {
    if (typeof raw !== 'string' || !raw || raw.length > 2048) return;
    try {
      const request = JSON.parse(raw) as Request;
      if (request && typeof request.type === 'string') this.callback(request);
    } catch {}
  }
}

@Entry
@Component
struct Index {
  private controller: webview.WebviewController = new webview.WebviewController();
  private port: NativePort = new NativePort((req: Request) => this.handle(req));
  private ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
  private openingQianji: boolean = false;
  private win: window.Window | null = null;
  private requestGuard: boolean = false;
  private connected: boolean = false;
  private guarding: boolean = false;
  private guardQueue: Promise<void> = Promise.resolve();

  // System-owned gestures may remain available in split screen or desktop mode.
  // Serialize requests so a late enable cannot outlive a disconnect or background.
  private updateGuard(): void {
    const win = this.win;
    const enabled = this.requestGuard && this.visible && this.connected && !this.disposed;
    if (!win || enabled === this.guarding) return;
    this.guarding = enabled;
    this.guardQueue = this.guardQueue.then(async () => {
      try { await win.setGestureBackEnabled(!enabled); } catch {}
      try { await win.setSpecificSystemBarEnabled('navigationIndicator', !enabled, false); } catch {}
    });
  }

  private prefs: preferences.Preferences | null = null;
  private done: boolean = false;
  private visible: boolean = true;
  private page: boolean = false;
  private disposed: boolean = false;
  private refresh: number = -1;
  private lastGeometry: string = '';
  private lastPulse: number = 0;
  private transport: Link = new Link(this.ctx, (info: ConnectionEvent) => this.connection(info),
    (message: string) => this.post(new Notice(message)));
  private route: string = 'offline';
  private voice: OfflineVoice = new OfflineVoice((status: VoiceStatus) => this.post(status),
    (message: string) => this.post(new Notice(message)),
    (frames: Uint8Array[]) => this.visible && this.connected && this.requestGuard && this.transport.sendText(frames));
  private visibilityListener: (active: boolean) => void = (active: boolean) => this.setVisible(active);
  private foldListener: (status: display.FoldStatus) => void = () => this.resize();
  private displayListener: (id: number) => void = () => this.resize();
  private sizeListener: (size: window.Size) => void = () => this.resize();

  aboutToAppear(): void {
    this.disposed = false;
    try {
      this.prefs = preferences.getPreferencesSync(this.ctx, { name: 'pad_v1' });
      this.done = this.prefs.getSync('guide', false) === true;
    } catch {}
    this.ctx.eventHub.on('padVisibility', this.visibilityListener);
    try { display.on('foldStatusChange', this.foldListener); } catch {}
    try { display.on('change', this.displayListener); } catch {}
    this.attach();
  }

  private async attach(): Promise<void> {
    try {
      const win = await window.getLastWindow(this.ctx);
      if (this.disposed) return;
      this.win = win;
      this.updateGuard();
      win.on('windowSizeChange', this.sizeListener);
      if (this.page) this.transport.publish();
      this.resize();
    } catch {}
  }

  aboutToDisappear(): void {
    this.setVisible(false);
    this.disposed = true;
    clearTimeout(this.refresh);
    this.ctx.eventHub.off('padVisibility', this.visibilityListener);
    try { display.off('foldStatusChange', this.foldListener); } catch {}
    try { display.off('change', this.displayListener); } catch {}
    try { this.win?.off('windowSizeChange', this.sizeListener); } catch {}
    this.win = null;
  }

  private setVisible(active: boolean): void {
    if (this.disposed || this.visible === active) return;
    this.visible = active;
    this.updateGuard();
    if (active) {
      this.resize();
      if (this.page) this.transport.start();
    } else {
      this.voice.cancel();
      this.transport.stop();
    }
    this.post(new Active(active));
  }

  private async connection(info: ConnectionEvent): Promise<void> {
    if (!info.connected || info.route !== this.route) this.voice.cancel();
    this.route = info.route;
    this.connected = info.connected && info.paired;
    this.updateGuard();
    this.post(info);
    try { await this.win?.setWindowKeepScreenOn(this.visible && info.connected); } catch {}
  }

  private async post(payload: Object): Promise<void> {
    if (!this.page || this.disposed) return;
    const value = JSON.stringify(payload);
    try {
      await this.controller.runJavaScript('if(typeof window.padEvent==="function"){window.padEvent(' + value + ')}');
    } catch {}
  }

  private resize(): void {
    if (!this.page || this.disposed) return;
    this.measure();
    clearTimeout(this.refresh);
    // The fold and rotation callback can precede final viewport insets.
    this.refresh = setTimeout(() => this.measure(), 180);
  }

  private measure(): void {
    if (!this.page || this.disposed) return;
    const out = new DeviceEvent();
    out.completed = this.done;
    out.tablet = deviceInfo.deviceType === 'tablet';
    try {
      const d = display.getDefaultDisplaySync();
      const density = d.densityPixels > 0 ? d.densityPixels : 1;
      const box: Box = { x: 0, y: 0, width: d.width, height: d.height };
      const foldable = display.isFoldable();
      out.fold = posture(foldable, foldable ? display.getFoldStatus() : 0);
      if (foldable) out.tablet = false;
      const win = this.win;
      if (win) {
        const rect = win.getWindowProperties().windowRect;
        box.x = rect.left;
        box.y = rect.top;
        box.width = rect.width;
        box.height = rect.height;
        this.inset(out.insets, win, window.AvoidAreaType.TYPE_CUTOUT, density);
        this.inset(out.insets, win, window.AvoidAreaType.TYPE_SYSTEM, density);
        this.inset(out.insets, win, window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR, density);
      }
      const cuts: Box[] = [];
      if (out.fold === 'flat' || out.fold === 'half') {
        try {
          for (const r of display.getCurrentFoldCreaseRegion().creaseRects) {
            cuts.push({ x: r.left, y: r.top, width: r.width, height: r.height });
          }
        } catch {}
      }
      out.division = split(out.fold, cuts, d.width, d.height, d.rotation, box, density);
    } catch {}
    const encoded = JSON.stringify(out);
    if (this.lastGeometry === encoded) return;
    this.lastGeometry = encoded;
    this.post(out);
  }

  private inset(insets: Insets, win: window.Window, type: window.AvoidAreaType, density: number): void {
    try {
      const area = win.getWindowAvoidArea(type);
      insets.top = Math.max(insets.top, area.topRect.height / density);
      insets.left = Math.max(insets.left, area.leftRect.width / density);
      insets.bottom = Math.max(insets.bottom, area.bottomRect.height / density);
      insets.right = Math.max(insets.right, area.rightRect.width / density);
    } catch {}
  }

  private connectedPage(): void {
    if (this.disposed) return;
    this.page = true;
    this.lastGeometry = '';
    this.resize();
    this.post(new Active(this.visible));
    if (this.visible) this.transport.start();
  }

  private handle(req: Request): void {
    if (this.disposed) return;
    if (req.type === 'ready') {
      // Do not make a synchronous call back into a running JS proxy.
      setTimeout(() => this.connectedPage(), 0);
      return;
    }
    if (!this.page || !this.visible) return;
    switch (req.type) {
      case 'send':
        if (typeof req.key === 'string') this.transport.send(command(req.key, req.x, req.y));
        break;
      case 'contacts':
        if (req.points) this.transport.send(contacts(req.points));
        break;
      case 'completed':
        this.done = true;
        this.saveGuide();
        break;
      case 'copy':
        if (req.text === MAC_DOWNLOAD) this.copyMacDownload();
        break;
      case 'link':
        if (req.url && PAGES.includes(req.url)) this.visit(req.url);
        break;
      case 'haptic':
        this.pulse();
        break;
      case 'voice':
        if (req.phase === 'start' && this.connected && this.requestGuard) this.voice.start(this.ctx);
        else if (req.phase === 'finish') this.voice.finish();
        else this.voice.cancel();
        break;
      case 'gestureGuard':
        this.requestGuard = req.enabled === true;
        if (!this.requestGuard) this.voice.cancel();
        this.updateGuard();
        break;
      case 'qianji':
        this.openQianji();
        break;
    }
  }

  private async saveGuide(): Promise<void> {
    try {
      this.prefs?.putSync('guide', true);
      await this.prefs?.flush();
    } catch {
      this.post(new Notice('本次可继续使用。下次打开可能会重新显示教学。'));
    }
  }

  private async copyMacDownload(): Promise<void> {
    try {
      const clip = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, MAC_DOWNLOAD);
      await pasteboard.getSystemPasteboard().setData(clip);
    } catch {
      this.post(new Notice('复制失败，请稍后重试。'));
    }
  }

  private async openQianji(): Promise<void> {
    if (this.openingQianji) return;
    this.openingQianji = true;
    const bundleName: string = 'com.bolin.one';
    try {
      await this.ctx.startAbility({ bundleName, moduleName: 'entry', abilityName: 'EntryAbility' });
    } catch {
      if (!this.visible || !this.page || this.disposed) return;
      try {
        await this.ctx.startAbility({
          action: 'ohos.want.action.appdetail',
          uri: 'store://appgallery.huawei.com/app/detail?id=' + bundleName
        });
      } catch {
        if (this.visible) this.post(new Notice('暂时无法打开千机百变，请在应用市场搜索「千机百变」。'));
      }
    } finally {
      this.openingQianji = false;
    }
  }

  private async visit(url: string): Promise<void> {
    try { await this.ctx.openLink(url, { appLinkingOnly: false }); }
    catch { this.post(new Notice('暂时无法打开此链接。')); }
  }

  private async pulse(): Promise<void> {
    if (Date.now() - this.lastPulse < 40) return;
    this.lastPulse = Date.now();
    try { await vibrator.startVibration({ type: 'time', duration: 9 }, { usage: 'touch' }); } catch {}
  }

  build() {
    Stack() {
      Web({ src: $rawfile('pad/index.html'), controller: this.controller })
        .width('100%').height('100%')
        .backgroundColor(Color.Black)
        .javaScriptAccess(true)
        .javaScriptProxy({ object: this.port, name: 'PadNative', methodList: ['post'], controller: this.controller })
        .domStorageAccess(true)
        .zoomAccess(false)
        .fileAccess(false)
        .onlineImageAccess(false)
        .blockNetwork(true)
        .onOverrideUrlLoading((request: WebResourceRequest) => {
          const url = request.getRequestUrl();
          return !(url.startsWith('resource://') && url.endsWith('/pad/index.html'));
        })
        .onPageEnd(() => this.connectedPage())
    }
    .width('100%').height('100%')
    .backgroundColor(Color.Black)
    .expandSafeArea([SafeAreaType.SYSTEM, SafeAreaType.CUTOUT], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END])
  }
}
