import { common } from '@kit.AbilityKit';
import { usbManager } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { linuxHello, enrollment, sameBytes } from './Wire';
import { savedPair, savePair } from './Credential';
import { WiFi } from './Discovery';
import { Bluetooth, BluetoothAccess } from './Bluetooth';

export class ConnectionEvent {
  type: string = 'connection';
  connected: boolean = false;
  paired: boolean = false;
  route: string = 'offline';
  host: string = '';
}

// Only one writer owns the active route. Delayed USB completions, stale DNS
// callbacks and stale timers never upgrade a superseded connection.
export class Link {
  private ctx: common.UIAbilityContext;
  private event: (info: ConnectionEvent) => void;
  private notice: (message: string) => void;
  private pair: Uint8Array | null = null;
  private current: number = 0;
  private active: boolean = false;
  private ready: boolean = false;
  private timer: number = -1;
  private nextUSB: number = 0;
  private nextWiFi: number = 0;
  private nextBluetooth: number = 0;
  private bluetooth: Bluetooth | null = null;
  private bluetoothAccess: BluetoothAccess = new BluetoothAccess();
  private asked: boolean = false;
  private checking: boolean = false;
  private usb: usbManager.USBAccessoryHandle | null = null;
  private wifi: WiFi | null = null;
  private linux: boolean = false;
  private route: string = 'offline';
  private backlog: Uint8Array[] = [];
  private writing: boolean = false;
  private generation: number = 0;
  private lastSend: number = 0;
  private writingSince: number = 0;

  constructor(ctx: common.UIAbilityContext, event: (info: ConnectionEvent) => void,
    notice: (message: string) => void) {
    this.ctx = ctx;
    this.event = event;
    this.notice = notice;
  }

  start(): void {
    if (this.active) {
      this.publish();
      return;
    }
    this.active = true;
    this.ready = false;
    const id = ++this.current;
    this.load(id);
  }

  private async load(id: number): Promise<void> {
    const pair = this.pair ?? await savedPair();
    if (!this.active || this.current !== id) return;
    this.pair = pair;
    this.nextBluetooth = Date.now() + 5000;
    this.ready = true;
    this.publish();
    this.timer = setInterval(() => this.tick(), 200);
    this.tick();
  }

  publish(): void {
    const info = new ConnectionEvent();
    info.paired = this.linux || this.pair !== null;
    info.route = this.route;
    info.connected = this.route !== 'offline';
    info.host = this.linux ? 'Linux' : info.paired ? 'Mac' : '';
    this.event(info);
  }

  private async remember(pair: Uint8Array): Promise<void> {
    if (this.pair && sameBytes(pair, this.pair)) return;
    this.pair = pair.slice();
    try {
      await savePair(pair);
    } catch {
      this.notice('已连接，但无法记住这台电脑。下次使用时请插入数据线。');
    }
  }

  private tick(): void {
    if (!this.active || !this.ready) return;
    const now = Date.now();
    if (this.writing && now - this.writingSince > 1700) this.failedWrite();
    if (this.route !== 'offline' && now - this.lastSend >= 370) {
      this.send(new Uint8Array([8, 0, 0, 0, 0, 0, 0, 0, 0]));
    }
    if (!this.checking && !this.usb && now >= this.nextUSB) this.scanUSB(this.current);
    if (!this.pair || this.route === 'usb') return;
    // Keep discovering Wi-Fi while on BLE. Only an authenticated route can take
    // over, and a pending USB handshake never interrupts a working connection.
    if (!this.wifi && now >= this.nextWiFi) this.scanWiFi(this.pair);
    if (!this.checking && !this.usb && !this.bluetooth && this.route === 'offline' && now >= this.nextBluetooth) this.scanBluetooth(this.pair);
  }

  private async scanUSB(id: number): Promise<void> {
    this.nextUSB = Date.now() + 950;
    this.checking = true;
    let handle: usbManager.USBAccessoryHandle | null = null;
    let watchdog = -1;
    try {
      if (!canIUse('SystemCapability.USB.USBManager')) return;
      const list = usbManager.getAccessoryList();
      const accessory = list.find((device: usbManager.USBAccessory) =>
        device.manufacturer === 'BolinLab' && device.product === 'MacTrackpadUSBProbe' && device.version === '1');
      if (!accessory) {
        this.asked = false;
        return;
      }
      if (!usbManager.hasAccessoryRight(accessory)) {
        if (this.asked) return;
        this.asked = true;
        if (!(await usbManager.requestAccessoryRight(accessory))) return;
      }
      if (!this.active || this.current !== id) return;
      const opened = usbManager.openAccessory(accessory);
      handle = opened;
      this.usb = opened;
      watchdog = setTimeout(() => {
        if (this.usb === opened && this.route !== 'usb') this.closeUSB();
      }, 3000);
      const data = new ArrayBuffer(16384);
      const count = await fs.read(opened.accessoryFd, data);
      if (!this.active || this.current !== id || this.usb !== opened) return;
      const hello = new Uint8Array(data, 0, count);
      const pair = enrollment(hello);
      this.linux = linuxHello(hello);
      if (!this.linux && !pair) {
        this.closeUSB();
        return;
      }
      if (pair) this.remember(pair);
      this.change('usb');
      this.closeWiFi();
      this.closeBluetooth();
      this.send(new Uint8Array([8, 0, 0, 0, 0, 0, 0, 0, 0]));
    } catch {
      if (handle && this.usb === handle) this.closeUSB();
      this.nextUSB = Date.now() + 1500;
    } finally {
      clearTimeout(watchdog);
      this.checking = false;
    }
  }

  private scanWiFi(value: Uint8Array): void {
    const searching = new WiFi(this.ctx, value, () => {
      if (this.wifi !== searching || !this.active || this.route === 'usb') return;
      this.change('wifi');
      this.closeBluetooth();
      this.send(new Uint8Array([8, 0, 0, 0, 0, 0, 0, 0, 0]));
    }, () => {
      if (this.wifi !== searching) return;
      this.closeWiFi();
    });
    this.wifi = searching;
    searching.start();
  }

  private scanBluetooth(value: Uint8Array): void {
    const searching = new Bluetooth(this.bluetoothAccess, () => {
      if (this.bluetooth !== searching || !this.active || this.route !== 'offline') return;
      this.change('bluetooth');
      this.send(new Uint8Array([8, 0, 0, 0, 0, 0, 0, 0, 0]));
    }, () => {
      if (this.bluetooth === searching) this.closeBluetooth();
    });
    this.bluetooth = searching;
    searching.start(this.ctx, value);
  }

  private change(next: string): void {
    if (next !== 'usb') this.linux = false;
    this.route = next;
    this.generation++;
    this.writing = false;
    this.backlog = [];
    this.publish();
  }

  sendText(frames: Uint8Array[]): boolean {
    if (!this.active || this.route === 'offline' || frames.length + this.backlog.length > 76) return false;
    for (const frame of frames) this.send(frame);
    return true;
  }

  send(frame: Uint8Array | null): void {
    if (!frame || !this.active || this.route === 'offline' || frame.length !== 9) return;
    if (this.backlog.length >= 80) {
      if (frame[0] === 1 || frame[0] === 2 || frame[0] === 23) return;
      // Never drop a key-up or a drag release and leave the Mac pressed.
      this.failedWrite();
      return;
    }
    this.backlog.push(frame);
    if (!this.writing) this.flush(this.generation);
  }

  private async flush(id: number): Promise<void> {
    this.writing = true;
    try {
      while (id === this.generation && this.active && this.backlog.length > 0) {
        const frame = this.backlog.shift();
        if (!frame) break;
        this.writingSince = Date.now();
        if (this.route === 'usb' && this.usb) {
          const count = await fs.write(this.usb.accessoryFd, frame.buffer);
          if (count !== 9) throw new Error('Incomplete USB frame');
        } else if (this.route === 'wifi' && this.wifi) {
          await this.wifi.write(frame);
        } else if (this.route === 'bluetooth' && this.bluetooth) {
          // Amortize GATT write acknowledgments without delaying the first frame.
          const rest = this.backlog.splice(0, 7);
          const frames = new Uint8Array((1 + rest.length) * 9);
          frames.set(frame);
          for (let i = 0; i < rest.length; i++) frames.set(rest[i], (i + 1) * 9);
          await this.bluetooth.write(frames);
        } else {
          throw new Error('No route');
        }
        if (id === this.generation) this.lastSend = Date.now();
      }
    } catch {
      if (id === this.generation) this.failedWrite();
    } finally {
      if (id === this.generation) this.writing = false;
    }
  }

  private failedWrite(): void {
    if (this.route === 'usb') this.closeUSB();
    else if (this.route === 'bluetooth') this.closeBluetooth();
    else this.closeWiFi();
  }

  private closeBluetooth(): void {
    const old = this.bluetooth;
    this.bluetooth = null;
    this.nextBluetooth = Date.now() + 2500;
    if (this.route === 'bluetooth') this.change('offline');
    old?.close();
  }

  private closeWiFi(): void {
    const old = this.wifi;
    this.wifi = null;
    this.nextWiFi = Date.now() + 750;
    if (this.route === 'wifi') this.change('offline');
    old?.close();
  }

  private closeUSB(): void {
    const old = this.usb;
    this.usb = null;
    this.nextUSB = Date.now() + 750;
    if (this.route === 'usb') {
      this.nextWiFi = 0;
      this.nextBluetooth = Date.now() + 5000;
      this.change('offline');
    }
    if (old) {
      try { usbManager.closeAccessory(old); } catch {}
    }
  }

  stop(): void {
    if (!this.active) return;
    this.active = false;
    this.current++;
    this.ready = false;
    clearInterval(this.timer);
    const cable = this.usb;
    const radio = this.wifi;
    const bluetooth = this.bluetooth;
    const route = this.route;
    this.bluetooth = null;
    this.usb = null;
    this.wifi = null;
    this.change('offline');
    this.finish(cable, radio, bluetooth, route);
  }

  private async finish(cable: usbManager.USBAccessoryHandle | null, radio: WiFi | null,
    bluetooth: Bluetooth | null, route: string): Promise<void> {
    const frame = new Uint8Array([7, 0, 0, 0, 0, 0, 0, 0, 0]);
    // Close the captured handles even if the OS freezes a pending write. The
    // host also releases all held buttons on loss of transport or heartbeat.
    let closed = false;
    const close = (): void => {
      if (closed) return;
      closed = true;
      radio?.close();
      bluetooth?.close();
      if (cable) {
        try { usbManager.closeAccessory(cable); } catch {}
      }
    };
    const deadline = setTimeout(close, 180);
    try {
      if (route === 'bluetooth' && bluetooth) await bluetooth.write(frame);
      if (route === 'usb' && cable) await fs.write(cable.accessoryFd, frame.buffer);
      if (route === 'wifi' && radio) await radio.write(frame);
    } catch {} finally {
      clearTimeout(deadline);
      close();
    }
  }
}
