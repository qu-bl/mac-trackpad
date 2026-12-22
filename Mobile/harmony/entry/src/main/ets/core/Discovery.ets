import { mdns, socket } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { matches, der } from './Credential';
import { Response, validPair } from './Wire';

function readTxt(info: mdns.LocalServiceInfo, key: string): string {
  if (!info.serviceAttribute) return '';
  for (const item of info.serviceAttribute) {
    if (item.key === key && item.value.length <= 255) {
      let value = '';
      for (const c of item.value) value += String.fromCharCode(c);
      return value;
    }
  }
  return '';
}

// Discovery data is untrusted. The only trust anchor is the SHA-256 fingerprint
// previously obtained over the physical USB connection or through the QR code.
async function certificate(info: mdns.LocalServiceInfo, pin: Uint8Array): Promise<string> {
  if (readTxt(info, 'v') !== '3') return '';
  let encoded = '';
  for (let i = 0; i < 20; ++i) {
    const part = readTxt(info, 'c' + i);
    if (!part.length) break;
    encoded += part;
  }
  if (encoded.length === 0 || !/^[A-Za-z0-9+/]+=*$/.test(encoded)) return '';
  const data = new util.Base64Helper().decodeSync(encoded);
  if (!(await matches(data, pin))) return '';
  let pem = '-----BEGIN CERTIFICATE-----\n';
  for (let i = 0; i < encoded.length; i += 64) pem += encoded.slice(i, i + 64) + '\n';
  return pem + '-----END CERTIFICATE-----\n';
}

export class WiFi {
  private ctx: common.UIAbilityContext;
  private credential: Uint8Array;
  private provisional: boolean;
  private up: (secret: Uint8Array) => void;
  private down: () => void;
  private browser: mdns.DiscoveryService | null = null;
  private tls: socket.TLSSocket | null = null;
  private closed: boolean = false;
  private sent: boolean = false;
  private ready: boolean = false;
  private limit: number = -1;
  private response: Response = new Response();

  constructor(ctx: common.UIAbilityContext, credential: Uint8Array, provisional: boolean,
    up: (secret: Uint8Array) => void, down: () => void) {
    this.ctx = ctx;
    this.credential = credential.slice();
    this.provisional = provisional;
    this.up = up;
    this.down = down;
  }

  start(): void {
    try {
      this.limit = setTimeout(() => this.fail(), 8500);
      const browser = mdns.createDiscoveryService(this.ctx, '_bolinpad._tcp');
      this.browser = browser;
      browser.on('serviceFound', (item: mdns.LocalServiceInfo) => {
        if (!this.closed && !this.tls) this.tryService(item);
      });
      browser.startSearchingMDNS();
    } catch {
      this.fail();
    }
  }

  private async tryService(item: mdns.LocalServiceInfo): Promise<void> {
    let candidate: socket.TLSSocket | null = null;
    try {
      const info = await mdns.resolveLocalService(this.ctx, item);
      if (this.closed || this.tls || !info.host || !info.port || info.port < 1 || info.port > 65535) return;
      const address = info.host.address;
      const port = info.port;
      const ipv6 = address.includes(':');
      const pin = this.credential.slice(0, 32);
      const pem = await certificate(info, pin);
      if (!pem || this.closed || this.tls) return;
      const link = socket.constructTLSSocketInstance();
      candidate = link;
      this.tls = link;
      this.stopBrowse();
      const family = ipv6 ? 2 : 1;
      await link.bind({ address: ipv6 ? '::' : '0.0.0.0', family: family, port: 0 });
      if (this.closed) return;
      const secure: socket.TLSSecureOptions = { ca: [pem] };
      const target: socket.NetAddress = { address: address, family: family, port: port };
      await link.connect({ address: target, secureOptions: secure, skipRemoteValidation: false });
      if (this.closed) return;
      const peer = await link.getRemoteCertificate();
      if (!(await matches(der(peer.data), pin))) {
        this.fail();
        return;
      }
      if (this.closed) return;
      try { await link.setExtraOptions({ TCPNoDelay: true }); } catch {}
      if (this.closed) return;
      // On HarmonyOS, binding or connecting the TLS socket can discard event
      // handlers. Register them on the connected socket before the first send.
      link.on('message', (value: socket.SocketMessageInfo) => {
        if (!this.closed) this.received(new Uint8Array(value.message));
      });
      link.on('close', () => this.fail());
      link.on('error', () => this.fail());
      this.sent = true;
      await link.send(this.credential.slice(32).buffer);
    } catch {
      // Ignore unrelated DNS records. A failure after selecting this host
      // tears down the socket before a fresh discovery pass.
      if (candidate) this.fail();
    }
  }

  private received(data: Uint8Array): void {
    if (!this.sent || this.ready) {
      this.fail();
      return;
    }
    const status = this.response.accept(data, this.provisional);
    if (status === 0) return;
    if (status < 0) {
      this.fail();
      return;
    }
    if (status === 2) this.credential.set(this.response.token(), 32);
    if (!validPair(this.credential)) {
      this.fail();
      return;
    }
    this.ready = true;
    clearTimeout(this.limit);
    this.up(this.credential.slice());
  }

  async write(frame: Uint8Array): Promise<void> {
    if (!this.tls || !this.ready || this.closed) throw new Error('Closed');
    await this.tls.send(frame.buffer);
  }

  private stopBrowse(): void {
    const b = this.browser;
    this.browser = null;
    if (!b) return;
    try { b.off('serviceFound'); } catch {}
    try { b.stopSearchingMDNS(); } catch {}
  }

  private fail(): void {
    if (this.closed) return;
    this.close();
    this.down();
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.ready = false;
    clearTimeout(this.limit);
    this.stopBrowse();
    const t = this.tls;
    this.tls = null;
    if (t) this.disconnect(t);
  }

  private async disconnect(t: socket.TLSSocket): Promise<void> {
    try { await t.close(); } catch {}
  }
}
