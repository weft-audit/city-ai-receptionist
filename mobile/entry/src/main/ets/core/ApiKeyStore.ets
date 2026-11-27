import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';

const KEY_ALIAS = 'saig_deepseek_api_key';

export class ApiKeyStore {
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();
  private static readonly decoder: util.TextDecoder =
    util.TextDecoder.create('utf-8');

  private static aliasBytes(): Uint8Array {
    return ApiKeyStore.encoder.encodeInto(KEY_ALIAS);
  }

  private static removeQueryMap(): asset.AssetMap {
    const query = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, ApiKeyStore.aliasBytes());
    return query;
  }

  private static loadQueryMap(): asset.AssetMap {
    const query = ApiKeyStore.removeQueryMap();
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    return query;
  }

  static async save(apiKey: string): Promise<void> {
    const trimmed = apiKey.trim();
    if (trimmed.length < 10 || /\s/.test(trimmed)) {
      throw new Error('API_KEY_INVALID');
    }
    try {
      await asset.remove(ApiKeyStore.removeQueryMap());
    } catch (_) {
    }
    const attributes = new Map<asset.Tag, asset.Value>();
    attributes.set(asset.Tag.ALIAS, ApiKeyStore.aliasBytes());
    attributes.set(
      asset.Tag.SECRET,
      ApiKeyStore.encoder.encodeInto(trimmed)
    );
    attributes.set(
      asset.Tag.ACCESSIBILITY,
      asset.Accessibility.DEVICE_UNLOCKED
    );
    attributes.set(asset.Tag.IS_PERSISTENT, true);
    await asset.add(attributes);
    const readback = await ApiKeyStore.load();
    if (readback !== trimmed) {
      try {
        await asset.remove(ApiKeyStore.removeQueryMap());
      } catch (_) {
      }
      throw new Error('API_KEY_READBACK_FAILED');
    }
  }

  static async load(): Promise<string> {
    try {
      const results = await asset.query(ApiKeyStore.loadQueryMap());
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      if (secret === undefined || !(secret instanceof Uint8Array)) {
        return '';
      }
      return ApiKeyStore.decoder.decodeToString(secret);
    } catch (_) {
      return '';
    }
  }

  static async hasKey(): Promise<boolean> {
    return (await ApiKeyStore.load()).length > 0;
  }

  static async clear(): Promise<void> {
    try {
      await asset.remove(ApiKeyStore.removeQueryMap());
    } catch (_) {
    }
  }
}
