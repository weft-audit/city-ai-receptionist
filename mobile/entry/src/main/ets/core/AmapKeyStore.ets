import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { AMAP_PUBLIC_KEY } from '../config/AmapPublicConfig';

const KEY_ALIAS = 'saig_amap_sdk_key_v1';
const LEGACY_PREFERENCE_KEY = 'amap_sdk_key';

export function normalizeAmapKey(value: string): string {
  const trimmed = value.trim();
  if (trimmed.length < 10 || /\s/.test(trimmed)) {
    return '';
  }
  return trimmed;
}

export class AmapKeyStore {
  private static readonly encoder: util.TextEncoder = new util.TextEncoder();
  private static readonly decoder: util.TextDecoder =
    util.TextDecoder.create('utf-8');
  private static migrationWarning: string = '';

  private static aliasBytes(): Uint8Array {
    return AmapKeyStore.encoder.encodeInto(KEY_ALIAS);
  }

  private static removeQueryMap(): asset.AssetMap {
    const query = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, AmapKeyStore.aliasBytes());
    return query;
  }

  private static loadQueryMap(): asset.AssetMap {
    const query = AmapKeyStore.removeQueryMap();
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    return query;
  }

  static async save(mapKey: string): Promise<void> {
    const trimmed = normalizeAmapKey(mapKey);
    if (trimmed.length === 0) {
      throw new Error('AMAP_KEY_INVALID');
    }
    try {
      await asset.remove(AmapKeyStore.removeQueryMap());
    } catch (_) {
    }
    const attributes = new Map<asset.Tag, asset.Value>();
    attributes.set(asset.Tag.ALIAS, AmapKeyStore.aliasBytes());
    attributes.set(
      asset.Tag.SECRET,
      AmapKeyStore.encoder.encodeInto(trimmed)
    );
    attributes.set(
      asset.Tag.ACCESSIBILITY,
      asset.Accessibility.DEVICE_UNLOCKED
    );
    attributes.set(asset.Tag.IS_PERSISTENT, true);
    await asset.add(attributes);
    const readback = await AmapKeyStore.load();
    if (readback !== trimmed) {
      try {
        await asset.remove(AmapKeyStore.removeQueryMap());
      } catch (_) {
      }
      throw new Error('AMAP_KEY_READBACK_FAILED');
    }
  }

  static async load(): Promise<string> {
    try {
      const results = await asset.query(AmapKeyStore.loadQueryMap());
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      if (secret === undefined || !(secret instanceof Uint8Array)) {
        return '';
      }
      return AmapKeyStore.decoder.decodeToString(secret);
    } catch (_) {
      return '';
    }
  }

  static async loadOrMigrate(store: preferences.Preferences): Promise<string> {
    AmapKeyStore.migrationWarning = '';
    const secureKey = await AmapKeyStore.load();
    if (secureKey.length > 0) {
      try {
        await AmapKeyStore.deleteLegacyPreference(store);
      } catch (_) {
        AmapKeyStore.migrationWarning = 'AMAP_LEGACY_CLEANUP_PENDING';
      }
      return secureKey;
    }
    let legacyKey = '';
    try {
      legacyKey = normalizeAmapKey(
        `${await store.get(LEGACY_PREFERENCE_KEY, '')}`
      );
    } catch (_) {
      return normalizeAmapKey(AMAP_PUBLIC_KEY);
    }
    if (legacyKey.length === 0) {
      return normalizeAmapKey(AMAP_PUBLIC_KEY);
    }
    try {
      await AmapKeyStore.save(legacyKey);
      const readback = await AmapKeyStore.load();
      if (readback !== legacyKey) {
        AmapKeyStore.migrationWarning = 'AMAP_SECURE_STORAGE_UNAVAILABLE';
        return legacyKey;
      }
      try {
        await AmapKeyStore.deleteLegacyPreference(store);
      } catch (_) {
        AmapKeyStore.migrationWarning = 'AMAP_LEGACY_CLEANUP_PENDING';
      }
      return readback;
    } catch (_) {
      AmapKeyStore.migrationWarning = 'AMAP_SECURE_STORAGE_UNAVAILABLE';
      return legacyKey;
    }
  }

  static currentWarning(): string {
    return AmapKeyStore.migrationWarning;
  }

  static async saveAndRemoveLegacy(
    store: preferences.Preferences,
    mapKey: string
  ): Promise<string> {
    await AmapKeyStore.save(mapKey);
    const readback = await AmapKeyStore.load();
    await AmapKeyStore.deleteLegacyPreference(store);
    return readback;
  }

  static async clear(store: preferences.Preferences): Promise<void> {
    try {
      await asset.remove(AmapKeyStore.removeQueryMap());
    } catch (_) {
    }
    await AmapKeyStore.deleteLegacyPreference(store);
  }

  private static async deleteLegacyPreference(
    store: preferences.Preferences
  ): Promise<void> {
    if (`${await store.get(LEGACY_PREFERENCE_KEY, '')}`.length === 0) {
      return;
    }
    await store.delete(LEGACY_PREFERENCE_KEY);
    await store.flush();
  }
}
