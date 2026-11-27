import { http } from '@kit.NetworkKit';
import {
  ContentCard,
  ContentHit,
  DemoRouteBundle,
  DemoRouteStop,
  DemoRouteVariant,
  LocalCityServiceResult,
  LocalConstraints,
  LocalPlaceItem,
  MediaRef,
  MerchantBundle,
  MerchantEntry,
  RouteSeed,
  RouteSeedsBundle,
  SourceInfo
} from './LocalCoreTypes';
import { RoutePlan, RouteStop } from '../services/SaigClient';

export class LocalContentIndex {
  readonly cards: ContentCard[];

  constructor(
    cards: ContentCard[],
    routes: RouteSeed[]
  ) {
    this.cards = cards.concat(routes.map((seed: RouteSeed) => {
      return LocalContentIndex.routeCard(seed);
    }));
    const ids = new Set<string>();
    for (const card of this.cards) {
      if (ids.has(card.id)) {
        throw new Error(`DUPLICATE_CARD:${card.id}`);
      }
      ids.add(card.id);
    }
  }

  private static routeCard(seed: RouteSeed): ContentCard {
    const seedStops = seed.stops ?? [];
    const seasonal = seed.stops_by_season;
    let seasonalText = '';
    if (seasonal !== undefined) {
      const parts: string[] = [];
      const keys = Object.keys(seasonal);
      for (const key of keys) {
        const stops = seasonal[key];
        if (stops.length > 0) {
          parts.push(`${key}: ${stops.join('、')}`);
        }
      }
      seasonalText = parts.join('；');
    }
    const routeText =
      `${seed.title}路线可作为武汉旅游规划候选。` +
      `核心点位：${seedStops.length > 0 ? seedStops.join('、') : seasonalText}。` +
      `适合：${seed.best_for.join('、')}。` +
      '开放时间、预约、交通、天气、客流量和临时关闭需在使用当天核验。';
    const mediaMap = new Map<string, MediaRef>();
    mediaMap.set('river_and_towers', {
      asset_id: 'knowledge_yellow_crane',
      caption: '黄鹤楼与武汉江桥景观',
      source: '2026武汉旅游产品手册.pdf 第6页',
      external_query: '黄鹤楼夜景 武汉'
    });
    mediaMap.set('east_lake', {
      asset_id: 'knowledge_east_lake',
      caption: '东湖绿道',
      source: '2026武汉旅游产品手册.pdf 第8页',
      external_query: '武汉 东湖 风景区'
    });
    mediaMap.set('jingchu_culture', {
      asset_id: 'knowledge_hubei_museum',
      caption: '湖北省博物馆',
      source: '2026武汉旅游产品手册.pdf 第16页',
      external_query: '湖北省博物馆 大门'
    });
    mediaMap.set('hankou_citywalk', {
      asset_id: 'knowledge_jianghan_customs',
      caption: '江汉关与老汉口街区',
      source: '2026武汉旅游产品手册.pdf 第19页',
      external_query: '武汉 江汉关 大楼'
    });
    const media = mediaMap.get(seed.id);
    const card: ContentCard = {
      id: `route-${seed.id}`,
      title: `武汉路线：${seed.title}`,
      text: routeText,
      tags: ['wuhan', 'route'].concat(seed.best_for),
      keywords: [seed.title].concat(seedStops).concat(seed.best_for),
      content_type: 'route_seed',
      source: {
        file: '2026武汉旅游产品手册.pdf',
        pages: seed.pdf_pages
      }
    };
    if (media !== undefined) {
      card.media_refs = [media];
    }
    return card;
  }

  private static normalize(text: string): string {
    const normalized = text.normalize('NFKC').toLowerCase();
    let output = '';
    for (let index = 0; index < normalized.length; index += 1) {
      const char = normalized.charAt(index);
      if (/[0-9a-z\u4e00-\u9fff]/.test(char)) {
        output += char;
      }
    }
    return output;
  }

  private static grams(text: string, size: number): Set<string> {
    const normalized = LocalContentIndex.normalize(text);
    const output = new Set<string>();
    if (normalized.length <= size) {
      if (normalized.length > 0) {
        output.add(normalized);
      }
      return output;
    }
    for (let index = 0; index <= normalized.length - size; index += 1) {
      output.add(normalized.substring(index, index + size));
    }
    return output;
  }

  private static intersectionSize(left: Set<string>, right: Set<string>): number {
    let count = 0;
    left.forEach((value: string) => {
      if (right.has(value)) {
        count += 1;
      }
    });
    return count;
  }

  search(
    query: string,
    tags: string[] = [],
    topK: number = 4
  ): ContentHit[] {
    const normalizedQuery = LocalContentIndex.normalize(query);
    if (normalizedQuery.length < 2) {
      return [];
    }
    const queryBi = LocalContentIndex.grams(query, 2);
    const queryTri = LocalContentIndex.grams(query, 3);
    const hits: ContentHit[] = [];
    for (const card of this.cards) {
      if (
        tags.length > 0 &&
        !tags.some((tag: string) => card.tags.includes(tag))
      ) {
        continue;
      }
      const title = LocalContentIndex.normalize(card.title);
      const body = LocalContentIndex.normalize(card.text);
      const keywords = new Set<string>();
      for (const keyword of card.keywords) {
        keywords.add(LocalContentIndex.normalize(keyword));
      }
      if (card.aliases !== undefined) {
        for (const alias of card.aliases) {
          keywords.add(LocalContentIndex.normalize(alias));
        }
      }
      let score = 0;
      if (normalizedQuery.length > 0 && keywords.has(normalizedQuery)) {
        score += 40;
      }
      keywords.forEach((keyword: string) => {
        if (keyword.length > 0 && normalizedQuery.includes(keyword)) {
          score += 8 + Math.min(keyword.length, 6) * 1.5;
        }
      });
      if (normalizedQuery.length > 0 && title.includes(normalizedQuery)) {
        score += 30;
      }
      if (normalizedQuery.length > 0 && body.includes(normalizedQuery)) {
        score += 12;
      }
      score += 3 * LocalContentIndex.intersectionSize(
        queryTri,
        LocalContentIndex.grams(card.title, 3)
      );
      score += 2 * LocalContentIndex.intersectionSize(
        queryBi,
        LocalContentIndex.grams(card.title, 2)
      );
      score += 1.5 * LocalContentIndex.intersectionSize(
        queryTri,
        LocalContentIndex.grams(card.text, 3)
      );
      score += 0.7 * LocalContentIndex.intersectionSize(
        queryBi,
        LocalContentIndex.grams(card.text, 2)
      );
      if (score > 0) {
        hits.push({ card: card, score: score });
      }
    }
    hits.sort((left: ContentHit, right: ContentHit) => {
      if (right.score !== left.score) {
        return right.score - left.score;
      }
      return left.card.id.localeCompare(right.card.id);
    });
    return hits.slice(0, Math.max(1, Math.min(topK, 12)));
  }
}

export class LocalRoutePlanner {
  private readonly demoRoute: DemoRouteBundle;
  private readonly routeMap = new Map<string, RouteSeed>();

  constructor(
    routes: RouteSeedsBundle,
    demoRoute: DemoRouteBundle
  ) {
    this.demoRoute = demoRoute;
    for (const seed of routes.route_seeds) {
      this.routeMap.set(seed.id, seed);
    }
  }

  private selectSeed(query: string): RouteSeed | null {
    if (/散步|江边|江滩|不想跨江|不跨江|city walk|riverside|riverfront|no cross-river|don't cross the river/i.test(query)) {
      const seed = this.routeMap.get('hankou_citywalk');
      if (seed !== undefined) {
        return seed;
      }
    }
    const matchers: Array<Array<string>> = [
      ['东湖|绿道|磨山|凌波门|湖边|East Lake|greenway|Moshan|Lingbo Gate|lakeside', 'east_lake'],
      ['黄鹤楼|长江大桥|一桥两山|龟山|晴川阁|跨江|江汉揽胜|Yellow Crane Tower|Yangtze River Bridge|Gui Mountain|Qingchuan Pavilion|cross-river',
        'river_and_towers'],
      ['博物馆|武汉大学|楚河汉街|荆楚|文脉|museum|Wuhan University|Chu River and Han Street|Jingchu|cultural heritage', 'jingchu_culture'],
      ['木兰|乡村|亲子|家庭|近郊|Mulan|countryside|family|suburbs', 'rural_leisure'],
      ['科技馆|建筑科技馆|光谷空轨|科技研学|science museum|technology museum|Optics Valley Sky Rail|STEM', 'technology_study'],
      ['欢乐谷|乐园|梦时代|动物园|潮玩|Happy Valley|theme park|Dream Plaza|zoo', 'play_parks'],
      ['樱花|荷花|梅花|赏花|花海|cherry blossom|lotus|plum blossom|flowers', 'seasonal_flowers'],
      ['革命|辛亥|八七会议|八路军|二七|红色|revolution|Xinhai|red heritage', 'red_heritage'],
      ['老汉口|江汉关|江汉路|黎黄陂路|巴公房子|智民里|Hankou|Jianghan|Lihuangpi|Bagong House|Zhiminli',
        'hankou_citywalk']
    ];
    let best: RouteSeed | null = null;
    let bestScore = 0;
    for (const matcher of matchers) {
      const matches = query.match(new RegExp(matcher[0], 'gi'));
      const score = matches === null ? 0 : matches.length;
      if (score <= bestScore) {
        continue;
      }
      const seed = this.routeMap.get(matcher[1]);
      if (seed !== undefined) {
        best = seed;
        bestScore = score;
      }
    }
    return best;
  }

  build(
    minutes: number,
    query: string,
    routeId?: string,
    origin?: string,
    constraints?: LocalConstraints
  ): RoutePlan {
    const safeMinutes = Math.max(30, Math.min(minutes, 480));
    const communityVisit =
      constraints?.area === '智民里' ||
      /数命\s*SPU\s*社区|数命社区|SPU社区|智民里/i.test(query);
    const avoidCrossRiver =
      constraints?.avoid_cross_river === true ||
      /别跨江|不要跨江|不跨江|不过江|别过江|留在汉口|只在汉口|no cross-river|stay in Hankou/i.test(
        query
      );
    if (communityVisit) {
      return this.applyConstraints(
        this.buildCommunityPlan(
          safeMinutes,
          query,
          origin,
          constraints
        ),
        constraints
      );
    }
    let seed: RouteSeed | null = null;
    if (
      !avoidCrossRiver &&
      routeId !== undefined &&
      routeId.length > 0
    ) {
      const known = this.routeMap.get(routeId);
      if (known !== undefined) {
        seed = known;
      }
    }
    if (avoidCrossRiver) {
      seed = this.routeMap.get('hankou_citywalk') ?? null;
    }
    if (seed === null) {
      seed = this.selectSeed(query);
    }
    if (
      seed === null &&
      safeMinutes >= 240 &&
      /全天|一天|一日|full[- ]day|whole day/i.test(query)
    ) {
      seed = this.routeMap.get('river_and_towers') ?? null;
    }
    let plan: RoutePlan;
    if (seed !== null) {
      plan = this.buildSeedPlan(seed, safeMinutes, query, origin);
    } else {
      plan = this.buildDemoPlan(safeMinutes, origin);
    }
    return this.applyConstraints(plan, constraints);
  }

  private buildCommunityPlan(
    minutes: number,
    query: string,
    origin?: string,
    constraints?: LocalConstraints
  ): RoutePlan {
    const start =
      origin !== undefined && origin.length > 0 ?
        origin :
        (
          /武汉站|汉口站|武昌站|武汉天河机场|天河机场|智民里|光谷创新天地/i.test(
            query
          ) ?
            (query.match(
              /武汉站|汉口站|武昌站|武汉天河机场|天河机场|智民里|光谷创新天地/i
            )?.[0] ?? '当前位置') :
            '当前位置'
        );
    const useOpticsValley =
      /光谷创新天地|光谷/.test(query) &&
      !/智民里|江岸/i.test(query);
    const communityName = useOpticsValley ?
      '数命社区（光谷创新天地）' :
      '数命社区（江岸智民里）';
    const lowWalking =
      constraints?.low_walking === true ||
      constraints?.has_elderly === true;
    const rainy = constraints?.weather_sensitive === true;
    const stops: RouteStop[] = [];
    if (
      start !== '当前位置' &&
      !/智民里|数命社区|光谷创新天地/.test(start)
    ) {
      const transferMinutes = Math.min(
        40,
        Math.max(25, Math.floor(minutes * 0.22))
      );
      stops.push({
        name: `${start}接驳至${communityName}`,
        duration_minutes: transferMinutes,
        note: start.includes('武汉站') ?
          '武汉站到江岸需跨江一次；线路、方式和准确用时需地图核验' :
          '机动预留；线路、交通方式和准确用时需地图核验'
      });
    }
    const communityMinutes = Math.min(
      40,
      Math.max(25, Math.floor(minutes * 0.3))
    );
    stops.push({
      name: communityName,
      duration_minutes: communityMinutes,
      note: '具体楼栋、访客入口、开放接待和预约状态需官方确认'
    });
    if (!lowWalking && !rainy) {
      const nearbyMinutes = Math.min(
        25,
        Math.max(15, Math.floor(minutes * 0.12))
      );
      stops.push({
        name: '黎黄陂路与巴公房子周边短段',
        duration_minutes: nearbyMinutes,
        note: '只在时间和体力允许时走，不承诺开放或客流'
      });
    }
    const restMinutes = Math.min(
      25,
      Math.max(15, Math.floor(minutes * 0.12))
    );
    stops.push({
      name: rainy ? '附近室内坐下休息或轻食' : '附近坐下休息或轻食',
      duration_minutes: restMinutes,
      note: '具体店铺、营业和排队状态出发前确认'
    });
    const usedMinutes = stops.reduce((sum: number, stop: RouteStop) =>
      sum + stop.duration_minutes, 0);
    const remaining = Math.max(0, minutes - usedMinutes);
    const returnMinutes = Math.min(
      25,
      Math.max(15, Math.floor(remaining * 0.65)),
      remaining
    );
    if (returnMinutes >= 10) {
      stops.push({
        name: `预留返回${start}与机动时间`,
        duration_minutes: returnMinutes,
        note: '根据现场交通和体力调整'
      });
    }
    const total = stops.reduce((sum: number, stop: RouteStop) =>
      sum + stop.duration_minutes, 0);
    const adaptations: string[] = [];
    if (lowWalking) {
      adaptations.push('减少连续步行，优先保留社区停留与坐下休息');
    }
    if (rainy) {
      adaptations.push('雨天优先室内或有遮蔽的停留点');
    }
    adaptations.push('到达江岸后不再跨江往返；必要接驳除外');
    return {
      route_id: 'community_hankou_half_day',
      title: start === '当前位置' ?
        '江岸社区慢行线' :
        `${start}到达后的江岸社区慢行线`,
      estimated_total_minutes: total,
      available_minutes: minutes,
      origin: start,
      stops: stops,
      source_file: '2026武汉旅游产品手册.pdf；数命SPU社区说明.docx',
      source_pages: this.demoRoute.source_pages,
      truth_boundary:
        'CURATED_COMMUNITY_ROUTE_CANDIDATE; 接驳耗时、楼栋入口、开放、天气和客流需出发前核验',
      change_summary: [],
      adaptation: adaptations
    };
  }

  private buildDemoPlan(minutes: number, origin?: string): RoutePlan {
    const variants = this.demoRoute.variants.slice();
    variants.sort((left: DemoRouteVariant, right: DemoRouteVariant) =>
      right.max_minutes - left.max_minutes);
    let selected = variants[variants.length - 1];
    for (const variant of variants) {
      if (minutes <= variant.max_minutes) {
        selected = variant;
      }
    }
    let stops: RouteStop[] = selected.stops.map((stop: DemoRouteStop): RouteStop => {
      const routeStop: RouteStop = {
        name: stop.name,
        duration_minutes: stop.duration_minutes,
        note: stop.note
      };
      return routeStop;
    });
    let total = stops.reduce((sum: number, stop: RouteStop) =>
      sum + stop.duration_minutes, 0);
    if (total > minutes) {
      const kept: RouteStop[] = [];
      let running = 0;
      for (const stop of stops) {
        if (running + stop.duration_minutes > minutes) {
          continue;
        }
        kept.push(stop);
        running += stop.duration_minutes;
      }
      stops = kept;
      total = running;
    }
    return {
      route_id: this.demoRoute.route_id,
      title: '江岸老汉口连续漫游',
      estimated_total_minutes: total,
      available_minutes: minutes,
      origin: origin ?? this.demoRoute.origin,
      stops: stops,
      source_file: '2026武汉旅游产品手册.pdf',
      source_pages: this.demoRoute.source_pages,
      truth_boundary:
        'CURATED_DEMO_ESTIMATE; 开放时间、天气、交通和客流必须出发前重新核验'
    };
  }

  private buildSeedPlan(
    seed: RouteSeed,
    minutes: number,
    query: string,
    origin?: string
  ): RoutePlan {
    let names = seed.stops?.slice() ?? [];
    if (names.length === 0 && seed.stops_by_season !== undefined) {
      const spring = seed.stops_by_season['spring'];
      if (spring !== undefined) {
        names = spring.slice();
      }
    }
    if (names.length === 0) {
      return this.buildDemoPlan(minutes, origin);
    }
    const anchors = [
      '黄鹤楼', '长江大桥', '江汉关', '汉口江滩', '东湖',
      '黎黄陂路', '巴公房子', '湖北省博物馆', '武汉大学',
      '楚河汉街', '龟山', '晴川阁'
    ].filter((token: string) => query.includes(token));
    const preferred: string[] = [];
    for (const token of anchors) {
      for (const name of names) {
        if (name.includes(token) && !preferred.includes(name)) {
          preferred.push(name);
        }
      }
    }
    if (/江边|江滩|散步|走走|夜游|不想跨江|riverside|riverfront|walk|night view|no cross-river/i.test(query)) {
      for (const token of ['江滩', '新天地', '夜游', '江汉关', '黎黄陂路']) {
        for (const name of names) {
          if (name.includes(token) && !preferred.includes(name)) {
            preferred.push(name);
          }
        }
      }
    }
    names = preferred.concat(names.filter((name: string) =>
      !preferred.includes(name)));
    let stopCount = 0;
    if (minutes <= 60) {
      stopCount = Math.min(2, names.length);
    } else if (minutes <= 90) {
      stopCount = Math.min(4, names.length);
    } else if (minutes <= 120) {
      stopCount = Math.min(5, names.length);
    } else {
      stopCount = Math.min(6, names.length);
    }
    const selected = names.slice(0, stopCount);
    const returnMinutes = Math.min(15, Math.max(5, Math.floor(minutes / 10)));
    const budget = Math.max(10, minutes - returnMinutes);
    const perStop = Math.max(
      8,
      Math.floor(budget / Math.max(1, selected.length))
    );
    const stops: RouteStop[] = selected.map((name: string): RouteStop => {
      const routeStop: RouteStop = {
        name: name,
        duration_minutes: perStop,
        note: '候选停留时间，不含精确交通与排队时间'
      };
      return routeStop;
    });
    stops.push({
      name: '预留返程与机动时间',
      duration_minutes: returnMinutes,
      note: '根据当前位置和交通状态调整'
    });
    let total = stops.reduce((sum: number, stop: RouteStop) =>
      sum + stop.duration_minutes, 0);
    if (total > minutes && stops.length > 1) {
      stops.pop();
      total = stops.reduce((sum: number, stop: RouteStop) =>
        sum + stop.duration_minutes, 0);
    }
    return {
      route_id: seed.id,
      title: `武汉路线：${seed.title}`,
      estimated_total_minutes: total,
      available_minutes: minutes,
      origin: origin ?? '当前位置',
      stops: stops,
      source_file: '2026武汉旅游产品手册.pdf',
      source_pages: seed.pdf_pages,
      truth_boundary:
        'CURATED_ROUTE_CANDIDATE; 交通、开放时间、天气、预约和客流需当天核验'
    };
  }

  private applyConstraints(
    source: RoutePlan,
    constraints?: LocalConstraints
  ): RoutePlan {
    if (constraints === undefined) {
      return source;
    }
    const plan: RoutePlan = {
      route_id: source.route_id,
      title: source.title,
      estimated_total_minutes: source.estimated_total_minutes,
      available_minutes: source.available_minutes,
      origin: source.origin,
      stops: source.stops.map((stop: RouteStop): RouteStop => {
        const routeStop: RouteStop = {
          name: stop.name,
          duration_minutes: stop.duration_minutes,
          note: stop.note
        };
        return routeStop;
      }),
      source_file: source.source_file,
      source_pages: source.source_pages,
      truth_boundary: source.truth_boundary,
      change_summary: source.change_summary?.slice() ?? [],
      adaptation: source.adaptation?.slice() ?? []
    };
    if (constraints.avoid_cross_river === true) {
      plan.stops = plan.stops.filter((stop: RouteStop) =>
        !/龟山|晴川阁|黄鹤楼|长江大桥|斗级营|中华路城市阳台/.test(
          stop.name
        )
      );
      plan.estimated_total_minutes =
        plan.stops.reduce((sum: number, stop: RouteStop) =>
          sum + stop.duration_minutes, 0);
      plan.adaptation?.push(
        '城内停留不安排跨江点位；到达江岸的必要接驳除外'
      );
    }
    const attractions = plan.stops.filter((stop: RouteStop) =>
      !stop.name.includes('返程'));
    const returnStops = plan.stops.filter((stop: RouteStop) =>
      stop.name.includes('返程'));
    let maxAttractions = 0;
    if (constraints.low_walking === true) {
      maxAttractions = 2;
      plan.adaptation?.push('减少步行点位，优先保留核心停留');
    } else if (
      constraints.has_elderly === true ||
      constraints.has_child === true
    ) {
      maxAttractions = 3;
      plan.adaptation?.push('缩短连续游览段，为休息留出余量');
    }
    if (
      plan.route_id !== 'community_hankou_half_day' &&
      maxAttractions > 0 &&
      attractions.length > maxAttractions
    ) {
      plan.stops = attractions.slice(0, maxAttractions).concat(returnStops);
      plan.estimated_total_minutes =
        plan.stops.reduce((sum: number, stop: RouteStop) =>
          sum + stop.duration_minutes, 0);
    }
    if (constraints.avoid_queue === true) {
      for (const stop of plan.stops) {
        stop.note = `${stop.note}；该点不承诺无需排队`;
      }
      plan.adaptation?.push('避开热门排队时段，但不承诺现场无需排队');
    }
    if (constraints.weather_sensitive === true) {
      plan.adaptation?.push('遇到降雨时优先选择室内或短时停留点');
    }
    return plan;
  }
}

export class LocalCityServices {
  private readonly merchants: MerchantBundle;
  private weatherCache: LocalCityServiceResult | null = null;
  private weatherCacheAt = 0;

  constructor(merchants: MerchantBundle) {
    this.merchants = merchants;
  }

  places(text: string, scope?: string): LocalCityServiceResult {
    const tokens = [
      '吃饭', '饿', '想吃', '热乎', '汤', '面', '美食', '小吃',
      '早餐', '过早', '宵夜', '烧烤', '火锅', '咖啡', '西餐',
      '湖北菜', '逛街', '商场', '购物', '约会', '江边', '江滩',
      '散步', '走走', '逛逛', '夜景', '老建筑', '晚饭', '午饭',
      '夜宵', '烟火气', '坐坐', '聚餐', '饭局'
    ].filter((token: string) => text.includes(token));
    const placeNames = [
      '吉庆街', '户部巷', '粮道街', '万松园', '水塔',
      '江汉路', '黎黄陂路', '楚河汉街', '光谷'
    ];
    for (const name of placeNames) {
      if (text.includes(name) && !tokens.includes(name)) {
        tokens.push(name);
      }
    }
    const riverOnly = /江边|江滩/.test(text);
    let candidates = this.merchants.entries.slice();
    if (riverOnly) {
      candidates = candidates.filter((entry: MerchantEntry) =>
        entry.category === '江边散步' ||
        entry.tags.includes('江边') ||
        entry.tags.includes('江滩'));
    }
    const ranked: MerchantEntry[] = candidates.slice();
    ranked.sort((left: MerchantEntry, right: MerchantEntry) => {
      return this.placeScore(right, tokens, riverOnly, scope) -
        this.placeScore(left, tokens, riverOnly, scope);
    });
    const items: LocalPlaceItem[] = ranked.slice(0, 5)
      .filter((entry: MerchantEntry) =>
        this.placeScore(entry, tokens, riverOnly, scope) > 0)
      .map((entry: MerchantEntry): LocalPlaceItem => {
        const place: LocalPlaceItem = {
          name: entry.name,
          category: entry.category,
          district: entry.district,
          area: entry.area,
          summary: entry.summary,
          highlights: entry.highlights,
          map_url: `https://uri.amap.com/search?keyword=${
            encodeURIComponent(entry.map_keyword)}`
        };
        return place;
      });
    if (items.length === 0) {
      throw new Error('LOCAL_PLACES_NO_MATCH');
    }
    return {
      kind: 'places',
      scope: scope ?? this.inferDistrict(text) ?? '武汉',
      query: text,
      items: items,
      source: this.merchants.source,
      truth_boundary:
        '这是旅游目录候选，不保证实时营业、排队、价格或预约状态；出发前请在地图中再次确认。'
    };
  }

  private placeScore(
    entry: MerchantEntry,
    tokens: string[],
    riverOnly: boolean,
    scope?: string
  ): number {
    let score = 0;
    if (scope !== undefined && entry.district === scope) {
      score += 8;
    }
    const haystack = `${entry.name} ${entry.category} ${entry.area} ${
      entry.tags.join(' ')}`;
    for (const token of tokens) {
      if (haystack.includes(token)) {
        score += 3;
      }
    }
    if (/热乎|汤|面/.test(tokens.join('')) &&
      (entry.category === '过早街' || entry.category === '美食街')) {
      score += 6;
    }
    if (riverOnly && entry.category === '江边散步') {
      score += 10;
    }
    if (tokens.length === 0 &&
      ['美食街', '过早街', '商业街区'].includes(entry.category)) {
      score += 2;
    }
    return score;
  }

  private inferDistrict(text: string): string | null {
    const match = text.match(/江岸|江汉|硚口|汉阳|武昌|洪山|青山/);
    return match === null ? null : `${match[0]}区`;
  }

  async weather(): Promise<LocalCityServiceResult> {
    if (
      this.weatherCache !== null &&
      Date.now() - this.weatherCacheAt < 10 * 60 * 1000
    ) {
      return this.weatherCache;
    }
    const request = http.createHttp();
    try {
      const url =
        'https://api.open-meteo.com/v1/forecast?' +
        'latitude=30.5928&longitude=114.3055&current=' +
        'temperature_2m,apparent_temperature,relative_humidity_2m,' +
        'precipitation,weather_code,wind_speed_10m&daily=' +
        'weather_code,temperature_2m_max,temperature_2m_min,' +
        'precipitation_probability_max&timezone=Asia%2FShanghai&forecast_days=2';
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 8000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING,
        usingCache: true
      });
      if (response.responseCode !== 200 || typeof response.result !== 'string') {
        throw new Error(`WEATHER_HTTP_${response.responseCode}`);
      }
      const payload = JSON.parse(response.result) as WeatherPayload;
      const current = payload.current;
      const daily = payload.daily;
      const result: LocalCityServiceResult = {
        kind: 'weather',
        city: '武汉',
        day_label: '今天',
        condition: this.weatherLabel(current.weather_code),
        temperature_c: current.temperature_2m,
        feels_like_c: current.apparent_temperature,
        humidity_percent: current.relative_humidity_2m,
        precipitation_mm: current.precipitation,
        wind_kmh: current.wind_speed_10m,
        high_c: daily.temperature_2m_max[0],
        low_c: daily.temperature_2m_min[0],
        precipitation_probability: daily.precipitation_probability_max[0],
        observed_at: current.time,
        source: 'Open-Meteo',
        truth_boundary:
          '天气为接口返回的预报或观测摘要，出门前仍需结合系统天气和现场情况核验。'
      };
      this.weatherCache = result;
      this.weatherCacheAt = Date.now();
      return result;
    } finally {
      request.destroy();
    }
  }

  private weatherLabel(code: number): string {
    if (code === 0) {
      return '晴';
    }
    if (code <= 3) {
      return '多云';
    }
    if (code === 45 || code === 48) {
      return '有雾';
    }
    if (code >= 51 && code <= 67) {
      return '有雨';
    }
    if (code >= 71 && code <= 77) {
      return '有雪';
    }
    if (code >= 80 && code <= 82) {
      return '阵雨';
    }
    if (code >= 95) {
      return '雷雨';
    }
    return '天气变化';
  }
}

interface WeatherCurrent {
  temperature_2m: number;
  apparent_temperature: number;
  relative_humidity_2m: number;
  precipitation: number;
  weather_code: number;
  wind_speed_10m: number;
  time: string;
}

interface WeatherDaily {
  weather_code: number[];
  temperature_2m_max: number[];
  temperature_2m_min: number[];
  precipitation_probability_max: number[];
}

interface WeatherPayload {
  current: WeatherCurrent;
  daily: WeatherDaily;
}
