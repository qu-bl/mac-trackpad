// The Mac interprets one byte of command and two little-endian Float32 values.
// Tag 23 instead holds the count and up to five 12-bit touch coordinates.
const NAMES: string[] = [
  '', 'move', 'scroll', 'leftDown', 'leftUp', 'click', 'rightClick', 'release',
  'heartbeat', 'enrolled', 'zoom', 'rotate', 'smartZoom', 'page', 'notifications',
  'lookup', 'desktop', 'apps', 'mission', 'appExpose', 'spaces', 'keyboardTap',
  'keyboardVisible', '', 'keyboardDown', 'keyboardUp'
];

export interface Point {
  x: number;
  y: number;
}

export function command(key: string, x: number = 0, y: number = 0): Uint8Array | null {
  const action = NAMES.indexOf(key);
  // Enrollment is native-only. A page cannot grant access to a new controller.
  if (action <= 0 || action === 9 || !Number.isFinite(x) || !Number.isFinite(y)
    || Math.abs(x) > 4096 || Math.abs(y) > 4096) return null;
  if (action === 21 || action === 24 || action === 25) {
    if (!Number.isInteger(x) || x < 0 || x > 127 || !Number.isInteger(y)
      || y < 0 || y > (action === 21 ? 15 : 0)) return null;
  }
  if (action === 22 && !((x === 0 && y === 0) || (x === 1 && (y === 0 || y === 1)))) return null;
  const bytes = new Uint8Array(9);
  bytes[0] = action;
  const view = new DataView(bytes.buffer);
  view.setFloat32(1, x, true);
  view.setFloat32(5, y, true);
  return bytes;
}

export function contacts(points: Point[]): Uint8Array | null {
  if (!Array.isArray(points) || points.length > 5) return null;
  const bytes = new Uint8Array(9);
  bytes[0] = 23;
  bytes[1] = points.length;
  for (let i = 0; i < points.length; ++i) {
    const pt = points[i];
    if (!pt || !Number.isFinite(pt.x) || !Number.isFinite(pt.y)
      || pt.x < 0 || pt.x > 1 || pt.y < 0 || pt.y > 1) return null;
    const packed = Math.round(pt.x * 63) | (Math.round(pt.y * 63) << 6);
    const offset = 3 + 12 * i;
    for (let bit = 0; bit < 12; ++bit) {
      bytes[1 + ((offset + bit) >> 3)] |= ((packed >> bit) & 1) << ((offset + bit) & 7);
    }
  }
  return bytes;
}

export function sameBytes(left: Uint8Array, right: Uint8Array): boolean {
  if (left.length !== right.length) return false;
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}

export function validPair(pair: Uint8Array): boolean {
  if (pair.length !== 64) return false;
  let pin = 0;
  let value = 0;
  for (let i = 0; i < 32; ++i) {
    pin |= pair[i];
    value |= pair[i + 32];
  }
  return pin !== 0 && value !== 0;
}

export function enrollment(hello: Uint8Array): Uint8Array | null {
  if (hello.length !== 68 || hello[0] !== 80 || hello[1] !== 65 || hello[2] !== 68
    || (hello[3] !== 50 && hello[3] !== 51)) return null;
  const pair = hello.slice(4);
  return validPair(pair) ? pair : null;
}

// One-use ticket. Only the replacement credential returned over authenticated
// TLS can be installed in the device key store.
export function parseTicket(raw: string): Uint8Array | null {
  if (typeof raw !== 'string' || raw.length !== 133 ||
    !/^BP1:[0-9a-f]{64}:[0-9a-f]{64}$/.test(raw)) return null;
  const hex = raw.slice(4, 68) + raw.slice(69);
  const result = new Uint8Array(64);
  for (let i = 0; i < 64; ++i) result[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return validPair(result) ? result : null;
}

export class Response {
  private partial: Uint8Array = new Uint8Array(34);
  private used: number = 0;
  // 0 => wait for more, -1 => reject, 1 => ordinary OK, 2 => replacement token.
  accept(data: Uint8Array, provisional: boolean): number {
    const expected = provisional ? 34 : 2;
    if (!data.length || this.used + data.length > expected) return -1;
    this.partial.set(data, this.used);
    this.used += data.length;
    if (this.used < expected) return 0;
    if (provisional) return this.partial[0] === 69 && this.partial[1] === 78 ? 2 : -1;
    return this.partial[0] === 79 && this.partial[1] === 75 ? 1 : -1;
  }
  token(): Uint8Array {
    return this.partial.slice(2, 34);
  }
}
