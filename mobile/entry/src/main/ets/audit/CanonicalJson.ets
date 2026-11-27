import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

export class CanonicalJsonError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'CanonicalJsonError';
  }
}

export class CanonicalJson {
  static stringify(value: Object): string {
    return CanonicalJson.write(value, new Set<Object>());
  }

  private static write(value: Object, stack: Set<Object>): string {
    if (value === null || value === undefined) {
      throw new CanonicalJsonError('null or undefined is not allowed');
    }
    const valueType = typeof value;
    if (valueType === 'string' || valueType === 'number' ||
      valueType === 'boolean') {
      if (valueType === 'number' && !Number.isFinite(value as number)) {
        throw new CanonicalJsonError('non-finite number is not allowed');
      }
      return JSON.stringify(value) as string;
    }
    if (valueType === 'function' || valueType === 'bigint' ||
      valueType === 'symbol') {
      throw new CanonicalJsonError(`unsupported type: ${valueType}`);
    }
    if (stack.has(value)) {
      throw new CanonicalJsonError('cyclic object is not allowed');
    }
    stack.add(value);
    try {
      if (Array.isArray(value)) {
        const items = value as Object[];
        const encoded: string[] = [];
        for (const item of items) {
          encoded.push(CanonicalJson.write(item, stack));
        }
        return `[${encoded.join(',')}]`;
      }
      const record = value as Record<string, Object>;
      const keys = Object.keys(record).sort();
      const encoded: string[] = [];
      for (const key of keys) {
        const child = record[key];
        if (child === undefined) {
          throw new CanonicalJsonError(`undefined field: ${key}`);
        }
        encoded.push(`${JSON.stringify(key)}:${CanonicalJson.write(child, stack)}`);
      }
      return `{${encoded.join(',')}}`;
    } finally {
      stack.delete(value);
    }
  }
}

export class AuditHash {
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();

  static async sha256Text(text: string): Promise<string> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: AuditHash.encoder.encodeInto(text) });
    const result = await md.digest();
    return AuditHash.bytesToHex(result.data);
  }

  static async sha256Object(value: Object): Promise<string> {
    return AuditHash.sha256Text(CanonicalJson.stringify(value));
  }

  private static bytesToHex(bytes: Uint8Array): string {
    const hex: string[] = [];
    for (let index = 0; index < bytes.length; index += 1) {
      hex.push(bytes[index].toString(16).padStart(2, '0'));
    }
    return hex.join('');
  }
}
