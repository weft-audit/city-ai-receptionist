import {
  ContentCard,
  ContentHit
} from './LocalCoreTypes';
import { LocalContentIndex } from './LocalKnowledge';

const RRF_K: number = 20;
const CHANNEL_EXACT_WEIGHT: number = 1.25;
const CHANNEL_LEXICAL_WEIGHT: number = 1.0;
const CHANNEL_STRUCTURED_WEIGHT: number = 0.8;
const CHANNEL_SEMANTIC_WEIGHT: number = 1.1;
const GENERAL_MIN_SCORE: number = 0.12;
const EXPLICIT_MIN_SCORE: number = 0.06;
const GENERAL_MIN_LENGTH: number = 4;
const EXACT_KNOWLEDGE_ENTITIES: string[] = [
  '黄鹤楼',
  '东湖',
  '湖北省博物馆',
  '江汉关',
  '江汉路',
  '黎黄陂路',
  '巴公房子',
  '智民里',
  '光谷创新天地',
  '汉口老街',
  '昙华林',
  '长江大桥',
  '晴川阁',
  '龟山',
  '蛇山',
  '汉口水塔'
];

const INTENT_TAGS = new Map<string, string[]>();
INTENT_TAGS.set('wuhan', [
  'wuhan', 'history', 'culture', 'geography', 'landmark',
  'seasonal', 'transport'
]);
INTENT_TAGS.set('community', ['community']);
INTENT_TAGS.set('spu_saig', ['spu', 'saig']);
INTENT_TAGS.set('route', ['route', 'wuhan', 'seasonal', 'family']);
INTENT_TAGS.set('local_places', ['merchant', 'food', 'walk']);
INTENT_TAGS.set('weather', ['weather']);

interface RankedCandidate {
  card: ContentCard;
  exact: number;
  lexical: number;
  structured: number;
  semantic: number;
  coverage: number;
  channels: string[];
}

export interface LocalRetrievalDecision {
  hits: ContentHit[];
  mode: string;
  status: string;
  reason_code: string;
  channel_counts: Record<string, number>;
  top_score: number;
}

function normalizeText(text: string): string {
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

function queryTokens(text: string): Set<string> {
  const normalized = normalizeText(text);
  const values = new Set<string>();
  const latin = normalized.match(/[a-z0-9]{2,}/g);
  if (latin !== null) {
    latin.forEach((value: string) => values.add(value));
  }
  for (const size of [2, 3]) {
    if (normalized.length < size) {
      continue;
    }
    for (let index = 0; index <= normalized.length - size; index += 1) {
      values.add(normalized.substring(index, index + size));
    }
  }
  return values;
}

function coverage(tokens: Set<string>, text: string): number {
  if (tokens.size === 0) {
    return 0.0;
  }
  let hits = 0;
  tokens.forEach((token: string) => {
    if (text.includes(token)) {
      hits += 1;
    }
  });
  return hits / tokens.size;
}

function normalizedKeywords(card: ContentCard): string[] {
  const values: string[] = [];
  card.keywords.forEach((value: string) => values.push(normalizeText(value)));
  if (card.aliases !== undefined) {
    card.aliases.forEach((value: string) => values.push(normalizeText(value)));
  }
  return values;
}

function exactStrength(
  query: string,
  keywords: string[],
  title: string
): number {
  if (query.length > 0 && keywords.includes(query)) {
    return 1.0;
  }
  if (query.length > 0 && title.includes(query)) {
    return 0.85;
  }
  let strength = 0.0;
  keywords.forEach((keyword: string) => {
    if (keyword.length >= 3 && query.includes(keyword)) {
      strength = Math.max(
        strength,
        Math.min(0.75, keyword.length / Math.max(1, query.length))
      );
    }
  });
  return strength;
}

function lexicalScore(
  query: string,
  tokens: Set<string>,
  card: ContentCard
): number {
  const title = normalizeText(card.title);
  const body = normalizeText(card.text);
  const tags = card.tags.map((value: string) => normalizeText(value)).join(' ');
  const keywords = normalizedKeywords(card);
  let score =
    2.5 * coverage(tokens, title) +
    1.0 * coverage(tokens, body) +
    1.2 * coverage(tokens, tags);
  if (query.length > 0 && keywords.includes(query)) {
    score += 3.0;
  }
  if (query.length > 0 && title.includes(query)) {
    score += 2.0;
  }
  return score;
}

function structuredScore(
  card: ContentCard,
  intent: string,
  tokens: Set<string>
): number {
  const desired = INTENT_TAGS.get(intent) ?? [];
  let tagHits = 0;
  card.tags.forEach((tag: string) => {
    if (desired.includes(normalizeText(tag))) {
      tagHits += 1;
    }
  });
  let score = Math.min(1.0, tagHits / 3.0);
  if (card.content_type === 'route_seed' && intent === 'route') {
    score += 0.4;
  }
  score += 0.3 * coverage(tokens, normalizeText(`${card.title} ${card.text}`));
  return score;
}

function authority(card: ContentCard): number {
  const file = card.source.file.toLowerCase();
  if (file.endsWith('.pdf') || file.endsWith('.docx')) {
    return 1.0;
  }
  if (card.content_type === 'route_seed') {
    return 0.9;
  }
  if (card.content_type !== undefined &&
    card.content_type.toLowerCase().includes('merchant')) {
    return 0.78;
  }
  return 0.72;
}

function intentPrior(
  card: ContentCard,
  intent: string,
  query: string
): number {
  const normalizedTags = card.tags.map((tag: string) => normalizeText(tag));
  const cardText = normalizeText(`${card.title} ${card.text}`);
  if (intent === 'wuhan' &&
    /过早|美食|热干面|豆皮|汤粉|小吃|吃什么|吃点什么/.test(query)) {
    return normalizedTags.includes('food') ? 1.5 : 0.75;
  }
  if (
    (intent === 'wuhan' || intent === 'community') &&
    /招募|费用|报名|入驻|截止|开放时间|票价|预约|当期|动态/.test(query)
  ) {
    const dynamicTerms: string[] = [
      '招募', '费用', '报名', '入驻', '截止', '开放时间',
      '票价', '预约', '当期', '动态'
    ];
    const queryDynamicTerms = dynamicTerms.filter(
      (term: string) => query.includes(term)
    );
    let overlap = 0;
    for (const term of queryDynamicTerms) {
      if (cardText.includes(term)) {
        overlap += 1;
      }
    }
    const ratio = overlap / Math.max(1, queryDynamicTerms.length);
    if (ratio >= 0.99) {
      return 1.8;
    }
    if (ratio >= 0.5) {
      return 1.25;
    }
    return 0.75;
  }
  if (intent === 'wuhan' && normalizedTags.includes('saig') &&
    !/SAIG|比赛|参赛|城市\s*AI|接待员|产品要求/i.test(query)) {
    return 0.2;
  }
  if (intent === 'wuhan' && normalizedTags.includes('symbols') &&
    !/市树|市花|城市精神|城市符号|盘龙城|每天不一样|敢为人先/.test(query)) {
    return 0.7;
  }
  if (intent === 'wuhan' && normalizedTags.includes('museum') &&
    !/博物馆|编钟|越王勾践|文物|展厅/.test(query)) {
    return 0.65;
  }
  if (intent === 'wuhan' && normalizedTags.includes('city')) {
    return 1.15;
  }
  if (card.content_type !== 'route_seed') {
    return 1.0;
  }
  if (intent === 'route') {
    return 1.15;
  }
  if (intent === 'wuhan') {
    return /路线|行程|怎么走|安排|半日|一日|散步|游玩/.test(query) ?
      1.05 : 0.45;
  }
  if (intent === 'community' || intent === 'spu_saig') {
    return 0.2;
  }
  return 0.8;
}

export function hasExactKnowledgeEntity(
  content: LocalContentIndex,
  text: string
): boolean {
  const normalized = normalizeText(text);
  if (normalized.length === 0) {
    return false;
  }
  if (content.cards.length === 0) {
    return false;
  }
  const exactCardMatch = content.cards.some((card: ContentCard) =>
    normalizedKeywords(card).some(
      (value: string) => value === normalized
    )
  );
  if (exactCardMatch) {
    return true;
  }
  return EXACT_KNOWLEDGE_ENTITIES.some(
    (value: string) => normalized.includes(normalizeText(value))
  );
}

function rankIds(
  candidates: RankedCandidate[],
  channel: string
): string[] {
  const ranked = candidates.slice()
    .filter((item: RankedCandidate) => {
      if (channel === 'exact') {
        return item.exact > 0;
      }
      if (channel === 'lexical') {
        return item.lexical > 0;
      }
      if (channel === 'structured') {
        return item.structured > 0;
      }
      return item.semantic > 0;
    })
    .sort((left: RankedCandidate, right: RankedCandidate) => {
      const leftScore = channel === 'exact' ? left.exact :
        channel === 'lexical' ? left.lexical :
        channel === 'structured' ? left.structured : left.semantic;
      const rightScore = channel === 'exact' ? right.exact :
        channel === 'lexical' ? right.lexical :
        channel === 'structured' ? right.structured : right.semantic;
      if (rightScore !== leftScore) {
        return rightScore - leftScore;
      }
      return left.card.id.localeCompare(right.card.id);
    })
    .slice(0, 20);
  return ranked.map((item: RankedCandidate) => item.card.id);
}

export function retrieveHybridKnowledge(
  content: LocalContentIndex,
  query: string,
  intent: string,
  allowGeneral: boolean,
  topK: number = 4,
  semanticScores: Map<string, number> = new Map<string, number>()
): LocalRetrievalDecision {
  const normalizedQuery = normalizeText(query);
  const mode = intent === 'general' ? 'general' : 'explicit';
  if (intent === 'general' &&
    (!allowGeneral || normalizedQuery.length < GENERAL_MIN_LENGTH)) {
    return {
      hits: [],
      mode: mode,
      status: 'SKIPPED',
      reason_code: 'GENERAL_RETRIEVAL_NOT_REQUESTED',
      channel_counts: {
        'exact': 0, 'lexical': 0, 'structured': 0, 'semantic': 0
      },
      top_score: 0.0
    };
  }

  const tokens = queryTokens(query);
  const candidates: RankedCandidate[] = content.cards.map(
    (card: ContentCard): RankedCandidate => {
      const keywords = normalizedKeywords(card);
      const title = normalizeText(card.title);
      return {
        card: card,
        exact: exactStrength(normalizedQuery, keywords, title),
        lexical: lexicalScore(normalizedQuery, tokens, card),
        structured: structuredScore(card, intent, tokens),
        semantic: semanticScores.get(card.id) ?? 0.0,
        coverage: coverage(tokens, normalizeText(card.text)),
        channels: []
      };
    }
  );
  const exactIds = rankIds(candidates, 'exact');
  const lexicalIds = rankIds(candidates, 'lexical');
  const structuredIds = rankIds(candidates, 'structured');
  const semanticIds = rankIds(candidates, 'semantic');
  const channelCounts: Record<string, number> = {
    'exact': exactIds.length,
    'lexical': lexicalIds.length,
    'structured': structuredIds.length,
    'semantic': semanticIds.length
  };

  const fused: ContentHit[] = [];
  let topScore = 0.0;
  candidates.forEach((item: RankedCandidate) => {
    let score = 0.0;
    const exactIndex = exactIds.indexOf(item.card.id);
    if (exactIndex >= 0) {
      score += CHANNEL_EXACT_WEIGHT / (RRF_K + exactIndex + 1);
      item.channels.push('exact');
    }
    const lexicalIndex = lexicalIds.indexOf(item.card.id);
    if (lexicalIndex >= 0) {
      score += CHANNEL_LEXICAL_WEIGHT / (RRF_K + lexicalIndex + 1);
      item.channels.push('lexical');
    }
    const structuredIndex = structuredIds.indexOf(item.card.id);
    if (structuredIndex >= 0) {
      score += CHANNEL_STRUCTURED_WEIGHT / (RRF_K + structuredIndex + 1);
      item.channels.push('structured');
    }
    const semanticIndex = semanticIds.indexOf(item.card.id);
    if (semanticIndex >= 0) {
      score += CHANNEL_SEMANTIC_WEIGHT / (RRF_K + semanticIndex + 1);
      item.channels.push('semantic');
    }
    score *= intentPrior(item.card, intent, query);
    if (item.channels.length === 0) {
      return;
    }
    topScore = Math.max(topScore, score);
    const hit: ContentHit = {
      card: item.card,
      score: score,
      native_score: item.lexical,
      coverage: item.coverage,
      authority: authority(item.card),
      confidence: Math.min(1.0, item.coverage * 0.7 + item.exact * 0.3),
      semantic_score: item.semantic,
      status: 'current',
      channels: item.channels
    };
    fused.push(hit);
  });
  fused.sort((left: ContentHit, right: ContentHit) => {
    if (right.score !== left.score) {
      return right.score - left.score;
    }
    if ((right.coverage ?? 0) !== (left.coverage ?? 0)) {
      return (right.coverage ?? 0) - (left.coverage ?? 0);
    }
    return left.card.id.localeCompare(right.card.id);
  });
  let threshold = intent === 'general' ?
    GENERAL_MIN_SCORE : EXPLICIT_MIN_SCORE;
  if (semanticIds.length > 0) {
    threshold = Math.min(threshold, 0.045);
  }
  const floor = topScore > 0 ? Math.max(threshold, topScore * 0.5) : threshold;
  const hits = fused
    .filter((hit: ContentHit) => hit.score >= floor)
    .slice(0, Math.max(1, Math.min(topK, 8)));
  if (hits.length === 0) {
    return {
      hits: [],
      mode: mode,
      status: 'EMPTY',
      reason_code: intent === 'general' ?
        'GENERAL_NO_RELEVANT_KNOWLEDGE' : 'EXPLICIT_NO_RELEVANT_KNOWLEDGE',
      channel_counts: channelCounts,
      top_score: topScore
    };
  }
  const ready = hits.some((hit: ContentHit) =>
    (hit.coverage ?? 0) >= 0.2 ||
    (hit.channels?.includes('exact') ?? false) ||
    (hit.channels?.includes('semantic') ?? false));
  return {
    hits: hits,
    mode: mode,
    status: ready ? 'READY' : 'PARTIAL',
    reason_code: ready ? 'HYBRID_RELEVANT_KNOWLEDGE' :
      'HYBRID_PARTIAL_KNOWLEDGE',
    channel_counts: channelCounts,
    top_score: topScore
  };
}
