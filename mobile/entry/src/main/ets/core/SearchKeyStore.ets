import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';

const KEY_ALIAS_PREFIX = 'saig_web_search_api_key_';

export class SearchKeyStore {
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();
  private static readonly decoder: util.TextDecoder =
    util.TextDecoder.create('utf-8');

  private static normalizedProvider(provider: string): string {
    const value = provider.trim().toLowerCase();
    if (value !== 'bocha' && value !== 'tavily') {
      throw new Error('SEARCH_PROVIDER_INVALID');
    }
    return value;
  }

  private static alias(provider: string): string {
    return `${KEY_ALIAS_PREFIX}${SearchKeyStore.normalizedProvider(provider)}`;
  }

  private static aliasBytes(provider: string): Uint8Array {
    return SearchKeyStore.encoder.encodeInto(SearchKeyStore.alias(provider));
  }

  private static queryMap(provider: string): asset.AssetMap {
    const query = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, SearchKeyStore.aliasBytes(provider));
    return query;
  }

  static async save(provider: string, apiKey: string): Promise<void> {
    const normalizedProvider = SearchKeyStore.normalizedProvider(provider);
    const trimmed = apiKey.trim();
    if (trimmed.length < 10 || /\s/.test(trimmed)) {
      throw new Error('SEARCH_KEY_INVALID');
    }
    try {
      await asset.remove(SearchKeyStore.queryMap(normalizedProvider));
    } catch (_) {
    }
    const attributes = new Map<asset.Tag, asset.Value>();
    attributes.set(
      asset.Tag.ALIAS,
      SearchKeyStore.aliasBytes(normalizedProvider)
    );
    attributes.set(
      asset.Tag.SECRET,
      SearchKeyStore.encoder.encodeInto(trimmed)
    );
    attributes.set(
      asset.Tag.ACCESSIBILITY,
      asset.Accessibility.DEVICE_UNLOCKED
    );
    attributes.set(asset.Tag.IS_PERSISTENT, true);
    await asset.add(attributes);
    const readback = await SearchKeyStore.load(normalizedProvider);
    if (readback !== trimmed) {
      try {
        await asset.remove(SearchKeyStore.queryMap(normalizedProvider));
      } catch (_) {
      }
      throw new Error('SEARCH_KEY_READBACK_FAILED');
    }
  }

  static async load(provider: string): Promise<string> {
    try {
      const query = SearchKeyStore.queryMap(provider);
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results = await asset.query(query);
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      if (secret === undefined || !(secret instanceof Uint8Array)) {
        return '';
      }
      return SearchKeyStore.decoder.decodeToString(secret);
    } catch (_) {
      return '';
    }
  }

  static async clear(provider: string): Promise<void> {
    try {
      await asset.remove(SearchKeyStore.queryMap(provider));
    } catch (_) {
    }
  }
}
