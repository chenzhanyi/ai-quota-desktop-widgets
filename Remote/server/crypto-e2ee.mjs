import crypto from 'node:crypto';

const X25519_SPKI_PREFIX = Buffer.from('302a300506032b656e032100', 'hex');
const X25519_PKCS8_PREFIX = Buffer.from('302e020100300506032b656e04220420', 'hex');

export function b64uEncode(buf) {
  return Buffer.from(buf).toString('base64url');
}

export function b64uDecode(str) {
  return Buffer.from(str, 'base64url');
}

/**
 * Generates a raw 32-byte X25519 keypair (compatible with Apple CryptoKit Curve25519.KeyAgreement).
 */
export function generateX25519Keypair() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('x25519');
  const pubDer = publicKey.export({ format: 'der', type: 'spki' });
  const privDer = privateKey.export({ format: 'der', type: 'pkcs8' });
  return {
    publicKeyRaw: pubDer.subarray(pubDer.length - 32),
    privateKeyRaw: privDer.subarray(privDer.length - 32),
  };
}

/**
 * Derives the 32-byte AES-256-GCM symmetric key via X25519 + HKDF-SHA256.
 * Matches Swift CryptoKit & Android Kotlin implementations byte-for-byte.
 */
export function deriveSharedKey(myPrivateRaw, peerPublicRaw, pairId) {
  const privObj = crypto.createPrivateKey({
    key: Buffer.concat([X25519_PKCS8_PREFIX, Buffer.from(myPrivateRaw)]),
    format: 'der',
    type: 'pkcs8',
  });
  const pubObj = crypto.createPublicKey({
    key: Buffer.concat([X25519_SPKI_PREFIX, Buffer.from(peerPublicRaw)]),
    format: 'der',
    type: 'spki',
  });
  const shared = crypto.diffieHellman({ privateKey: privObj, publicKey: pubObj });
  const salt = Buffer.from(`AIQuota-Remote-v1:${pairId}`, 'utf8');
  const info = Buffer.from('capsule-e2ee-v1', 'utf8');
  return Buffer.from(crypto.hkdfSync('sha256', shared, salt, info, 32));
}

export function encryptEnvelope(symmetricKey, pairId, senderRole, seq, payloadObj, expires = null) {
  const nonce = crypto.randomBytes(12);
  if (!Number.isInteger(seq) || seq <= 0 || seq > 0x7fffffff) throw new Error('Invalid sequence');
  const aad = Buffer.from(`${pairId}|${senderRole}|${seq}`, 'utf8');
  const plaintext = Buffer.from(JSON.stringify(payloadObj), 'utf8');
  const cipher = crypto.createCipheriv('aes-256-gcm', symmetricKey, nonce);
  cipher.setAAD(aad);
  const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();
  const combined = Buffer.concat([encrypted, tag]);
  return {
    type: 'envelope',
    id: crypto.randomUUID(),
    from: senderRole,
    seq,
    ...(expires != null ? { expires } : {}),
    nonce: b64uEncode(nonce),
    ct: b64uEncode(combined),
  };
}

export function decryptEnvelope(symmetricKey, pairId, envelope) {
  if (!envelope || envelope.type !== 'envelope') {
    throw new Error('Invalid envelope type');
  }
  const senderRole = envelope.from;
  const seq = envelope.seq;
  if ((senderRole !== 'mac' && senderRole !== 'phone') || !Number.isInteger(seq) || seq <= 0 || seq > 0x7fffffff) {
    throw new Error('Invalid envelope metadata');
  }
  const nonce = b64uDecode(envelope.nonce);
  const combined = b64uDecode(envelope.ct);
  if (nonce.length !== 12 || combined.length < 16) {
    throw new Error('Invalid ciphertext length');
  }
  const ciphertext = combined.subarray(0, combined.length - 16);
  const tag = combined.subarray(combined.length - 16);
  const aad = Buffer.from(`${pairId}|${senderRole}|${seq}`, 'utf8');
  const decipher = crypto.createDecipheriv('aes-256-gcm', symmetricKey, nonce);
  decipher.setAAD(aad);
  decipher.setAuthTag(tag);
  const plaintext = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  return JSON.parse(plaintext.toString('utf8'));
}
