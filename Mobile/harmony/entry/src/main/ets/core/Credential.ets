import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { sameBytes, validPair } from './Wire';

// Older credentials have no record of how trust was established. Do not import them.
function key(): Uint8Array {
  return new util.TextEncoder().encodeInto('mac-trackpad/usb/v2');
}

export async function savedPair(): Promise<Uint8Array | null> {
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, key());
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const list = await asset.query(query);
    if (list.length !== 1) return null;
    const secret = list[0].get(asset.Tag.SECRET) as Uint8Array;
    return secret && validPair(secret) ? secret : null;
  } catch {
    return null;
  }
}

export async function savePair(value: Uint8Array): Promise<void> {
  if (!validPair(value)) throw new Error('Invalid enrollment');
  const attrs: asset.AssetMap = new Map();
  attrs.set(asset.Tag.ALIAS, key());
  attrs.set(asset.Tag.SECRET, value);
  attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(attrs);
}

export function der(data: Uint8Array): Uint8Array {
  // X509CertRawData can contain the DER bytes or the PEM representation.
  if (data.length === 0 || data.length > 8192) throw new Error('Invalid certificate');
  if (data[0] === 0x30) return data;
  let value = '';
  for (let i = 0; i < data.length; ++i) value += String.fromCharCode(data[i]);
  const clean = value.replace('-----BEGIN CERTIFICATE-----', '')
    .replace('-----END CERTIFICATE-----', '').replace(/[\s\x00]/g, '');
  return new util.Base64Helper().decodeSync(clean);
}

export async function matches(leaf: Uint8Array, pin: Uint8Array): Promise<boolean> {
  const md = cryptoFramework.createMd('SHA256');
  await md.update({ data: leaf });
  const hash = await md.digest();
  return sameBytes(hash.data, pin);
}
