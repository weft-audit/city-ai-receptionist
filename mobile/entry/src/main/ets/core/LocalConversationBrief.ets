import { TaskState } from '../services/SaigClient';
import { speechSafeText } from './LocalReceptionVoice';

export interface ConversationTurn {
  role: string;
  text: string;
}

export interface DateRepairResult {
  text: string;
  changed: boolean;
}

function trimText(value: string, maxChars: number): string {
  const compact = value.replace(/\s+/g, ' ').trim();
  if (compact.length <= maxChars) {
    return compact;
  }
  const cut = compact.substring(0, maxChars);
  const boundary = Math.max(
    cut.lastIndexOf('。'),
    cut.lastIndexOf('！'),
    cut.lastIndexOf('？'),
    cut.lastIndexOf('.'),
    cut.lastIndexOf('!'),
    cut.lastIndexOf('?')
  );
  return boundary >= Math.floor(maxChars * 0.55) ?
    cut.substring(0, boundary + 1).trim() :
    `${cut.trim()}…`;
}

function firstSentences(value: string, maxSentences: number, maxChars: number): string {
  const matches = value.match(/[^。！？!?]+[。！？!?]?/g) ?? [value];
  const sentences: string[] = [];
  for (const raw of matches) {
    const sentence = raw.replace(/\s+/g, ' ').trim();
    if (sentence.length === 0) {
      continue;
    }
    if (
      /^(?:来源|资料来源|数据边界|事实边界|说明)[：:]/.test(sentence) ||
      /^https?:/i.test(sentence)
    ) {
      continue;
    }
    const candidate = sentences.concat([sentence]).join(' ');
    if (candidate.length > maxChars && sentences.length > 0) {
      break;
    }
    sentences.push(sentence);
    if (sentences.length >= maxSentences || candidate.length >= maxChars) {
      break;
    }
  }
  return trimText(sentences.join(' '), maxChars);
}

export function compactConversationBrief(
  history: ConversationTurn[],
  maxTurns: number = 6
): string[] {
  if (history.length === 0) {
    return [];
  }
  const start = Math.max(0, history.length - maxTurns);
  const lines: string[] = [];
  for (let index = start; index < history.length; index += 1) {
    const turn = history[index];
    const role = turn.role === 'user' ? '用户' : '助手';
    const text = turn.role === 'assistant' ?
      firstSentences(speechSafeText(turn.text), 2, 220) :
      trimText(turn.text, 240);
    if (text.length > 0) {
      lines.push(`${role}：${text}`);
    }
  }
  return lines;
}

function textOf(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value.trim() : '';
}

function numberOf(record: Record<string, Object>, key: string): number {
  const value = record[key];
  return typeof value === 'number' ? value : Number.NaN;
}

function booleanOf(record: Record<string, Object>, key: string): boolean {
  return record[key] === true;
}

function addFact(facts: string[], label: string, value: string): void {
  if (value.length > 0) {
    facts.push(`${label}：${value}`);
  }
}

function orderLabel(orderType: string): string {
  const labels: Record<string, string> = {
    'LOCAL_TIME': '读取本地时间',
    'SHORT_ROUTE': '短时路线',
    'FOOD_LEISURE': '本地餐饮与休闲',
    'HOTEL_RECOMMENDATION': '住宿候选',
    'TICKET_RECOMMENDATION': '交通票务',
    'WUHAN_GUIDE': '武汉城市讲解',
    'COMMUNITY': '数命社区讲解',
    'SPU_SAIG': 'SPU / SAIG 规则',
    'CITY_SERVICE': '城市服务',
    'GENERAL_RECEPTION': '城市接待'
  };
  return labels[orderType] ?? orderType;
}

export function buildTaskStateBrief(task: TaskState): string {
  const facts: string[] = [];
  addFact(facts, '当前任务', orderLabel(task.order_type));
  addFact(facts, '任务状态', task.status);
  const constraints = task.constraints;
  const duration = numberOf(constraints, 'duration_minutes');
  if (!Number.isNaN(duration)) {
    addFact(facts, '可用时间', `${duration} 分钟`);
  }
  const budget = numberOf(constraints, 'budget_cny_per_person');
  if (!Number.isNaN(budget)) {
    addFact(facts, '人均预算', `${budget} 元`);
  }
  const partySize = numberOf(constraints, 'party_size');
  if (!Number.isNaN(partySize)) {
    addFact(facts, '同行人数', `${partySize} 人`);
  }
  addFact(facts, '活动区域', textOf(constraints, 'area'));
  addFact(facts, '出发区域', textOf(constraints, 'start_area'));
  addFact(facts, '出发地', textOf(constraints, 'travel_origin'));
  addFact(facts, '目的地', textOf(constraints, 'travel_destination'));
  addFact(facts, '日期表达', textOf(constraints, 'travel_time'));
  const modes = constraints['travel_modes'];
  if (Array.isArray(modes) && modes.length > 0) {
    addFact(facts, '交通方式', modes.join('/'));
  }
  if (booleanOf(constraints, 'has_elderly')) {
    facts.push('同行约束：有老人');
  }
  if (booleanOf(constraints, 'has_child')) {
    facts.push('同行约束：有儿童');
  }
  if (booleanOf(constraints, 'low_walking')) {
    facts.push('路线约束：少走路');
  }
  if (booleanOf(constraints, 'avoid_cross_river')) {
    facts.push('路线约束：不跨江');
  }
  if (booleanOf(constraints, 'avoid_queue')) {
    facts.push('餐饮约束：避开排队');
  }
  if (booleanOf(constraints, 'weather_sensitive')) {
    facts.push('天气约束：下雨或带伞');
  }
  if (task.missing_info.length > 0) {
    addFact(facts, '仍未确认', task.missing_info.join('、'));
  }
  if (task.change_summary.length > 0) {
    addFact(facts, '本轮变化', task.change_summary.join('；'));
  }
  return facts.length > 0 ? facts.join('；') : '当前任务没有额外结构化约束。';
}

export function buildDateResolutionBrief(
  travelTime: string,
  resolvedDate: string
): string {
  if (travelTime.length === 0 || resolvedDate.length === 0) {
    return '';
  }
  return `日期解析事实：用户这次说“${travelTime}”，任务时间轴解析为 ${resolvedDate}。` +
    `回答必须把这个绝对日期说清楚，不得把 ${resolvedDate} 改称“明天”或“次日”，` +
    '也不得把用户没有说过的日期当成用户要求。';
}

function padDate(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

function dateInText(value: string): string {
  const iso = value.match(/(20\d{2})[-/](\d{1,2})[-/](\d{1,2})/);
  if (iso !== null) {
    return `${iso[1]}-${padDate(parseInt(iso[2]))}-${padDate(parseInt(iso[3]))}`;
  }
  const monthDay = value.match(/(\d{1,2})月(\d{1,2})[日号]/);
  if (monthDay !== null) {
    return `${padDate(parseInt(monthDay[1]))}-${padDate(parseInt(monthDay[2]))}`;
  }
  const dayOnly = value.match(/(?:^|[^\d])(\d{1,2})[日号]/);
  if (dayOnly !== null) {
    return `--${padDate(parseInt(dayOnly[1]))}`;
  }
  return '';
}

function sameDate(partialDate: string, resolvedDate: string): boolean {
  if (partialDate.length === 0 || resolvedDate.length === 0) {
    return false;
  }
  if (partialDate.startsWith('--')) {
    return resolvedDate.endsWith(partialDate.substring(1));
  }
  return resolvedDate.endsWith(partialDate);
}

export function repairResolvedDateWording(
  value: string,
  travelTime: string,
  resolvedDate: string,
  languageMode: string = 'zh-CN'
): DateRepairResult {
  if (value.length === 0 || travelTime.length === 0 || resolvedDate.length === 0 ||
    travelTime === '明天') {
    return { text: value, changed: false };
  }
  let changed = false;
  let repaired = value.replace(
    /[^。！？!?\n]*(?:你要的|你说的|你问的|按你)[^。！？!?\n]*?(?:明天|次日|第二天)[^。！？!?\n]*[。！？!?]?/g,
    (sentence: string): string => {
      if (/还是/.test(sentence)) {
        return sentence;
      }
      const foundDate = dateInText(sentence);
      if (sameDate(foundDate, resolvedDate)) {
        return sentence;
      }
      changed = true;
      return `你说的是“${travelTime}”，我按 ${resolvedDate} 查。`;
    }
  );
  repaired = repaired.replace(
    /(?:本次)?按\s*(?:20\d{2}[-/]\d{1,2}[-/]\d{1,2}|\d{1,2}月\d{1,2}[日号])\s*查询/g,
    (sentence: string): string => {
      const foundDate = dateInText(sentence);
      if (sameDate(foundDate, resolvedDate)) {
        return sentence;
      }
      changed = true;
      return `本次按 ${resolvedDate} 查询`;
    }
  );
  if (languageMode === 'en') {
    return { text: repaired, changed: changed };
  }
  return { text: repaired, changed: changed };
}
