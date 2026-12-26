import crypto from "crypto";
import { CloudBackupBundle, CloudEncryptedEnvelope } from "../../shared/types";

const CURRENT_VERSION = 2;
const ALGORITHM_NAME = "PBKDF2-HMAC-SHA256+AES-256-GCM-DEK";
const PBKDF2_ITERATIONS = 200_000;
const SALT_LENGTH = 32;
const KEY_LENGTH = 32;
const NONCE_LENGTH = 12;
const TAG_LENGTH = 16;

/**
 * 与 macOS 版 CloudBackupCrypto.swift 100% 字节级互通：
 * - PBKDF2-HMAC-SHA256（200,000 次迭代，32 字节密钥）
 * - AES-256-GCM combined 格式：[12 字节 nonce][密文][16 字节 authTag]
 * - v2 双密钥信封：主密码与恢复密钥分别包裹同一份随机 DEK，同时兼容 v1
 */
export function generateRecoveryKey(): string {
  const bytes = crypto.randomBytes(16);
  const hex = bytes.toString("hex").toUpperCase();
  const groups = hex.match(/.{1,4}/g) ?? [];
  return `SSH-${groups.join("-")}`;
}

export function normalizeRecoveryKey(raw: string): string {
  return raw.trim().toUpperCase().replace(/\s+/g, "");
}

function deriveKey(password: string, salt: Buffer, iterations: number): Buffer {
  return crypto.pbkdf2Sync(Buffer.from(password, "utf8"), salt, iterations, KEY_LENGTH, "sha256");
}

function aesGcmSeal(plaintext: Buffer, key: Buffer): Buffer {
  const nonce = crypto.randomBytes(NONCE_LENGTH);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);
  const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([nonce, encrypted, tag]);
}

function aesGcmOpen(combined: Buffer, key: Buffer): Buffer {
  if (combined.length < NONCE_LENGTH + TAG_LENGTH) {
    throw new Error("密文长度无效");
  }
  const nonce = combined.subarray(0, NONCE_LENGTH);
  const tag = combined.subarray(combined.length - TAG_LENGTH);
  const ciphertext = combined.subarray(NONCE_LENGTH, combined.length - TAG_LENGTH);
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, nonce);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]);
}

export function encryptBackupBundle(
  bundle: CloudBackupBundle,
  masterPassword: string,
  recoveryKey?: string | null
): Buffer {
  if (!masterPassword) {
    throw new Error("请先输入加密/解密主密码。");
  }

  const plaintext = Buffer.from(JSON.stringify(bundle), "utf8");
  const dek = crypto.randomBytes(KEY_LENGTH);
  const payloadCombined = aesGcmSeal(plaintext, dek);

  const masterSalt = crypto.randomBytes(SALT_LENGTH);
  const masterKEK = deriveKey(masterPassword, masterSalt, PBKDF2_ITERATIONS);
  const wrappedDEK = aesGcmSeal(dek, masterKEK);

  let recoverySaltB64: string | undefined;
  let recoveryWrappedDEKB64: string | undefined;
  if (recoveryKey && recoveryKey.trim().length > 0) {
    const normalized = normalizeRecoveryKey(recoveryKey);
    const rSalt = crypto.randomBytes(SALT_LENGTH);
    const rKEK = deriveKey(normalized, rSalt, PBKDF2_ITERATIONS);
    const rWrapped = aesGcmSeal(dek, rKEK);
    recoverySaltB64 = rSalt.toString("base64");
    recoveryWrappedDEKB64 = rWrapped.toString("base64");
  }

  const envelope: CloudEncryptedEnvelope = {
    version: CURRENT_VERSION,
    algorithm: ALGORITHM_NAME,
    iterations: PBKDF2_ITERATIONS,
    salt: masterSalt.toString("base64"),
    ciphertext: payloadCombined.toString("base64"),
    wrappedDEK: wrappedDEK.toString("base64"),
    ...(recoverySaltB64 ? { recoverySalt: recoverySaltB64, recoveryWrappedDEK: recoveryWrappedDEKB64 } : {})
  };

  return Buffer.from(JSON.stringify(envelope), "utf8");
}

export function decryptBackupBundle(data: Buffer, secret: string): CloudBackupBundle {
  if (!secret) {
    throw new Error("请先输入加密/解密主密码或恢复密钥。");
  }

  let envelope: CloudEncryptedEnvelope;
  try {
    envelope = JSON.parse(data.toString("utf8")) as CloudEncryptedEnvelope;
  } catch {
    throw new Error("解密失败：备份文件格式无效。");
  }

  const iterations = Math.max(envelope.iterations || PBKDF2_ITERATIONS, 10_000);
  const masterSalt = Buffer.from(envelope.salt, "base64");
  const payloadCombined = Buffer.from(envelope.ciphertext, "base64");

  let plaintext: Buffer;
  if (envelope.wrappedDEK) {
    let unlockedDEK: Buffer | null = null;
    try {
      const masterKEK = deriveKey(secret, masterSalt, iterations);
      unlockedDEK = aesGcmOpen(Buffer.from(envelope.wrappedDEK, "base64"), masterKEK);
    } catch {
      if (envelope.recoverySalt && envelope.recoveryWrappedDEK) {
        try {
          const normalized = normalizeRecoveryKey(secret);
          const rKEK = deriveKey(normalized, Buffer.from(envelope.recoverySalt, "base64"), iterations);
          unlockedDEK = aesGcmOpen(Buffer.from(envelope.recoveryWrappedDEK, "base64"), rKEK);
        } catch {
          unlockedDEK = null;
        }
      }
    }

    if (!unlockedDEK) {
      throw new Error("解密失败：主密码或恢复密钥不正确，或备份文件已损坏。");
    }
    try {
      plaintext = aesGcmOpen(payloadCombined, unlockedDEK);
    } catch {
      throw new Error("解密失败：备份正文校验未通过。");
    }
  } else {
    try {
      const key = deriveKey(secret, masterSalt, iterations);
      plaintext = aesGcmOpen(payloadCombined, key);
    } catch {
      throw new Error("解密失败：主密码不正确，或备份文件已损坏。");
    }
  }

  try {
    return JSON.parse(plaintext.toString("utf8")) as CloudBackupBundle;
  } catch {
    throw new Error("解密失败：备份数据结构损坏。");
  }
}
