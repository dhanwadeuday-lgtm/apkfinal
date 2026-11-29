// ===========================================================================
// Chat crypto — real ciphers now, not the old XOR placeholder.
//
// Key derivation: PBKDF2-HMAC-SHA256 (30k iterations) from a passphrase the
// partners share with each other in person — it never touches the API, so the
// server cannot decrypt messages. Encryption: ChaCha20 stream cipher with a
// random 12-byte nonce per message, plus HMAC-SHA256 authentication so a
// tampered ciphertext fails closed instead of rendering garbage.
//
// Pure JS because Hermes ships no WebCrypto primitives. Correctness beats
// speed here — messages are short, and 30k PBKDF2 iterations take well under
// a second on a modern phone.
//
// Still true from the original blueprint: the server stores only opaque
// ciphertext and never sees the passphrase. Do not call this "end-to-end
// encrypted" in store listings until the key-exchange UX is deliberate
// (currently: set the same phrase on both phones, in person).
// ===========================================================================

import AsyncStorage from '@react-native-async-storage/async-storage';

const K_COUPLE = 'snickylink.couple.v1';
const K_PASSPHRASE = 'snickylink.passphrase.v1';
const K_DK = 'snickylink.chat.dk.v1';
const K_SALT = 'snickylink.kdf.salt.v1';

let encKey: Uint8Array | null = null;
let macKey: Uint8Array | null = null;

// ------------------------------------------------------------- sha256 ------
// Compact FIPS 180-4 implementation over big-endian words.
const K256 = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

function sha256(data: Uint8Array): Uint8Array {
  const H = new Uint32Array([
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);
  const bitLen = data.length * 8;
  const withPad = new Uint8Array((((data.length + 9) >> 6) + 1) << 6);
  withPad.set(data);
  withPad[data.length] = 0x80;
  const dv = new DataView(withPad.buffer);
  dv.setUint32(withPad.length - 4, bitLen >>> 0);
  dv.setUint32(withPad.length - 8, Math.floor(bitLen / 0x100000000));

  const w = new Uint32Array(64);
  const rotr = (x: number, n: number) => (x >>> n) | (x << (32 - n));

  for (let off = 0; off < withPad.length; off += 64) {
    for (let i = 0; i < 16; i++) w[i] = dv.getUint32(off + i * 4);
    for (let i = 16; i < 64; i++) {
      const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }
    let [a, b, c, d, e, f, g, h] = H;
    for (let i = 0; i < 64; i++) {
      const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch = (e & f) ^ (~e & g);
      const t1 = (h + S1 + ch + K256[i] + w[i]) >>> 0;
      const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const t2 = (S0 + maj) >>> 0;
      h = g; g = f; f = e;
      e = (d + t1) >>> 0;
      d = c; c = b; b = a;
      a = (t1 + t2) >>> 0;
    }
    H[0] = (H[0] + a) >>> 0; H[1] = (H[1] + b) >>> 0;
    H[2] = (H[2] + c) >>> 0; H[3] = (H[3] + d) >>> 0;
    H[4] = (H[4] + e) >>> 0; H[5] = (H[5] + f) >>> 0;
    H[6] = (H[6] + g) >>> 0; H[7] = (H[7] + h) >>> 0;
  }
  const out = new Uint8Array(32);
  const odv = new DataView(out.buffer);
  for (let i = 0; i < 8; i++) odv.setUint32(i * 4, H[i]);
  return out;
}

function hmacSha256(key: Uint8Array, msg: Uint8Array): Uint8Array {
  let k = key;
  if (k.length > 64) k = sha256(k);
  const ip = new Uint8Array(64 + msg.length);
  const op = new Uint8Array(64 + 32);
  ip.set(k.length < 64 ? Uint8Array.from({ length: 64 }, (_, i) => (i < k.length ? k[i] : 0)) : k);
  op.set(ip.slice(0, 64));
  for (let i = 0; i < 64; i++) {
    ip[i] ^= 0x36;
    op[i] ^= 0x5c;
  }
  ip.set(msg, 64);
  op.set(sha256(ip), 64);
  return sha256(op);
}

// ------------------------------------------------------------- pbkdf2 ------
function pbkdf2(pass: string, salt: Uint8Array, iterations: number, dkLen: number): Uint8Array {
  const blocks = Math.ceil(dkLen / 32);
  const out = new Uint8Array(blocks * 32);
  const passBytes = utf8(pass);
  for (let b = 1; b <= blocks; b++) {
    const be = new Uint8Array(4);
    new DataView(be.buffer).setUint32(0, b);
    let u = hmacSha256(passBytes, concat(salt, be));
    const acc = u.slice();
    for (let i = 1; i < iterations; i++) {
      u = hmacSha256(passBytes, u);
      for (let j = 0; j < 32; j++) acc[j] ^= u[j];
    }
    out.set(acc, (b - 1) * 32);
  }
  return out.slice(0, dkLen);
}

// ------------------------------------------------------------ chacha20 -----
function rotl(x: number, n: number) {
  return ((x << n) | (x >>> (32 - n))) >>> 0;
}

function chacha20Block(key: Uint8Array, counter: number, nonce: Uint8Array): Uint8Array {
  const st = new Uint32Array(16);
  const c = 'expand 32-byte k';
  for (let i = 0; i < 4; i++)
    st[i] = (c.charCodeAt(i * 4) | (c.charCodeAt(i * 4 + 1) << 8) |
             (c.charCodeAt(i * 4 + 2) << 16) | (c.charCodeAt(i * 4 + 3) << 24)) >>> 0;
  const kv = new DataView(key.buffer, key.byteOffset, 32);
  for (let i = 0; i < 8; i++) st[4 + i] = kv.getUint32(i * 4, true);
  st[12] = counter >>> 0;
  const nv = new DataView(nonce.buffer, nonce.byteOffset, 12);
  st[13] = nv.getUint32(0, true);
  st[14] = nv.getUint32(4, true);
  st[15] = nv.getUint32(8, true);

  const x = st.slice();
  const qr = (a: number, b: number, c: number, d: number) => {
    x[a] = (x[a] + x[b]) >>> 0; x[d] = rotl(x[d] ^ x[a], 16);
    x[c] = (x[c] + x[d]) >>> 0; x[b] = rotl(x[b] ^ x[c], 12);
    x[a] = (x[a] + x[b]) >>> 0; x[d] = rotl(x[d] ^ x[a], 8);
    x[c] = (x[c] + x[d]) >>> 0; x[b] = rotl(x[b] ^ x[c], 7);
  };
  for (let i = 0; i < 10; i++) {
    qr(0, 4, 8, 12); qr(1, 5, 9, 13); qr(2, 6, 10, 14); qr(3, 7, 11, 15);
    qr(0, 5, 10, 15); qr(1, 6, 11, 12); qr(2, 7, 8, 13); qr(3, 4, 9, 14);
  }
  const out = new Uint8Array(64);
  const odv = new DataView(out.buffer);
  for (let i = 0; i < 16; i++) odv.setUint32(i * 4, (x[i] + st[i]) >>> 0, true);
  return out;
}

function chachaXor(key: Uint8Array, nonce: Uint8Array, data: Uint8Array): Uint8Array {
  const out = new Uint8Array(data.length);
  let counter = 1;
  for (let off = 0; off < data.length; off += 64) {
    const ks = chacha20Block(key, counter++, nonce);
    const n = Math.min(64, data.length - off);
    for (let i = 0; i < n; i++) out[off + i] = data[off + i] ^ ks[i];
  }
  return out;
}

// ------------------------------------------------------------- helpers -----
function utf8(s: string): Uint8Array {
  const esc = unescape(encodeURIComponent(s));
  const out = new Uint8Array(esc.length);
  for (let i = 0; i < esc.length; i++) out[i] = esc.charCodeAt(i);
  return out;
}
function latin1(bytes: Uint8Array): string {
  let s = '';
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return s;
}
function concat(...arrs: Uint8Array[]): Uint8Array {
  const len = arrs.reduce((a, x) => a + x.length, 0);
  const out = new Uint8Array(len);
  let off = 0;
  for (const a of arrs) { out.set(a, off); off += a.length; }
  return out;
}
function bytesToB64(b: Uint8Array): string {
  return global.btoa(latin1(b));
}
function b64ToBytes(s: string): Uint8Array {
  const raw = global.atob(s);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}
function randomBytes(n: number): Uint8Array {
  const out = new Uint8Array(n);
  // expo-crypto backs global.crypto.getRandomValues in Expo SDK 52+; fall back
  // to Math.random only as a last resort.
  if (global.crypto?.getRandomValues) {
    global.crypto.getRandomValues(out);
  } else {
    for (let i = 0; i < n; i++) out[i] = Math.floor(Math.random() * 256);
  }
  return out;
}
function timingSafeEq(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

// --------------------------------------------------------------- key mgmt --
export async function initKey(coupleId: string) {
  const stored = await AsyncStorage.getItem(K_COUPLE);
  if (stored === coupleId && encKey) return;
  if (stored !== coupleId) {
    // New pairing: the old key material belongs to the previous couple.
    encKey = null;
    macKey = null;
    await AsyncStorage.setItem(K_COUPLE, coupleId);
  }
  const pass = await AsyncStorage.getItem(K_PASSPHRASE);
  if (pass) {
    // always the shared, couple-derived salt (older builds stored a random one)
    const saltB64 = bytesToB64(utf8('snickylink-chat:' + coupleId));
    // Fast path: the derived key cached for exactly this couple + phrase.
    // (The phrase itself is already on this device, so caching what it derives
    // adds no exposure, and opening Chat no longer freezes on PBKDF2.)
    const tag = bytesToB64(sha256(utf8(coupleId + '|' + pass))).slice(0, 16);
    const cached = await AsyncStorage.getItem(K_DK);
    if (cached && cached.startsWith(tag + ':')) {
      const dk = b64ToBytes(cached.slice(tag.length + 1));
      encKey = dk.slice(0, 32);
      macKey = dk.slice(32, 64);
      return;
    }
    await AsyncStorage.setItem(K_SALT, saltB64);
    await new Promise((r) => setTimeout(r, 0)); // let the screen paint first
    await deriveKeys(pass, saltB64, tag);
  }
}

export async function hasPassphrase(): Promise<boolean> {
  return !!(await AsyncStorage.getItem(K_PASSPHRASE));
}

export async function getPassphrase(): Promise<string | null> {
  return AsyncStorage.getItem(K_PASSPHRASE);
}

// The passphrase itself stays on-device; partners must share it out of band.
// Salt is derived from the couple id, so BOTH phones derive the same key from
// the same phrase (a random per-device salt made partners unreadable).
export async function setPassphrase(pass: string) {
  const trimmed = pass.trim();
  if (trimmed.length < 8) throw new Error('Passphrase kam se kam 8 characters ka ho.');
  const coupleId = (await AsyncStorage.getItem(K_COUPLE)) || 'snickylink';
  const saltB64 = bytesToB64(utf8('snickylink-chat:' + coupleId));
  await AsyncStorage.setItem(K_SALT, saltB64);
  await AsyncStorage.setItem(K_PASSPHRASE, trimmed);
  const tag = bytesToB64(sha256(utf8(coupleId + '|' + trimmed))).slice(0, 16);
  await deriveKeys(trimmed, saltB64, tag);
}

async function deriveKeys(pass: string, saltB64: string, tag?: string) {
  const salt = b64ToBytes(saltB64);
  const dk = pbkdf2(pass, salt, 30000, 64);
  encKey = dk.slice(0, 32);
  macKey = dk.slice(32, 64);
  keyVersion++;
  if (tag) await AsyncStorage.setItem(K_DK, tag + ':' + bytesToB64(dk));
}

/** Changes whenever the active key changes (lets screens drop decrypt caches). */
export let keyVersion = 0;

// ------------------------------------------------------- encrypt/decrypt ---
// Format: b64( 0x01 || nonce(12) || mac(32) || ct )   — versioned on purpose.
export function encrypt(plain: string): { ciphertext: string } {
  if (!encKey || !macKey) {
    // No passphrase yet: messages must NOT silently fall back to plaintext.
    throw new Error('Secret phrase set nahi hai. Chat me "Secret phrase" se set karo.');
  }
  const pt = utf8(plain);
  const nonce = randomBytes(12);
  const ct = chachaXor(encKey, nonce, pt);
  const mac = hmacSha256(macKey, concat(nonce, ct));
  return { ciphertext: bytesToB64(concat(new Uint8Array([1]), nonce, mac, ct)) };
}

export function decrypt(ciphertext: string): string {
  try {
    const raw = b64ToBytes(ciphertext);
    if (raw[0] !== 0x01) return '[unreadable]';
    if (!encKey || !macKey) return '[locked]';
    const nonce = raw.slice(1, 13);
    const mac = raw.slice(13, 45);
    const ct = raw.slice(45);
    const expect = hmacSha256(macKey, concat(nonce, ct));
    if (!timingSafeEq(mac, expect)) return '[unreadable]';
    const pt = chachaXor(encKey, nonce, ct);
    return decodeURIComponent(escape(latin1(pt)));
  } catch {
    return '[unreadable]';
  }
}
