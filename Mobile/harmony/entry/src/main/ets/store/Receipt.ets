import { cert } from '@kit.DeviceCertificateKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { matches } from '../core/Credential';

// SHA-256 of Huawei CBG Root CA G2, serial 4A18699F9D7D8CD0. Never trust a root
// just because it was included in the order. Rotation requires an app update.
const ROOT_PIN: Uint8Array = new Uint8Array([
  0xdf,0x21,0xa3,0xc0,0x9f,0x79,0x54,0x57,0x93,0x05,0xf8,0x5c,0x64,0xf8,0x0c,0xad,
  0x86,0xf7,0x98,0x53,0xee,0x3a,0x88,0x7c,0x1d,0xec,0x95,0xd2,0x18,0xdf,0x3a,0x37
]);
const IAP_OID: string = '1.3.6.1.4.1.2011.2.415.1.1';
interface PurchaseData {
  type: number;
  jwsPurchaseOrder: string;
}
interface Header {
  alg: string;
  typ: string;
  x5c: string[];
}
export interface Order {
  applicationId: string;
  environment: string;
  productType: string;
  productId: string;
  purchaseToken: string;
  purchaseOrderId: string;
  purchaseTime: number;
  price: number;
  currency: string;
  needFinish?: boolean;
  finishStatus?: string;
  developerPayload?: string;
  revocationTime?: number;
  purchaseOrderRevocationReasonCode?: string;
}
function decodePart(value: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]+$/.test(value) || value.length % 4 === 1) throw new Error('JWS encoding');
  const data = value.replace(/-/g, '+').replace(/_/g, '/');
  return new util.Base64Helper().decodeSync(data + '='.repeat((4 - data.length % 4) % 4));
}
function utf8(value: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(value);
}
// ES256 in compact JWS transports two unsigned 32-byte integers. The system
// verifier takes an ASN.1 DER SEQUENCE of the same values.
function integerBytes(value: Uint8Array): Uint8Array {
  let i = 0;
  while (i < value.length - 1 && value[i] === 0) i++;
  const pad = value[i] >= 128 ? 1 : 0;
  const result = new Uint8Array(2 + pad + value.length - i);
  result[0] = 2;
  result[1] = result.length - 2;
  result.set(value.subarray(i), 2 + pad);
  return result;
}
export function signatureDer(raw: Uint8Array): Uint8Array {
  if (raw.length !== 64) throw new Error('ES256 size');
  const a = integerBytes(raw.subarray(0, 32));
  const b = integerBytes(raw.subarray(32));
  const result = new Uint8Array(2 + a.length + b.length);
  result[0] = 48;
  result[1] = result.length - 2;
  result.set(a, 2);
  result.set(b, 2 + a.length);
  return result;
}
async function signingKey(header: Header): Promise<cryptoFramework.PubKey> {
  if (header.alg !== 'ES256' || header.typ !== 'JWT' || !Array.isArray(header.x5c) ||
      header.x5c.length !== 3) throw new Error('IAP header');
  const chain: cert.X509Cert[] = [];
  const b64 = new util.Base64Helper();
  for (const value of header.x5c) {
    if (typeof value !== 'string' || !/^[a-zA-Z0-9+/]+={0,2}$/.test(value) || value.length > 16384) {
      throw new Error('IAP certificate');
    }
    const bytes = b64.decodeSync(value);
    if (chain.length === 2 && !await matches(bytes, ROOT_PIN)) throw new Error('IAP root');
    const encoded: cert.EncodingBlob = { data: bytes, encodingFormat: cert.EncodingFormat.FORMAT_DER };
    chain.push(await cert.createX509Cert(encoded));
  }
  const path = cert.createX509CertChain(chain);
  const params: cert.CertChainValidationParameters = { trustAnchors: [{ CACert: chain[2] }] };
  await path.validate(params);
  const extensions = chain[0].getExtensionsObject();
  const all = extensions.getOidList(cert.ExtensionOidType.EXTENSION_OID_TYPE_ALL).data;
  if (!all.some((oid: Uint8Array) => utf8(oid).replace(/\x00$/, '') === IAP_OID)) {
    throw new Error('Not an IAP certificate');
  }
  const publicKey = chain[0].getItem(cert.CertItemType.CERT_ITEM_TYPE_PUBLIC_KEY);
  const generator = cryptoFramework.createAsyKeyGenerator('ECC256');
  const keyPair = await generator.convertKey({ data: publicKey.data }, null);
  return keyPair.pubKey;
}
export async function verifyReceipt(value: string): Promise<Order> {
  if (typeof value !== 'string' || value.length > 65536) throw new Error('Invalid receipt length');
  const data = JSON.parse(value) as PurchaseData;
  if (data.type !== 1 || typeof data.jwsPurchaseOrder !== 'string') throw new Error('Order type');
  const parts = data.jwsPurchaseOrder.split('.');
  if (parts.length !== 3) throw new Error('Invalid JWS');
  const header = JSON.parse(utf8(decodePart(parts[0]))) as Header;
  const key = await signingKey(header);
  const verify = cryptoFramework.createVerify('ECC256|SHA256');
  await verify.init(key);
  const message = new util.TextEncoder().encodeInto(parts[0] + '.' + parts[1]);
  const signature = signatureDer(decodePart(parts[2]));
  if (!await verify.verify({ data: message }, { data: signature })) throw new Error('Invalid IAP signature');
  return JSON.parse(utf8(decodePart(parts[1]))) as Order;
}
