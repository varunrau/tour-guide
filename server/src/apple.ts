import { compactVerify, decodeProtectedHeader } from 'jose'
import { type Env, HttpError } from './util'

/** Apple Root CA - G3, from the macOS system roots. SHA-256 63:34:3A:BF:B8:9A:6A:03:EB:B5:7E:9B:3F:5F:A7:BE:7C:4F:5C:75:6F:30:17:B3:A8:C4:88:C3:65:3E:91:79. */
const APPLE_ROOT = 'MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA=='

/** A purchase as the App Store signs it. Prices are in thousandths of the currency's unit. */
export interface AppleTransaction {
  transactionId: string
  originalTransactionId: string
  bundleId: string
  productId: string
  purchaseDate: number
  price?: number
  currency?: string
  environment: 'Sandbox' | 'Production' | 'Xcode' | string
  revocationDate?: number
}

const bytes = (b64: string) => Uint8Array.from(atob(b64), c => c.charCodeAt(0))
const same = (a: Uint8Array, b: Uint8Array) => a.length === b.length && a.every((x, i) => x === b[i])
const contains = (hay: Uint8Array, needle: number[]) => hay.some((_, i) => needle.every((x, j) => hay[i + j] === x))

/** One DER element: where its contents start and where it ends. */
function element(b: Uint8Array, at: number) {
  let length = b[at + 1], start = at + 2
  if (length & 0x80) {
    const n = length & 0x7f
    length = 0
    for (let i = 0; i < n; i++) length = length * 256 + b[start + i]
    start += n
  }
  return { tag: b[at], at, start, end: start + length }
}
const children = (b: Uint8Array, parent: { start: number; end: number }) => {
  const out = []
  for (let at = parent.start; at < parent.end;) { const e = element(b, at); out.push(e); at = e.end }
  return out
}

const P256 = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]
const SHA384 = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03]

/** The parts of an X.509 certificate needed to check a chain. Apple signs with ECDSA only. */
function parse(der: Uint8Array) {
  const [tbs, algorithm, signature] = children(der, element(der, 0))
  const fields = children(der, tbs)
  const i = der[fields[0].at] === 0xa0 ? 1 : 0 // the version is optional
  const [validity, spki] = [fields[i + 3], fields[i + 5]]
  const time = (e: { at: number; start: number; end: number }) => {
    const s = new TextDecoder().decode(der.slice(e.start, e.end))
    const full = der[e.at] === 0x17 ? (Number(s.slice(0, 2)) < 50 ? '20' : '19') + s : s // UTCTime has a two-digit year
    return Date.UTC(+full.slice(0, 4), +full.slice(4, 6) - 1, +full.slice(6, 8), +full.slice(8, 10), +full.slice(10, 12), +full.slice(12, 14))
  }
  const [from, until] = children(der, validity).map(time)
  const spkiBytes = der.slice(spki.at, spki.end)
  return {
    tbs: der.slice(tbs.at, tbs.end),
    hash: contains(der.slice(algorithm.start, algorithm.end), SHA384) ? 'SHA-384' : 'SHA-256',
    signature: der.slice(signature.start + 1, signature.end), // after the bit string's unused-bits byte
    spki: spkiBytes,
    curve: contains(spkiBytes, P256) ? 'P-256' : 'P-384',
    from, until,
  }
}

/** ECDSA signatures in certificates are DER; Web Crypto wants r and s side by side. */
function raw(der: Uint8Array, size: number) {
  const [r, s] = children(der, element(der, 0)).map(e => {
    let v = der.slice(e.start, e.end)
    while (v.length > size && v[0] === 0) v = v.slice(1)
    const out = new Uint8Array(size); out.set(v, size - v.length); return out
  })
  const out = new Uint8Array(size * 2); out.set(r); out.set(s, size); return out
}

const key = (cert: ReturnType<typeof parse>) =>
  crypto.subtle.importKey('spki', cert.spki, { name: 'ECDSA', namedCurve: cert.curve }, false, ['verify'])

async function signedBy(cert: ReturnType<typeof parse>, issuer: ReturnType<typeof parse>) {
  return crypto.subtle.verify({ name: 'ECDSA', hash: cert.hash }, await key(issuer), raw(cert.signature, issuer.curve === 'P-256' ? 32 : 48), cert.tbs)
}

// Marks Apple puts on the certificates that sign App Store data.
const RECEIPT_SIGNING = [0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x0b, 0x01]
const WWDR_INTERMEDIATE = [0x06, 0x0a, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x63, 0x64, 0x06, 0x02, 0x01]

/** Reads something the App Store signed, after checking that Apple signed it. Throws if not. */
export async function verifyApple<T>(env: Env, jws: string): Promise<T> {
  const refuse = () => { throw new HttpError(400, 'That isn’t something the App Store signed') }
  let chain: string[]
  try { chain = decodeProtectedHeader(jws).x5c ?? [] } catch { return refuse() }
  if (chain.length !== 3) return refuse()
  const [leafDer, middleDer, rootDer] = chain.map(bytes)
  if (!same(rootDer, bytes(env.APPLE_ROOT_CA || APPLE_ROOT))) return refuse()
  if (!contains(leafDer, RECEIPT_SIGNING) || !contains(middleDer, WWDR_INTERMEDIATE)) return refuse()
  const [leaf, middle, root] = [leafDer, middleDer, rootDer].map(parse)
  const now = Date.now()
  if ([leaf, middle].some(c => now < c.from || now > c.until)) return refuse()
  if (!await signedBy(leaf, middle) || !await signedBy(middle, root)) return refuse()
  try {
    const { payload } = await compactVerify(jws, await crypto.subtle.importKey('spki', leaf.spki, { name: 'ECDSA', namedCurve: leaf.curve }, false, ['verify']))
    return JSON.parse(new TextDecoder().decode(payload)) as T
  } catch { return refuse() }
}

/** A purchase of one of this app's tours, checked. */
export async function verifyTransaction(env: Env, jws: string) {
  const t = await verifyApple<AppleTransaction>(env, jws)
  if (t.bundleId !== env.APPLE_BUNDLE_ID) throw new HttpError(400, 'That purchase is for another app')
  return t
}
