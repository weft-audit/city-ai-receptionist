import { AffectSignal, TaskState } from '../services/SaigClient';
import { LocalConstraints } from './LocalCoreTypes';

export const REDACTED_TASK_GOAL = '已恢复任务';

const TRAVEL_CITY_PATTERN =
  /武汉|北京|上海|天津|重庆|广州|深圳|杭州|南京|苏州|成都|西安|郑州|长沙|合肥|济南|青岛|大连|沈阳|长春|哈尔滨|石家庄|廊坊|太原|呼和浩特|南昌|福州|厦门|南宁|海口|贵阳|昆明|拉萨|兰州|西宁|银川|乌鲁木齐|香港|澳门|台北/g;

interface TravelHub {
  pattern: RegExp;
  city: string;
}

const TRAVEL_HUB_PATTERN: TravelHub[] = [
  { pattern: /大兴机场|北京大兴|大兴|PKX/i, city: '北京' },
  { pattern: /首都机场|北京首都|PEK/i, city: '北京' },
  { pattern: /虹桥机场|上海虹桥|SHA/i, city: '上海' },
  { pattern: /浦东机场|上海浦东|PVG/i, city: '上海' },
  { pattern: /天河机场|武汉天河|WUH/i, city: '武汉' }
];

export interface TravelRoute {
  origin: string;
  destination: string;
}

function extractTravelCities(text: string): string[] {
  const matches = text.match(TRAVEL_CITY_PATTERN);
  if (matches === null) {
    return [];
  }
  const cities: string[] = [];
  for (const city of matches) {
    if (!cities.includes(city)) {
      cities.push(city);
    }
  }
  return cities;
}

export function extractTravelRoute(text: string): TravelRoute | null {
  const cities = extractTravelCities(text);
  if (cities.length >= 2) {
    return {
      origin: cities[0],
      destination: cities[cities.length - 1]
    };
  }
  for (const hub of TRAVEL_HUB_PATTERN) {
    const match = hub.pattern.exec(text);
    if (match === null) {
      continue;
    }
    const tail = text.substring((match.index ?? 0) + match[0].length);
    const destination = tail.match(TRAVEL_CITY_PATTERN);
    if (destination !== null && /(?:到|去|飞往|前往)/.test(tail)) {
      return {
        origin: hub.city,
        destination: destination[destination.length - 1]
      };
    }
  }
  return null;
}

export function isIncompleteUtterance(text: string): boolean {
  const normalized = text.replace(/[\s，。！？!?、]/g, '');
  if (normalized.length === 0 || normalized.length > 12) {
    return false;
  }
  return /(?:在|要|想|去|到|买|订|然后|假设|如果|帮|给我)$/.test(
    normalized
  );
}

export function isActionRequest(text: string): boolean {
  return /叫车|打车|网约车|导航到|带我去|送我去|打开地图|下单|支付|付款|预订|订票|订房|买票|订酒店/.test(
    text
  );
}

export function isLowInformationKnowledgeQuery(text: string): boolean {
  const normalized = text.replace(
    /[\s，。！？!?、,.：:；;"'“”‘’]/g,
    ''
  ).toLowerCase();
  const directValues = [
    '武汉',
    '江城',
    'spu',
    'saig',
    '数命',
    '数命spu',
    '社区'
  ];
  if (directValues.includes(normalized)) {
    return true;
  }
  return /^(?:武汉|江城|spu|saig|数命|数命spu|社区)(?:那个|这个)?呢?$/.test(
    normalized
  );
}

export function isGenericProductSpuQuery(text: string): boolean {
  return /(?:商品|产品|物料|SKU|库存|参数|属性).{0,12}SPU|SPU.{0,12}(?:商品|产品|物料|SKU|库存|参数|属性|设置)/i.test(
    text
  );
}

export function isReferenceOnlyLowInformationQuery(text: string): boolean {
  const normalized = text.replace(
    /[\s，。！？!?、,.：:；;"'“”‘’]/g,
    ''
  ).toLowerCase();
  return /^(?:这个|那个|这|那|它|这个东西|那个东西|这个商品|那个商品|这个产品|那个产品|这款|那款|这件事|这事|这个问题|那个问题)(?:到底)?(?:是|怎么|如何|为什么|能不能|可以)?(?:设置|弄|处理|办|做|写|用|搞|解决|操作|填|选)?$/.test(
    normalized
  );
}

export function hasExplicitKnowledgeRequest(text: string): boolean {
  return /为什么|是什么|什么是|怎么理解|什么意思|指什么|具体指|区别|关系|历史|由来|背景|文化|意义|故事|看点|介绍|讲讲|说说|解释|怎么讲|如何理解/i.test(
    text
  );
}

export function isLiveInformationRequest(text: string): boolean {
  return /天气|气温|下雨|降雨|路况|堵车|拥堵|客流|限行|余票|还有票|票价|门票|多少钱|价格|费用|开放时间|营业时间|开门|关门|开馆|闭馆|(?:今天|明天|后天|现在|当前|今晚|明早).{0,12}(?:开吗|开放|营业|关门|开门|预约|还有|能进)|(?:几点|什么时候).{0,8}(?:开|关|结束|开始)|预约|停车|车位|班次|时刻表|截止|公告|实时|最新/i.test(
    text
  );
}

export function shouldRetrieveKnowledge(intent: string): boolean {
  return intent === 'wuhan' ||
    intent === 'community' ||
    intent === 'spu_saig';
}

function isContextualFollowUp(text: string): boolean {
  return /^(?:还有呢|还有吗|还有别的吗|还有没有|然后呢|接着呢|继续说|接着说|接着讲|再讲讲|多讲讲|展开说说|那呢|那它呢|这个呢|为什么呢?|怎么呢?|what else|go on|continue|tell me more)[。！？!?，,\s]*$/i.test(
    text.trim()
  );
}

function continuationIntent(previousOrderType: string): string {
  if (previousOrderType === 'WUHAN_GUIDE') {
    return 'wuhan';
  }
  if (previousOrderType === 'COMMUNITY') {
    return 'community';
  }
  if (previousOrderType === 'SPU_SAIG') {
    return 'spu_saig';
  }
  if (previousOrderType === 'HOTEL_RECOMMENDATION') {
    return 'hotel';
  }
  if (previousOrderType === 'TICKET_RECOMMENDATION') {
    return 'ticket_followup';
  }
  if (previousOrderType === 'FOOD_LEISURE') {
    return 'local_places';
  }
  if (previousOrderType === 'CITY_SERVICE') {
    return 'weather';
  }
  if (previousOrderType === 'SHORT_ROUTE') {
    return 'route';
  }
  return '';
}

function hasGenericTicketIntent(text: string): boolean {
  if (/门票|景区票|演出票|电影票/.test(text)) {
    return false;
  }
  const route = extractTravelRoute(text);
  const ticketShopping =
    /买票|订票|票价|票呢|车票|机票|最便宜|比价|便宜点/.test(text);
  const comparisonRequest =
    /(?:买|订|查|看|比较|挑|选).{0,10}票|票.{0,10}(?:价|便宜|合适|推荐)|票价|最便宜/.test(
      text
    );
  const compareWithTime =
    route !== null &&
      /今天|明天|后天|今晚|明早|上午|下午|晚上|早上|最晚|到达|\d{1,2}\s*(?:点|时)/.test(
        text
      ) &&
      /便宜|划算|最快|最早|最晚|少换乘|直达|几小时|多久|价格|票价/.test(
        text
      );
  const hasTravelMode = /高铁|动车|火车|飞机|航班|机票/.test(text);
  const cities = extractTravelCities(text);
  return (
    route !== null &&
    ((ticketShopping && comparisonRequest) || compareWithTime)
  ) || (
    hasTravelMode &&
    (cities.length > 0 || ticketShopping || comparisonRequest)
  );
}

function isExplicitHotelIntent(text: string): boolean {
  return (
    /(?:找|挑|选|订|看|住|推荐|安排).{0,20}(?:酒店|宾馆|民宿|旅馆|住宿)/i.test(
      text
    ) ||
    /(?:酒店|宾馆|民宿|旅馆|住宿).{0,20}(?:入住|房间|住|安静|方便|附近|爸妈|老人)/i.test(
      text
    )
  );
}

function isCityHistoryIntent(text: string): boolean {
  const hasHistorySubject =
    /三镇|城市格局|两江|汉口开埠|汉水|长江.*汉江|武汉.*(?:形成|发展|历史|城市)/i.test(
      text
    );
  const asksForExplanation =
    /为什么|怎么形成|形成|由来|历史|格局|介绍|讲讲|说说|解释|理解/i.test(text);
  const isPlanningImperative =
    /\d+\s*(?:分钟|小时)|帮我安排|规划一版|排一版|路线怎么走|怎么安排路线/i.test(
      text
    );
  return hasHistorySubject && asksForExplanation && !isPlanningImperative;
}

function extractTravelTime(text: string): string {
  const relativeDay = text.match(/第三天|第二天|次日|隔天/);
  if (relativeDay !== null) {
    return relativeDay[0];
  }
  const match = text.match(
    /今天|明天|后天|今晚|明早|\d{1,2}月\d{1,2}[日号]|20\d{2}[-/]\d{1,2}[-/]\d{1,2}/
  );
  return match === null ? '' : match[0];
}

function extractTravelModes(text: string): string[] {
  const modes: string[] = [];
  if (/高铁|动车|火车|铁路|12306/.test(text)) {
    modes.push('rail');
  }
  if (/飞机|航班|机票/.test(text)) {
    modes.push('flight');
  }
  return modes;
}

function isTicketContinuationCue(text: string): boolean {
  const normalized = text.replace(/[\s，。！？!?、]/g, '');
  return /^(?:那|就|改|换|再看看|看看|查查)?(?:高铁|动车|火车|飞机|航班|机票)(?:呢|吧|怎么走|怎么样|看看|查查)?$/.test(
    normalized
  ) ||
    /^(?:那|就)?(?:便宜点|便宜些|最低价|最低价呢|最便宜|再便宜点|快一点|别太早|别太晚)$/.test(
      normalized
    ) ||
    /^(?:那|就)?(?:今天|明天|后天|今晚|明早|上午|下午|晚上)(?:呢|吧|走|出发|走吧)?$/.test(
      normalized
    ) ||
    /^(?:那|就)?(?:上午|下午|晚上|早上|最晚)?(?:[一二三四五六七八九十\d]{1,2}(?:点|时)(?:\d{1,2}分?)?(?:以后|之后|前|左右)?|上午|下午|晚上|早上|最晚)(?:出发|走)?$/.test(
      normalized
    ) ||
    /^(?:那|就)?从?.{1,12}(?:机场|航站楼|站)(?:到|去|飞往|前往).{1,20}$/.test(
      normalized
    );
}

export function shouldClearPendingActionOnError(code: string): boolean {
  return code === 'NO_PENDING_ACTION' ||
    code === 'ACTION_MISMATCH' ||
    code === 'TASK_MISSING';
}

export const ORDER_LABELS = new Map<string, string>();
ORDER_LABELS.set('WUHAN_GUIDE', '武汉讲解');
ORDER_LABELS.set('SHORT_ROUTE', '短时路线');
ORDER_LABELS.set('FOOD_LEISURE', '餐饮休闲');
ORDER_LABELS.set('HOTEL_RECOMMENDATION', '住宿推荐');
ORDER_LABELS.set('TICKET_RECOMMENDATION', '票务推荐');
ORDER_LABELS.set('COMMUNITY', '数命社区介绍');
ORDER_LABELS.set('SPU_SAIG', 'SPU 与 SAIG');
ORDER_LABELS.set('CITY_SERVICE', '城市服务');
ORDER_LABELS.set('LOCAL_TIME', '实时时间');
ORDER_LABELS.set('GENERAL', '城市接待');

function orderForIntent(intent: string): string {
  if (intent === 'time') {
    return 'LOCAL_TIME';
  }
  if (intent === 'wuhan') {
    return 'WUHAN_GUIDE';
  }
  if (intent === 'route' || intent === 'plan_followup') {
    return 'SHORT_ROUTE';
  }
  if (intent === 'local_places' || intent === 'place_followup') {
    return 'FOOD_LEISURE';
  }
  if (intent === 'hotel') {
    return 'HOTEL_RECOMMENDATION';
  }
  if (intent === 'tickets' || intent === 'ticket_followup') {
    return 'TICKET_RECOMMENDATION';
  }
  if (intent === 'community') {
    return 'COMMUNITY';
  }
  if (intent === 'spu_saig') {
    return 'SPU_SAIG';
  }
  if (intent === 'weather') {
    return 'CITY_SERVICE';
  }
  if (intent === 'clarify') {
    return 'GENERAL';
  }
  return 'GENERAL';
}

function numberOf(value: Object | undefined): number | undefined {
  return typeof value === 'number' ? value as number : undefined;
}

function stringOf(value: Object | undefined): string | undefined {
  return typeof value === 'string' ? value as string : undefined;
}

function booleanOf(value: Object | undefined): boolean {
  return typeof value === 'boolean' ? value as boolean : false;
}

function preferencesOf(value: Object | undefined): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return (value as Object[]).filter((item: Object) => typeof item === 'string')
    .map((item: Object) => item as string);
}

function canonicalArea(value: string): string {
  const lower = value.toLowerCase();
  if (
    lower.includes('数命社区') ||
    lower.includes('数命 spu 社区') ||
    lower.includes('spu社区') ||
    lower.includes('zhiminli') ||
    lower.includes('智民里')
  ) {
    return '智民里';
  }
  if (lower.includes('jiang an') || lower.includes("jiang'an")) {
    return '江岸';
  }
  if (lower.includes('jianghan')) {
    return '江汉';
  }
  if (lower.includes('hankou')) {
    return '汉口';
  }
  if (lower.includes('hanyang')) {
    return '汉阳';
  }
  if (lower.includes('wuchang')) {
    return '武昌';
  }
  if (lower.includes('east lake')) {
    return '东湖';
  }
  if (lower.includes('optics valley')) {
    return '光谷';
  }
  if (lower.includes('yellow crane tower')) {
    return '黄鹤楼';
  }
  if (lower.includes('jianghan road')) {
    return '江汉路';
  }
  if (lower.includes('lihuangpi')) {
    return '黎黄陂路';
  }
  if (lower.includes('zhiminli')) {
    return '智民里';
  }
  return value;
}

export function asksForKnowledgeContext(text: string): boolean {
  return /是什么|为什么|怎么|如何|哪|哪些|多少|多久|介绍|讲讲|说说|聊聊|解释|了解|推荐|看看|告诉我|带我|值得|好玩|好吃|景点|旅游|攻略|怎么样|有什么|有啥|\b(?:what|why|how|which|where|when|who|introduce|tell me|explain|recommend|guide|highlights|worth|things to do|attractions?)\b/i.test(
    text
  );
}

export function redactTaskForCheckpoint(
  task: TaskState | null
): TaskState | null {
  if (task === null) {
    return null;
  }
  return {
    task_id: task.task_id,
    revision: task.revision,
    order_type: task.order_type,
    goal: REDACTED_TASK_GOAL,
    status: task.status,
    constraints: task.constraints,
    missing_info: task.missing_info,
    allowed_actions: task.allowed_actions,
    forbidden_actions: task.forbidden_actions,
    change_summary: task.change_summary,
    delivery: task.delivery?.action !== undefined ?
      task.delivery : undefined
  };
}

export class LocalTaskRuntime {
  static classifyIntent(
    text: string,
    hasPlan: boolean,
    hasPlaces: boolean,
    hasTicketTask: boolean = false,
    previousOrderType: string = ''
  ): string {
    if (
      /现在(?:是)?(?:几点|什么时间|什么时候)|当前(?:时间|时刻|日期)|现在时间|今天(?:是)?(?:几号|什么日期|几月几号|星期几|周几)|(?:今天|现在)是星期几|当地(?:时间|日期)|系统时间|中央标准时间|\b(?:what time is it|what's the time|current time|today's date|what day is it|date today|local time)\b/i.test(text)
    ) {
      return 'time';
    }
    if (isContextualFollowUp(text)) {
      const continued = continuationIntent(previousOrderType);
      if (continued.length > 0) {
        return continued;
      }
    }
    if (isLowInformationKnowledgeQuery(text)) {
      return 'clarify';
    }
    if (
      hasTicketTask &&
      /^(?:是|对|是的|确认|可以|继续)[。！!]?$|(?:这是|按).{0,8}(?:测试|情景|演练|假设)/.test(
        text
      )
    ) {
      return 'ticket_followup';
    }
    if (hasTicketTask && isTicketContinuationCue(text)) {
      return 'ticket_followup';
    }
    if (
      hasTicketTask &&
      extractTravelTime(text).length > 0 &&
      !/天气|气温|下雨|路线|吃饭|社区|酒店|宾馆|先别买|不要买|哪些.*(?:查到|查|估|过期|执行)|查到.*(?:估|过期)|未执行|会过期|失效/.test(
        text
      )
    ) {
      return 'tickets';
    }
    if (
      hasTicketTask &&
      /先别买|不要买|别买|别下单|别付款|哪些.*(?:查到|查|估|过期|执行)|查到.*(?:估|过期)|未执行|会过期|失效/.test(
        text
      )
    ) {
      return 'ticket_followup';
    }
    if (isIncompleteUtterance(text)) {
      return 'clarify';
    }
    if (isExplicitHotelIntent(text)) {
      return 'hotel';
    }
    if (isCityHistoryIntent(text)) {
      return 'wuhan';
    }
    if (
      hasPlan &&
      !/\d+\s*(?:分钟|小时)/.test(text) &&
      /带.{0,4}(?:老人|孩子|小孩)|少走|不.*折返|避免.*折返|雨大|下雨|雨天|室内|给我一版|换一版|调整|缩短|延长/i.test(
        text
      )
    ) {
      return 'route';
    }
    if (
      hasPlan &&
      !/分钟|小时|改成|调整为|重新规划|\b(?:minutes?|hours?|change|replan|adjust)\b/i.test(text) &&
      /第[一二三四五六七八九十0-9]+个|第[一二三四五六七八九十0-9]+站|下一站|上一站|这条路线|刚才.*路线|\b(?:next stop|previous stop|stop \d+|this route|the route|first stop|second stop)\b/i.test(text)
    ) {
      return 'plan_followup';
    }
    if (
      hasPlaces &&
      /刚才.*(地方|哪里|推荐|地点)|第[一二三四五]个|第一个|第二个|\b(?:the first|the second|that place|which one|nearby recommendation)\b/i.test(text)
    ) {
      return 'place_followup';
    }
    if (/你是谁|你叫什么|你是什么|介绍.*你自己|你能做什么|你是干嘛|\b(?:who are you|what can you do|what are you|introduce yourself)\b/i.test(text)) {
      return 'identity';
    }
    if (isGenericProductSpuQuery(text)) {
      return 'general';
    }
    if (hasGenericTicketIntent(text)) {
      return 'tickets';
    }
    if (/火车票|高铁票|动车票|飞机票|机票|航班|车次|班次|12306|余票|时刻表|铁路|高铁和飞机|飞机和|高铁还是|(?:查|看|订|买|坐|乘).{0,10}(?:高铁|动车|火车|飞机)|(?:高铁|动车|火车|飞机|航班).{0,12}(?:票|时刻|班次|怎么去|去|到|走|查|看|订|买)|\b(?:train|rail|flight|airfare|plane).{0,16}(?:ticket|timetable|schedule|booking|look|check)|\b(?:train ticket|rail ticket|flight|airfare|timetable|seat availability|12306)\b/i.test(text)) {
      return 'tickets';
    }
    if (/酒店|宾馆|住宿|住哪|民宿|旅馆|客房|房间|落脚|\b(?:hotel|accommodation|guesthouse|lodging|where.*stay)\b/i.test(text)) {
      return 'hotel';
    }
      if (LocalTaskRuntime.looksLikeCompositeCityTrip(text)) {
        return 'route';
      }
    if (
      (/分钟|小时|\b(?:minutes?|hours?)\b/i.test(text) &&
        /路线|行程|规划|安排|怎么走|停留|散步|逛|\b(?:route|itinerary|plan|walk|stroll|visit|schedule)\b/i.test(text)) ||
      /\b(?:plan|make|suggest|create|build)\b.{0,40}\b(?:route|itinerary|walk|trip|day)\b/i.test(text)
    ) {
      return 'route';
    }
    if (/分钟|小时|路线|规划|怎么走|安排.*行程|行程.*安排|\b(?:route|itinerary|minutes?|hours?|where should i go|what should i do)\b/i.test(text)) {
      return 'route';
    }
    if (/天气|气温|下雨|带伞|冷不冷|热不热|\b(?:weather|forecast|rain|umbrella|temperature|hot|cold)\b/i.test(text)) {
      return 'weather';
    }
    if (/过早.*(?:是什么|为什么|怎么体验|第一次)|(?:是什么|为什么|怎么体验).*过早|\b(?:breakfast culture|wuhan breakfast)\b/i.test(text)) {
      return 'wuhan';
    }
    if (
      /智民里|光谷创新天地|AI\s*工坊|FDE|OPC|BIWEN|AI\s*智能体体验区|智能体体验区|数命\s*SPU\s*社区|数命社区|社区.*(?:参与|入驻|订单|工坊|关系)|(?:参与|入驻).*社区|Zhiminli|Optics Valley Innovation|AI workshop|SPU community|Shuming community/i.test(text)
    ) {
      return 'community';
    }
    if (
      /武汉|江城|汉口|汉阳|武昌|黄鹤楼|东湖|长江|汉水|两江|长江大桥|湖北省博物馆|江汉关|黎黄陂路|巴公房子|老汉口|Wuhan|Hankou|Hanyang|Wuchang|Yellow Crane Tower|East Lake|Yangtze|Han River|Hubei Provincial Museum|Jianghan|Lihuangpi|Bagong House/i.test(text) &&
      /为什么|是什么|怎么理解|介绍|讲讲|说说|聊聊|了解|看点|半日线|串成|带.{0,6}(?:老人|孩子|小孩|亲子)|(?:老人|孩子|小孩).{0,8}(?:逛|游|参观|骑行)|适合.*(?:游|逛|慢游|骑行|亲子|孩子|老人|参观|玩)|怎么体验|怎么组成|文脉线|在哪里|形成什么|城市格局|怎么讲|怎么样|有什么|有啥|怎么玩|玩法|景点|旅游|值得去|推荐|introduce|tell me|explain|history|highlights|what to see|worth visiting|guide|about/i.test(text)
    ) {
      return 'wuhan';
    }
    if (
      /SPU|SAIG|U\s*=\s*P\s*\^?\s*S|超级个体单元|(?:一个|个体|单人).{0,4}(?:人)?\s*[\+加和]\s*AI.{0,12}(?:生产单元|生产力)|(?:比赛|赛事).{0,16}(?:比.*模型|模型多|城市接待员|接待员)|(?:比.*模型|模型多).{0,16}(?:比赛|赛事)|知识产权|参赛作品|比赛期间|比赛成果|108\s*(?:个)?席位|四项比赛能力|线下入围|(?:判断|决策|责任).{0,20}(?:错|失误|不可靠).{0,30}(?:AI|人工智能).{0,20}(?:放大|扩大)|(?:AI|人工智能).{0,20}(?:放大|扩大).{0,20}(?:判断|错误|偏差)|intellectual property|competition submission|offline finalist|judgment error|AI amplif/i.test(text)
    ) {
      return 'spu_saig';
    }
    if (
      /饿|馋|想吃|吃点|好吃|吃饭|吃什么|餐厅|饭店|馆子|小吃|美食|过早|宵夜|烧烤|火锅|咖啡|奶茶|甜品|热乎|汤|面|附近.*店|找个.*店|早饭|午饭|晚饭|夜宵|烟火气|坐坐|聚一聚|聚餐|饭局|坐得舒服|\b(?:hungry|food|eat|restaurant|breakfast|lunch|dinner|barbecue|bbq|hotpot|coffee|tea|dessert|cafe|meal|local cuisine)\b/i.test(text)
    ) {
      return 'local_places';
    }
    if (text.includes('去哪') || /\bwhere (?:should|can|do) i go\b/i.test(text)) {
      return 'route';
    }
    if (/江边|江滩|东湖|绿道|昙华林|黎黄陂路|汉口老街|散步|走走|逛逛|遛弯|看夜景|逛街|商场|购物|riverside|riverfront|East Lake|greenway|Tanhualin|Lihuangpi|Hankou old street|city walk|night view|shopping|mall/i.test(text)) {
      return 'local_places';
    }
    if (text.includes('社区') || /\bcommunity\b/i.test(text)) {
      return 'community';
    }
    if (/数命|Shuming/i.test(text)) {
      return 'spu_saig';
    }
    if (
      /武汉|江城|汉口|黄鹤楼|东湖|Wuhan|Hankou|Yellow Crane Tower|East Lake/i.test(text) &&
      asksForKnowledgeContext(text)
    ) {
      return 'wuhan';
    }
    return 'general';
  }

    private static looksLikeCompositeCityTrip(text: string): boolean {
      const hasTimeWindow =
        /半天|半日|上午|下午|明早|早上|中午|晚上|第一小时|两三个小时|两三个钟头|\d+\s*(?:分钟|小时)/i.test(
          text
        );
      const hasPlace =
        /武汉|汉口|武昌|汉阳|东湖|江滩|老街|里份|智民里|光谷|数命社区|SPU社区|社区空间|武汉站|汉口站|武昌站/i.test(
          text
        );
      const hasMovement =
        /到|去|回|逛|走|顺路|看点|安排|排一版|从哪儿|切进|落脚/i.test(
          text
        );
      const hasTripConstraint =
        /带.{0,6}(?:爸妈|父母|老人|孩子|小孩)|别太|别让|少走|不.*累|别.*满|顺路|只有|必须|再排|先看/i.test(
          text
        );
      return hasTimeWindow && hasPlace && hasMovement && hasTripConstraint;
    }

  private static extractMinutes(text: string): number | undefined {
    if (/半天|半日|一下午|\bhalf[- ]day\b/i.test(text)) {
      return 180;
    }
    if (/一天|一日|全天|\b(?:full[- ]day|whole day)\b/i.test(text)) {
      return 480;
    }
    const numericHours = text.match(/(\d+)\s*(?:小时|hours?|hrs?)/i);
    if (numericHours !== null) {
      return Math.max(30, parseInt(numericHours[1]) * 60);
    }
    const chineseHours: Record<string, number> = {
      '一': 1, '两': 2, '二': 2, '三': 3, '四': 4, '五': 5,
      '六': 6, '七': 7, '八': 8, '九': 9, '十': 10
    };
    const chineseHourMatch = text.match(/([一二两三四五六七八九十]+)\s*小时/);
    if (chineseHourMatch !== null) {
      const value = chineseHours[chineseHourMatch[1]];
      if (value !== undefined) {
        return value * 60;
      }
    }
    const numericMinutes = text.match(/(\d+)\s*(?:分钟|minutes?|mins?)/i);
    if (numericMinutes !== null) {
      return Math.max(30, parseInt(numericMinutes[1]));
    }
    const chineseMinutes: Record<string, number> = {
      '三十': 30, '四十': 40, '五十': 50, '六十': 60,
      '七十': 70, '八十': 80, '九十': 90, '一百': 100, '一百二': 120
    };
    const keys = Object.keys(chineseMinutes)
      .sort((left: string, right: string) => right.length - left.length);
    for (const key of keys) {
      if (text.includes(`${key}分钟`)) {
        return chineseMinutes[key];
      }
    }
    return undefined;
  }

  private static extractBudget(text: string): number | undefined {
    const patterns = [
      /人均\s*(\d{1,5})\s*(?:元|块)?/,
      /预算\s*(\d{1,5})\s*(?:元|块)?/,
      /不超过\s*(\d{1,5})\s*(?:元|块)/,
      /\b(?:under|below|within|budget(?: of)?)\s*[¥￥]?\s*(\d{1,5})\b/i,
      /\b[¥￥]?\s*(\d{1,5})\s*(?:yuan|cny|rmb)\s*(?:per person|pp)?\b/i,
      /\bper person\s*[¥￥]?\s*(\d{1,5})\b/i
    ];
    for (const pattern of patterns) {
      const match = text.match(pattern);
      if (match !== null) {
        return parseInt(match[1]);
      }
    }
    return undefined;
  }

  private static extractPartySize(text: string): number | undefined {
    if (/一个人|自己一个人|独自|\b(?:just me|solo|alone)\b/i.test(text)) {
      return 1;
    }
    if (/两个人|二人|情侣|夫妻|\b(?:couple|two of us|party of two)\b/i.test(text)) {
      return 2;
    }
    if (/一家三口|三口之家|\bfamily of three\b/i.test(text)) {
      return 3;
    }
    const englishParty =
      text.match(/\b(?:party of|group of|for)\s*(\d{1,2})\b/i) ??
        text.match(/\b(\d{1,2})\s*(?:people|persons?|adults?)\b/i);
    if (englishParty !== null) {
      return Math.max(1, Math.min(parseInt(englishParty[1]), 30));
    }
    const family = text.match(/一家([一二三四五六七八九十两\d]+)口/);
    if (family !== null) {
      const table: Record<string, number> = {
        '两': 2, '二': 2, '三': 3, '四': 4, '五': 5,
        '六': 6, '七': 7, '八': 8, '九': 9, '十': 10
      };
      const parsed = /^\d+$/.test(family[1]) ?
        parseInt(family[1]) : table[family[1]];
      if (parsed !== undefined) {
        return parsed;
      }
    }
    const match = text.match(/(\d{1,2})\s*(?:个人|人|位)/);
    return match === null ? undefined :
      Math.max(1, Math.min(parseInt(match[1]), 30));
  }

  private static extractPreferences(text: string): string[] {
    const values: string[] = [];
    const rules: Array<Array<string>> = [
      ['history', '历史|老街|建筑|近代|人文|history|historic|architecture|heritage|old street'],
      ['food', '吃|美食|小吃|餐厅|过早|宵夜|咖啡|food|eat|restaurant|breakfast|coffee'],
      ['scenery', '江边|江滩|东湖|湖|夜景|看景|riverside|riverfront|lake|night view|scenery'],
      ['photo', '拍照|出片|打卡|photo|photography|instagram'],
      ['family', '亲子|孩子|儿童|家庭|children|kids|family'],
      ['culture', '博物馆|文化|展览|文脉|museum|culture|exhibition']
    ];
    for (const rule of rules) {
      if (new RegExp(rule[1]).test(text) && !values.includes(rule[0])) {
        values.push(rule[0]);
      }
    }
    return values;
  }

  private static areaFromText(text: string): string | undefined {
    const match = text.match(
      /数命\s*SPU\s*社区|数命社区|SPU社区|江岸|江汉|硚口|汉阳|武昌|洪山|青山|东西湖|蔡甸|江夏|黄陂|新洲|汉口|汉街|东湖|光谷|黄鹤楼|江汉路|吉庆街|万松园|智民里|Jiang an|Jiang'an|Jianghan|Hanyang|Wuchang|Hankou|East Lake|Optics Valley|Yellow Crane Tower|Jianghan Road|Lihuangpi|Zhiminli/i
    );
    return match === null ? undefined : canonicalArea(match[0]);
  }

  private static startAreaFromText(text: string): string | undefined {
    const arrival = text.match(
      /(?:到|到达|抵达|落地|回)\s*(武汉站|汉口站|武昌站|武汉天河机场|天河机场|智民里|光谷创新天地)/i
    );
    if (arrival !== null) {
      if (arrival[1] === '天河机场') {
        return '武汉天河机场';
      }
      return arrival[1];
    }
    const patterns = [
      /(?:从|由)\s*([^，。,.！？!?]{1,18}?)(?:出发|开始|走)/,
      /(?:我在|我现在在|人在|当前在)\s*([^，。,.！？!?]{1,18})/,
      /\b(?:from|starting (?:at|from)|starting near)\s+([^,.!?]{1,40})/i
    ];
    for (const pattern of patterns) {
      const match = text.match(pattern);
      if (match === null) {
        continue;
      }
      const area = match[1].match(
        /武汉站|汉口站|武昌站|武汉天河机场|天河机场|数命\s*SPU\s*社区|数命社区|SPU社区|江岸|江汉|硚口|汉阳|武昌|洪山|青山|汉口|东湖|光谷|黄鹤楼|江汉路|吉庆街|万松园|智民里|Jiang an|Jiang'an|Jianghan|Hanyang|Wuchang|Hankou|East Lake|Optics Valley|Yellow Crane Tower|Jianghan Road|Lihuangpi|Zhiminli/i
      );
      if (area !== null) {
        return /站$|机场$/.test(area[0]) ?
          area[0] : canonicalArea(area[0]);
      }
    }
    return undefined;
  }

  static constraintsFromTask(task: TaskState | null): LocalConstraints {
    if (task === null) {
      return {
        using_live_location: false,
        preferences: []
      };
    }
    const record = task.constraints;
    return {
      duration_minutes: numberOf(record['duration_minutes']),
      budget_cny_per_person: numberOf(record['budget_cny_per_person']),
      party_size: numberOf(record['party_size']),
      area: stringOf(record['area']),
      start_area: stringOf(record['start_area']),
      travel_origin: stringOf(record['travel_origin']),
      travel_destination: stringOf(record['travel_destination']),
      travel_time: stringOf(record['travel_time']),
      travel_modes: preferencesOf(record['travel_modes']),
      prefer_high_speed: record['prefer_high_speed'] === undefined ?
        undefined : booleanOf(record['prefer_high_speed']),
      travel_origin_source: stringOf(record['travel_origin_source']),
      travel_destination_source:
        stringOf(record['travel_destination_source']),
      travel_time_source: stringOf(record['travel_time_source']),
      using_live_location: booleanOf(record['using_live_location']),
      preferences: preferencesOf(record['preferences']),
      has_elderly: booleanOf(record['has_elderly']) || undefined,
      has_child: booleanOf(record['has_child']) || undefined,
      low_walking: booleanOf(record['low_walking']) || undefined,
      avoid_cross_river:
        booleanOf(record['avoid_cross_river']) || undefined,
      avoid_queue: booleanOf(record['avoid_queue']) || undefined,
      weather_sensitive: booleanOf(record['weather_sensitive']) || undefined
    };
  }

  static derive(
    text: string,
    intent: string,
    previous: TaskState | null,
    locationFresh: boolean,
    locationCity: string = ''
  ): TaskState {
    const order = orderForIntent(intent);
    const sameTask = previous !== null && previous.order_type === order;
    let previousConstraints: LocalConstraints;
    if (sameTask && previous !== null) {
      previousConstraints = LocalTaskRuntime.constraintsFromTask(previous);
    } else {
      previousConstraints = {
        using_live_location: false,
        preferences: []
      };
    }
    const constraints: LocalConstraints = {
      duration_minutes: previousConstraints.duration_minutes,
      budget_cny_per_person: previousConstraints.budget_cny_per_person,
      party_size: previousConstraints.party_size,
      area: previousConstraints.area,
      start_area: previousConstraints.start_area,
      travel_origin: previousConstraints.travel_origin,
      travel_destination: previousConstraints.travel_destination,
      travel_time: previousConstraints.travel_time,
      travel_modes: previousConstraints.travel_modes?.slice(),
      prefer_high_speed: previousConstraints.prefer_high_speed,
      travel_origin_source: previousConstraints.travel_origin_source,
      travel_destination_source:
        previousConstraints.travel_destination_source,
      travel_time_source: previousConstraints.travel_time_source,
      using_live_location: locationFresh,
      preferences: previousConstraints.preferences.slice(),
      has_elderly: previousConstraints.has_elderly,
      has_child: previousConstraints.has_child,
      low_walking: previousConstraints.low_walking,
      avoid_cross_river: previousConstraints.avoid_cross_river,
      avoid_queue: previousConstraints.avoid_queue,
      weather_sensitive: previousConstraints.weather_sensitive
    };
    const before = LocalTaskRuntime.constraintsToRecord(constraints);
    const minutes = LocalTaskRuntime.extractMinutes(text);
    if (minutes !== undefined) {
      constraints.duration_minutes = minutes;
    }
    const budget = LocalTaskRuntime.extractBudget(text);
    if (budget !== undefined) {
      constraints.budget_cny_per_person = budget;
    }
    const partySize = LocalTaskRuntime.extractPartySize(text);
    if (partySize !== undefined) {
      constraints.party_size = partySize;
    }
    const area = LocalTaskRuntime.areaFromText(text);
    if (area !== undefined) {
      constraints.area = area;
    }
    const startArea = LocalTaskRuntime.startAreaFromText(text);
    if (startArea !== undefined) {
      constraints.start_area = startArea;
    }
    const travelRoute = extractTravelRoute(text);
    if (travelRoute !== null) {
      constraints.travel_origin = travelRoute.origin;
      constraints.travel_destination = travelRoute.destination;
      constraints.travel_origin_source = 'message';
      constraints.travel_destination_source = 'message';
    } else {
      const travelCities = extractTravelCities(text);
      if (locationFresh && locationCity.length > 0 &&
        constraints.travel_origin === undefined) {
        constraints.travel_origin = locationCity;
        constraints.travel_origin_source = 'live_location';
      }
      if (travelCities.length === 1 &&
        constraints.travel_origin !== travelCities[0] &&
        constraints.travel_destination === undefined) {
        constraints.travel_destination = travelCities[0];
        constraints.travel_destination_source = 'message';
      }
    }
    const travelTime = extractTravelTime(text);
    if (travelTime.length > 0) {
      constraints.travel_time = travelTime;
      constraints.travel_time_source = 'message';
    }
    const travelModes = extractTravelModes(text);
    if (travelModes.length > 0) {
      constraints.travel_modes = travelModes;
    }
    if (
      /高铁|动车|\b[GDC]\d+/i.test(text) &&
      !/普速|普通列车|绿皮|慢车|不要高铁|不坐高铁/i.test(text)
    ) {
      constraints.prefer_high_speed = true;
    } else if (
      /普速|普通列车|绿皮|慢车|不要高铁|不坐高铁/i.test(text)
    ) {
      constraints.prefer_high_speed = false;
    }
    if (
      order === 'TICKET_RECOMMENDATION' &&
      constraints.travel_time === undefined
    ) {
      constraints.travel_time = '明天';
      constraints.travel_time_source = 'soft_default';
    }
    const preferences = LocalTaskRuntime.extractPreferences(text);
    if (preferences.length > 0) {
      constraints.preferences = Array.from(new Set(
        constraints.preferences.concat(preferences)
      ));
    }
    if (/老人|父母|爸妈|老爸|老妈|长辈|爷爷|奶奶|外婆|外公|\b(?:elderly|senior|parents?|grandparents?)\b/i.test(text)) {
      constraints.has_elderly = true;
    }
    if (/孩子|小孩|儿童|小朋友|宝宝|亲子|\b(?:child|children|kids?|family with (?:a )?child)\b/i.test(text)) {
      constraints.has_child = true;
    }
    if (/少走|不想走|走不动|轮椅|无障碍|不爬坡|少爬坡|\b(?:less walking|short walk|wheelchair|accessible|avoid slopes?|no stairs?)\b/i.test(text)) {
      constraints.low_walking = true;
    }
    if (/别跨江|不要跨江|不跨江|不过江|别过江|留在汉口|只在汉口|\b(?:no cross-river|avoid crossing the river|stay in Hankou|do not cross the river)\b/i.test(text)) {
      constraints.avoid_cross_river = true;
    }
    if (/不排队|别排队|少排队|避开排队|避开网红|不要网红|\b(?:no queues?|avoid queues?|skip the line|avoid crowds?)\b/i.test(text)) {
      constraints.avoid_queue = true;
    }
    if (/下雨|雨天|带伞|别淋雨|\b(?:rain|rainy|umbrella)\b/i.test(text)) {
      constraints.weather_sensitive = true;
    }
    const missing: string[] = [];
    if (order === 'SHORT_ROUTE') {
      if (constraints.duration_minutes === undefined) {
        missing.push('time_budget');
      }
      if (
        constraints.start_area === undefined &&
        !constraints.using_live_location
      ) {
        missing.push('start_location');
      }
    } else if (order === 'FOOD_LEISURE') {
      if (
        constraints.area === undefined &&
        !constraints.using_live_location
      ) {
        missing.push('area');
      }
    } else if (order === 'TICKET_RECOMMENDATION') {
      if (
        constraints.travel_origin === undefined ||
        constraints.travel_destination === undefined
      ) {
        missing.push('travel_route');
      }
    }
    const after = LocalTaskRuntime.constraintsToRecord(constraints);
    const changeSummary: string[] = [];
    if (sameTask) {
      const labels = new Map<string, string>();
      labels.set('duration_minutes', '可用时间');
      labels.set('budget_cny_per_person', '人均预算');
      labels.set('party_size', '同行人数');
      labels.set('area', '活动区域');
      labels.set('has_elderly', '老人同行');
      labels.set('has_child', '儿童同行');
      labels.set('low_walking', '减少步行');
      labels.set('avoid_cross_river', '不跨江');
      labels.set('avoid_queue', '减少排队');
      labels.set('weather_sensitive', '天气约束');
      labels.set('travel_origin', '出发地');
      labels.set('travel_destination', '目的地');
      labels.set('travel_time', '出发日期');
      labels.set('travel_modes', '交通方式');
      labels.forEach((label: string, key: string) => {
        const oldValue = before[key];
        const newValue = after[key];
        if (oldValue === newValue) {
          return;
        }
        if (oldValue === undefined) {
          changeSummary.push(`新增${label}`);
        } else if (newValue === undefined) {
          changeSummary.push(`移除${label}`);
        } else {
          changeSummary.push(`${label}由 ${oldValue} 调整为 ${newValue}`);
        }
      });
    }
    const now = new Date().toISOString();
    return {
      task_id: sameTask && previous !== null ?
        previous.task_id : `task-${Date.now().toString(16)}`,
      revision: sameTask && previous !== null ? previous.revision + 1 : 1,
      order_type: order,
      goal: sameTask && previous !== null ? previous.goal :
        text.replace(/\s+/g, ' ').substring(0, 240),
      status: 'PLANNING',
      constraints: after,
      missing_info: missing,
      allowed_actions: LocalTaskRuntime.allowedActions(order),
      forbidden_actions: [
        '未经确认执行外部动作',
        '代用户下单或付款',
        '把候选信息冒充实时已核验事实'
      ],
      change_summary: changeSummary
    };
  }

  static constraintsToRecord(constraints: LocalConstraints): Record<string, Object> {
    const record: Record<string, Object> = {};
    if (constraints.duration_minutes !== undefined) {
      record['duration_minutes'] = constraints.duration_minutes;
    }
    if (constraints.budget_cny_per_person !== undefined) {
      record['budget_cny_per_person'] = constraints.budget_cny_per_person;
    }
    if (constraints.party_size !== undefined) {
      record['party_size'] = constraints.party_size;
    }
    if (constraints.area !== undefined) {
      record['area'] = constraints.area;
    }
    if (constraints.start_area !== undefined) {
      record['start_area'] = constraints.start_area;
    }
    if (constraints.travel_origin !== undefined) {
      record['travel_origin'] = constraints.travel_origin;
    }
    if (constraints.travel_destination !== undefined) {
      record['travel_destination'] = constraints.travel_destination;
    }
    if (constraints.travel_time !== undefined) {
      record['travel_time'] = constraints.travel_time;
    }
    if (constraints.travel_modes !== undefined &&
      constraints.travel_modes.length > 0) {
      record['travel_modes'] = constraints.travel_modes;
    }
    if (constraints.prefer_high_speed !== undefined) {
      record['prefer_high_speed'] = constraints.prefer_high_speed;
    }
    if (constraints.travel_origin_source !== undefined) {
      record['travel_origin_source'] = constraints.travel_origin_source;
    }
    if (constraints.travel_destination_source !== undefined) {
      record['travel_destination_source'] =
        constraints.travel_destination_source;
    }
    if (constraints.travel_time_source !== undefined) {
      record['travel_time_source'] = constraints.travel_time_source;
    }
    record['using_live_location'] = constraints.using_live_location;
    record['preferences'] = constraints.preferences;
    if (constraints.has_elderly === true) {
      record['has_elderly'] = true;
    }
    if (constraints.has_child === true) {
      record['has_child'] = true;
    }
    if (constraints.low_walking === true) {
      record['low_walking'] = true;
    }
    if (constraints.avoid_cross_river === true) {
      record['avoid_cross_river'] = true;
    }
    if (constraints.avoid_queue === true) {
      record['avoid_queue'] = true;
    }
    if (constraints.weather_sensitive === true) {
      record['weather_sensitive'] = true;
    }
    return record;
  }

  private static allowedActions(order: string): string[] {
    if (order === 'LOCAL_TIME') {
      return ['读取设备当前时间', '返回日期、星期和时区'];
    }
    if (order === 'SHORT_ROUTE') {
      return ['生成路线候选', '准备地图目的地入口'];
    }
    if (order === 'FOOD_LEISURE') {
      return ['推荐本地商户候选', '准备地图搜索入口'];
    }
    if (order === 'HOTEL_RECOMMENDATION') {
      return ['抓取公开住宿信息', '返回来源和现场核验边界'];
    }
    if (order === 'TICKET_RECOMMENDATION') {
      return ['抓取公开车次或航班信息', '返回官方核验入口'];
    }
    if (order === 'WUHAN_GUIDE' ||
      order === 'COMMUNITY' ||
      order === 'SPU_SAIG') {
      return ['读取本地知识卡', '返回来源和图片'];
    }
    if (order === 'CITY_SERVICE') {
      return ['读取实时天气', '给出场景化建议'];
    }
    return ['回答', '提出一个必要澄清问题'];
  }

  static clarification(
    task: TaskState,
    languageMode: string = 'zh-CN'
  ): string | null {
    if (task.missing_info.includes('start_location')) {
      return languageMode === 'en' ?
        'I cannot confirm your current location yet. Which area are you in, or which landmark should we start near?' :
        '我还不能确认你当前的位置。你现在在哪个片区，或者想从哪个地标附近出发？';
    }
    if (task.missing_info.includes('time_budget')) {
      return languageMode === 'en' ?
        'How much time do you have? Tell me 60, 90, or 120 minutes.' :
        '你大概有多少时间？告诉我60、90或120分钟就可以。';
    }
    if (task.missing_info.includes('area')) {
      return languageMode === 'en' ?
        'Which area would you like to eat or explore in? A district, landmark, or nearby mall is enough.' :
        '你想在哪个片区吃或逛？说一个区、地标或附近商场都可以。';
    }
    const origin = stringOf(task.constraints['travel_origin']) ?? '';
    const destination = stringOf(task.constraints['travel_destination']) ?? '';
    if (task.missing_info.includes('travel_route')) {
      if (destination.length > 0) {
        return languageMode === 'en' ?
          `I can use ${destination} as the destination. Where are you starting from? I will assume tomorrow for now.` :
          `我先按去${destination}、明天走来理解。你现在从哪儿出发？`;
      }
      if (origin.length > 0) {
        return languageMode === 'en' ?
          `I can use ${origin} as the origin. Where do you want to go? I will assume tomorrow for now.` :
          `我先按从${origin}出发、明天走来理解。你想到哪儿？`;
      }
      return languageMode === 'en' ?
        'Tell me roughly where you are going. I will infer the rest from our conversation and assume tomorrow if no date is given.' :
        '你大概想去哪儿？剩下的我接着从对话和当前位置里补，没日期就先按明天看。';
    }
    if (task.missing_info.includes('travel_time')) {
      const route = origin.length > 0 && destination.length > 0 ?
        `${origin}到${destination}` : '这趟行程';
      return languageMode === 'en' ?
        `I understand ${route}. Which date are you travelling, and what is the latest time you need to arrive? I can compare rail and flights after that, but I will not buy a ticket.` :
        `我理解你要比较${route}的票，优先最低票价。还缺一个关键条件：你计划哪天出发、最晚什么时候到？确认后我再比较高铁和飞机，不会购票或付款。`;
    }
    return null;
  }

  static affect(intent: string, degraded: boolean, pending: boolean): AffectSignal {
    if (degraded) {
      return LocalTaskRuntime.makeAffect('🛠️', '需要补充或核验', 'resilient');
    }
    if (intent === 'clarify') {
      return LocalTaskRuntime.makeAffect('❓', '等你补充', 'attentive');
    }
    if (pending) {
      return LocalTaskRuntime.makeAffect('👀', '等你确认', 'attentive');
    }
    if (intent === 'route' || intent === 'plan_followup') {
      return LocalTaskRuntime.makeAffect('🧭', '认真排路线', 'focused');
    }
    if (intent === 'local_places' || intent === 'place_followup') {
      return LocalTaskRuntime.makeAffect('🍜', '找顺路的', 'warm');
    }
    if (intent === 'hotel') {
      return LocalTaskRuntime.makeAffect('🏨', '挑落脚点', 'attentive');
    }
    if (intent === 'tickets') {
      return LocalTaskRuntime.makeAffect('🚄', '核对班次', 'focused');
    }
    if (intent === 'community') {
      return LocalTaskRuntime.makeAffect('🏙️', '梳理社区脉络', 'curious');
    }
    if (intent === 'spu_saig') {
      return LocalTaskRuntime.makeAffect('📚', '核对规则', 'focused');
    }
    if (intent === 'weather') {
      return LocalTaskRuntime.makeAffect('🌦️', '留意天气', 'attentive');
    }
    if (intent === 'identity') {
      return LocalTaskRuntime.makeAffect('👋', '在这儿', 'friendly');
    }
    return LocalTaskRuntime.makeAffect('✨', '整理好的', 'friendly');
  }

  private static makeAffect(emoji: string, label: string, tone: string): AffectSignal {
    return {
      emoji: emoji,
      label: label,
      tone: tone,
      representation: '拟人化界面表达，不代表真实情绪'
    };
  }
}
