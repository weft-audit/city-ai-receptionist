import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import {
  ContentBundle,
  DemoRouteBundle,
  LocalDataBundle,
  MerchantBundle,
  RouteSeedsBundle
} from './LocalCoreTypes';

export class LocalDataLoader {
  private static readonly decoder: util.TextDecoder =
    util.TextDecoder.create('utf-8');

  private static async readJson<T>(
    context: common.UIAbilityContext,
    path: string
  ): Promise<T> {
    const bytes = await context.resourceManager.getRawFileContent(path);
    const text = LocalDataLoader.decoder.decodeToString(bytes);
    return JSON.parse(text) as T;
  }

  static async load(context: common.UIAbilityContext): Promise<LocalDataBundle> {
    const content = await LocalDataLoader.readJson<ContentBundle>(
      context,
      'core/content_cards.json'
    );
    const expansion = await LocalDataLoader.readJson<ContentBundle>(
      context,
      'core/content_cards_expansion_v1.json'
    );
    const mergedContent: ContentBundle = {
      schema_version: content.schema_version,
      cards: content.cards.concat(expansion.cards)
    };
    const routes = await LocalDataLoader.readJson<RouteSeedsBundle>(
      context,
      'core/wuhan_routes_v0.json'
    );
    const demoRoute = await LocalDataLoader.readJson<DemoRouteBundle>(
      context,
      'core/demo_route.json'
    );
    const merchants = await LocalDataLoader.readJson<MerchantBundle>(
      context,
      'core/local_merchants.json'
    );
    return {
      content: mergedContent,
      routes: routes,
      demo_route: demoRoute,
      merchants: merchants
    };
  }
}
