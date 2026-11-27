import { common, OpenLinkOptions } from '@kit.AbilityKit';
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  ActionInfo,
  ActionReceipt,
  AffectSignal,
  CityServiceResult,
  ContextLocation,
  ConversationHistoryItem,
  DeliveryInfo,
  DeliverySource,
  ExecutionProcess,
  ExternalLink,
  JourneyInfo,
  JourneyPlaceInfo,
  KnowledgeMedia,
  PlaceInfo,
  ProcessStep,
  RoutePlan,
  SaigClient,
  ServerEvent,
  ServerPayload,
  TaskState,
  WeatherInfo
} from '../services/SaigClient';
import {
  LocalAgentCore,
  normalizeAssistantDisplayText
} from '../core/LocalAgentCore';
import { LocalReceipt, LocalTurnResult } from '../core/LocalCoreTypes';
import { AuditSummary } from '../audit/AuditContracts';
import { LocationService, NativeLocation } from '../services/LocationService';
import { LiveLocationService } from '../services/LiveLocationService';
import { compactSpeechText, SpeechService } from '../services/SpeechService';
import { AmapMapPanel } from '../components/AmapMapPanel';
import { AmapKeyStore } from '../core/AmapKeyStore';
import { shouldClearPendingActionOnError } from '../core/LocalTaskRuntime';
import { isJourneyHotelFoodFollowup } from '../core/LocalJourneyPoiService';
import { privacySafeLocationText } from '../services/LocationPrivacy';
import { formatConversationMessageTime } from '../core/LocalTimeService';

const APP_VERSION = '1.1.91';

const PAGE_EN: Record<string, string> = {
  '90 分钟': '90 minutes',
  '保存 Key': 'Save key',
  '本地在线': 'Online locally',
  '本地核心初始化中': 'On-device core initializing',
  '接待员在线 · 手机本地': 'Receptionist online · On-device',
  '本地核心、定位与运行状态': 'Local core, location and status',
  '关闭': 'Close',
  '开启': 'Turn on',
  '配置': 'Set up',
  '关闭搜索': 'Off',
  '开启搜索': 'On',
  '博查': 'Bocha',
  '城市 AI 接待员': 'City AI Receptionist',
  '城市服务演示': 'City Service Demo',
  '城市接待员': 'City receptionist',
  '城市脉络': 'City overview',
  '打开地图': 'Map',
  '打开原网页并核验来源': 'Open source page',
  '待确认': 'Awaiting confirmation',
  '地图': 'Map',
  '地图查看': 'View map',
  '打开 12306 查询': 'Open 12306',
  '查询页会预填出发站、到达站和日期；余票和购票以 12306 页面为准。': 'Stations and date are prefilled. Availability and purchase are confirmed on 12306.',
  '旅程链：高铁 · 酒店 · 美食': 'Journey: rail · hotel · food',
  '到达站附近酒店': 'Hotels near arrival station',
  '酒店周边特色餐饮': 'Food near the selected hotel',
  '打开高德看酒店': 'Open hotels in Amap',
  '打开高德看餐饮': 'Open food in Amap',
  '当前用于找餐饮': 'Used for food search',
  '这附近吃什么': 'Find food here',
  '点一下即可提问': 'Tap a prompt to begin',
  '定位离页即停止；重新进入应用时默认恢复随行定位。': 'Location stops when you leave. Live location resumes when you return.',
  '发送': 'Send',
  '复制交付卡': 'Copy delivery card',
  '和这座城市，\n好好走一程': 'Take your time\nthrough this city',
  '继续刚才任务': 'Resume task',
  '界面与回复语言': 'Interface and reply language',
  '仅开发联调或公网体验时需要': 'Only needed for development or public demo',
  '新会话': 'New session',
  '会话数据': 'Session data',
  '当前会话数据': 'Current session data',
  '清除当前会话数据': 'Delete current session data',
  '新会话和清除数据是两个独立动作': 'New session and clear data are separate actions',
  '处理中…': 'Working…',
  '确认清除': 'Confirm deletion',
  '本机': 'Local',
  '再次点击“确认清除”': 'Tap "Confirm deletion" again',
  '新会话已开始；设置和模型 Key 保留。': 'A new session started. Settings and the model key were kept.',
  '当前会话数据已清除；已进入空白会话。': 'Current session data was deleted. A blank session is ready.',
  '新会话只清空当前上下文，不删除模型 Key 或语言设置。清除当前会话会删除本机会话检查点；若连接 Host，还会删除 Host 上的当前会话快照和事件账本。': 'New session clears only the current context while keeping the model key and language. Delete current session also removes the on-device checkpoint and, when connected, the Host snapshot and event ledger.',
  '不会删除模型 Key、语言设置或其他会话。': 'Model keys, language settings and other sessions are not deleted.',
  '看天气': 'Weather',
  '可选 Host 适配器': 'Optional Host adapters',
  '来源': 'Sources',
  '联网搜索': 'Web search',
  '联网搜索 · 未配置': 'Web search · Not configured',
  '联网搜索 · 已开启': 'Web search · On',
  '联网搜索 · 已关闭': 'Web search · Off',
  '路线': 'Route',
  '路线建议': 'Route suggestions',
  '免 Key': 'Keyless',
  '目录候选': 'Local candidates',
  '你可以这样开始': 'You can start here',
  '拟人化表达': 'Friendly expression',
  '消息发送时间': 'Message timestamp',
  '陪你看城，也陪你过日子': 'Explore the city with you every day',
  '陪你看城、找路': 'Explore and navigate together',
  '陪你看城、找路、过日子': 'Explore, navigate and live well',
  '轻点放大': 'Tap to enlarge',
  '清除': 'Clear',
  '去逛街': 'Shopping',
  '确认': 'Confirm',
  '赛题说明': 'Challenge guide',
  '设置': 'Settings',
  '社区协作': 'Community collaboration',
  '审计摘要': 'Audit summary',
  '手机本地核心': 'On-device core',
  '搜索候选 + 最多读取 2 个公开网页': 'Search candidates and read up to 2 public pages',
  '随行定位': 'Live location',
  '停止播报': 'Stop speaking',
  '停止生成': 'Stop generating',
  '松开': 'Release',
  '打断': 'Interrupt',
  '说话': 'Speak',
  '正在听 · 松开即发送': 'Listening · Release to send',
  '轻触说话': 'Tap to speak',
  '位': 'LOC',
  '武汉': 'Wuhan',
  '先不': 'Not now',
  '一处街巷，一段江风。我来陪你慢慢讲。': 'A lane and a river breeze. I will guide you at your pace.',
  '语音代答': 'Voice reply',
  '运行状态': 'Runtime status',
  '找吃的': 'Food',
  '正在播报': 'Speaking',
  '知识、规划、动作和会话均在手机内运行': 'Knowledge, planning, actions and chat run on this phone.',
  '执行过程': 'Process',
  '中文': 'Chinese',
  '实时中': 'Live',
  '高德优先': 'AMap preferred',
  '未开启': 'Off',
  '联网 · 开': 'Web · On',
  '联网 · 关': 'Web · Off',
  '联网 · 缺 Key': 'Web · Key missing',
  '未配置 Search Key': 'Search key not configured',
  '实时与新知问题自动检索': 'Auto-search for live and new questions',
  '当前仅用本地资料': 'Using local sources only',
  '就绪': 'Ready',
  '加载中': 'Loading',
  '尚未运行': 'Not run',
  'DeepSeek Key 已保存；可选择更换或清除。': 'DeepSeek key is saved. You can replace or clear it.',
  '未配置 Key 时仍可使用本地知识、路线和城市服务。': 'Without a key, local knowledge, routes and city services remain available.',
  '输入新 Key 可更换；留空不会覆盖': 'Enter a new key to replace it; leave blank to keep it',
  '输入自己的 DeepSeek API Key': 'Enter your DeepSeek API key',
  '测试中…': 'Testing...',
  '测试连接': 'Test connection',
  '测试搜索': 'Test search',
  '手机本地核心 · DeepSeek 就绪': 'On-device core · DeepSeek ready',
  '手机本地核心 · 本地模式': 'On-device core · Local mode',
  '联网搜索已关闭；本地知识仍可用。': 'Web search is off. Local knowledge remains available.',
  '联网搜索已开启，但还没有搜索 Key。': 'Web search is on, but no search key is configured.',
  '尚未配置联网搜索': 'Web search is not configured',
  '打开定位，讲解会更贴近你': 'Turn on location for more relevant guidance',
  '已连接': 'Connected',
  '未连接': 'Disconnected',
  '未启用': 'Disabled',
  '尚未收到模型回执': 'No model response yet',
  '最近口播': 'Latest voice',
  '推荐': 'Recommended',
  '图片': 'Image',
  '网页来源': 'Web source',
  '允许能力': 'Allowed capabilities',
  '动作': 'Action',
  '权限': 'Permission',
  '事件': 'Events',
  '链头': 'Chain head',
  '体感': 'Feels like',
  '降雨': 'Rain',
  '今天': 'Today',
  '天气': 'Weather',
  '详情': 'Details',
  '收起': 'Collapse',
  '展开': 'Expand',
  '已交付': 'Delivered',
  '需要补充信息': 'Needs more information',
  '无法核验': 'Could not verify',
  '修改上一问': 'Edit previous question',
  '重新回答': 'Answer again',
  '不是这个意思': 'That is not what I meant',
  '本地降级': 'Local fallback',
  '本地安全改写': 'Local safety rewrite',
  '需要补充或核验': 'Needs more detail or verification',
  '等你补充': 'Waiting for more detail',
  '正在整理答案…': 'Preparing answer...',
  '知识来自本地已归档资料；动态信息需在使用前重新核验。': 'This answer uses archived local material; verify dynamic information before use.',
  '审计链 OK': 'Audit chain OK',
  '审计链 BLOCKED': 'Audit chain BLOCKED',
  '地图入口已准备好': 'Map link ready',
  '动作回执': 'Action receipt',
  '图片预览': 'Image preview',
  '国内网络图片': 'Domestic web image',
  '知识库图片': 'Knowledge-base image',
  'Host 地址': 'Host address',
  '配对码（USB 联调可留空）': 'Pairing code (optional over USB)',
  '断开 Host': 'Disconnect Host',
  '连接 Host': 'Connect Host',
  '正在获取位置…': 'Getting location...',
  '仅本次定位': 'Use location once',
  '实时定位未开启': 'Live location is off',
  '正在启用高德定位…': 'Enabling AMap location...',
  '正在开启系统定位…': 'Enabling system location...',
  '实时定位开启失败': 'Could not enable live location',
  '实时定位已停止': 'Live location stopped',
  '实时位置已更新，地址正在解析': 'Live position updated; resolving address',
  '正在获取位置并解析中文地址…': 'Getting location and resolving the address...',
  '位置已获取，但系统未能解析成可读地址': 'Location received, but no readable address was available',
  '定位没有完成': 'Location did not complete',
  '会话已恢复，请重新获取当前位置': 'Session restored. Refresh the current location.',
  'Host 重启后不会复用旧位置': 'The old location is not reused after a Host restart',
  '正在播报回答': 'Speaking the answer',
  '正在准备自然女声': 'Preparing natural voice',
  '自然女声正在播报': 'Speaking with natural voice',
  '播报已停止': 'Speaking stopped',
  '播报完成': 'Speaking complete',
  '自然女声暂不可用，使用离线女声': 'Natural voice is unavailable; using offline voice',
  '正在播报短句': 'Speaking a short reply',
  '语音识别完成': 'Voice recognition complete',
  '没有识别到语音内容': 'No speech was recognized',
  '正在结束录音并识别…': 'Finishing recording and recognizing speech...',
  '监听中': 'Listening',
  '按住说话可输入中文语音': 'Hold to speak',
  '按住说话可输入英文语音': 'Hold to speak in English',
  '页面、接待员正文和语音都使用中文。': 'The interface, receptionist reply and voice use Chinese.',
  '已恢复上次的任务、路线和待确认动作。精确位置不会复用，需要重新定位。': 'The previous task, route and pending action were restored. The precise location was not reused; refresh it before continuing.',
  '想去哪儿、吃什么？': 'Where to go, or what to eat?',
  'English': 'English'
};

function replaceCommonEnglish(value: string): string {
  const replacements: Array<[string, string]> = [
    ['手机本地核心初始化中', 'On-device core initializing'],
    ['正在加载本地知识库', 'Loading the on-device knowledge base'],
    ['正在加载本地知识、路线和城市服务', 'Loading on-device knowledge, routes and city services'],
    ['本地核心加载失败：', 'On-device core failed to load: '],
    ['本地偏好恢复失败：', 'Failed to restore local preferences: '],
    ['本地任务失败：', 'Local task failed: '],
    ['API Key 已安全保存，并会在后续应用更新中保留；不会显示完整内容。', 'API key saved securely and retained across app updates. The full value is never displayed.'],
    ['DeepSeek API Key 已保存到本机安全存储，后续应用更新不会要求重复录入。', 'The DeepSeek API key is stored securely on this device and will be retained across app updates.'],
    ['保存失败：', 'Save failed: '],
    ['正在测试 DeepSeek 连接…', 'Testing the DeepSeek connection...'],
    ['测试连接失败：', 'Connection test failed: '],
    ['连接失败，已保留本地确定性模式。', 'Connection failed; deterministic local mode remains active.'],
    ['请先输入 API Key，或先保存一个 Key。', 'Enter an API key or save one first.'],
    ['API Key 已清除；本地确定性模式仍然可用。', 'API key cleared. Deterministic local mode remains available.'],
    ['API Key 已清除，当前使用手机本地确定性模式。', 'API key cleared. On-device deterministic mode is active.'],
    ['API Key 已清除。', 'API key cleared.'],
    ['请先选择博查或 Tavily，并保存 Search API Key。', 'Choose Bocha or Tavily and save a search API key first.'],
    ['正在测试搜索接口…', 'Testing the search provider...'],
    ['搜索测试失败：', 'Search test failed: '],
    ['Bing RSS 免 Key 搜索已启用。', 'Keyless Bing RSS search is enabled.'],
    ['搜索 Key 已写入本机安全存储，联网搜索已自动开启。', 'Search key saved securely; web search is now on.'],
    ['搜索 Key 保存失败：', 'Failed to save the search key: '],
    ['搜索 Key 已清除；联网搜索会安全回退到本地资料。', 'Search key cleared; web search falls back safely to local material.'],
    ['执行失败：', 'Run failed: '],
    ['连接中', 'Connecting'],
    ['Host 已连接', 'Host connected'],
    ['连接失败', 'Connection failed'],
    ['交付卡已复制', 'Delivery card copied'],
    ['交付卡已复制到系统剪贴板。', 'Delivery card copied to the clipboard.'],
    ['交付卡复制失败：', 'Failed to copy the delivery card: '],
    ['接待员尚未就绪，消息没有发送', 'The receptionist is not ready; the message was not sent'],
    ['Host 尚未连接，消息没有发送', 'The Host is not connected; the message was not sent'],
    ['手机本地核心仍在初始化，请稍等一下', 'The on-device core is still initializing; please wait'],
    ['请先输入文字，再点发送', 'Enter text before sending'],
    ['已停止当前生成，旧回答不会继续回写。', 'Generation stopped. The previous answer will not be written back.'],
    ['系统音频抢占，已停止播报和生成；请确认后继续', 'System audio interrupted playback and generation. Confirm before continuing.'],
    ['系统音频抢占，已停止当前播报和生成。恢复不会自动继续。', 'System audio stopped playback and generation. Recovery will not resume automatically.'],
    ['实时定位开启失败', 'Could not enable live location'],
    ['实时定位已停止', 'Live location stopped'],
    ['实时位置已更新，地址正在解析', 'Live position updated; resolving the address'],
    ['正在获取位置并解析中文地址…', 'Getting location and resolving the address...'],
    ['位置已获取，但系统未能解析成可读地址', 'Location received, but no readable address was available'],
    ['定位没有完成', 'Location did not complete'],
    ['审计核心未就绪，外部动作保持关闭。', 'The audit core is not ready; external actions remain disabled.'],
    ['无法打开外部入口：', 'Could not open the external link: '],
    ['会话已恢复，请重新获取当前位置', 'Session restored. Refresh the current location.'],
    ['Host 重启后不会复用旧位置', 'The old location is not reused after a Host restart'],
    ['Host 返回错误', 'The Host returned an error'],
    ['正在播报回答', 'Speaking the answer'],
    ['正在准备麦克风…', 'Preparing the microphone...'],
    ['语音输入启动失败：', 'Voice input failed to start: '],
    ['正在结束录音并识别…', 'Finishing recording and recognizing speech...'],
    ['结束录音失败：', 'Failed to finish recording: '],
    ['正在播报回答', 'Speaking the answer'],
    ['语音播报失败：', 'Voice playback failed: '],
    ['正在准备自然女声', 'Preparing natural voice'],
    ['自然女声正在播报', 'Speaking with natural voice'],
    ['播报已停止', 'Speaking stopped'],
    ['播报完成', 'Speaking complete'],
    ['自然女声暂不可用，使用离线女声', 'Natural voice is unavailable; using offline voice'],
    ['麦克风权限未授予', 'Microphone permission was not granted'],
    ['麦克风已就绪，请说话；松开发送', 'Microphone ready. Speak and release to send.'],
    ['麦克风启动失败：', 'Microphone failed to start: '],
    ['听到声音了，请继续说', 'Speech detected. Continue speaking.'],
    ['检测到停顿，正在识别…', 'Pause detected. Recognizing speech...'],
    ['语音识别失败', 'Speech recognition failed'],
    ['正在播报短句', 'Speaking a short reply'],
    ['没有识别到语音内容', 'No speech was recognized'],
    ['语音识别完成', 'Voice recognition complete'],
    ['按住说话可输入中文语音', 'Hold to speak in Chinese'],
    ['按住说话可输入英文语音', 'Hold to speak in English'],
    ['高德定位', 'AMap location'],
    ['系统定位', 'System location'],
    ['地址级别：道路附近', 'Address level: near a road'],
    ['地址级别：小区或附近地点', 'Address level: neighborhood or nearby place'],
    ['地址级别：附近地点', 'Address level: nearby place'],
    ['地址级别：行政区', 'Address level: administrative area'],
    ['当前没有取得联网网页来源', 'No web source was obtained'],
    ['知识来自本地已归档资料；动态信息需在使用前重新核验。', 'This answer uses archived local material; verify dynamic information before use.'],
    ['这是可观察的执行摘要，不是模型原始思考过程或隐藏思维链。', 'This is an observable execution summary, not raw model reasoning or hidden chain of thought.'],
    ['使用当前对话和位置状态', 'Using the current conversation and location state'],
    ['联网网页来源未取得', 'No web source was obtained'],
    ['当前问题无需外部来源', 'No external source is required for this question'],
    ['正文、来源、图片和真值边界已整理', 'The answer, sources, images and truth boundary are prepared'],
    ['等待用户确认；尚未下单、付款或执行外部动作', 'Waiting for user confirmation; no order, payment or external action has been executed'],
    ['从本地知识库组织回答', 'Organizing the answer from the local knowledge base'],
    ['动作回执', 'Action receipt'],
    ['地图入口已准备好', 'Map link ready'],
    ['网页来源', 'Web source'],
    ['本地知识资料', 'Local knowledge material'],
    ['资料', 'Material'],
    ['推荐', 'Recommended'],
    ['今天', 'Today'],
    ['访问', 'Accessed'],
    ['汉口江滩', 'Hankou Riverside'],
    ['武汉新天地', 'Wuhan Xintiandi'],
    ['两江夜游', 'Two Rivers Night Cruise'],
    ['湖北省博物馆', 'Hubei Provincial Museum'],
    ['武汉路线：红色印迹', 'Wuhan route: Red heritage'],
    ['武汉路线：荆楚文脉', 'Wuhan route: Jingchu cultural heritage'],
    ['武汉路线：潮玩乐园', 'Wuhan route: Play parks'],
    ['武汉路线：都市漫游', 'Wuhan route: Urban city walk'],
    ['武汉路线：', 'Wuhan route: '],
    ['红色印迹', 'Red heritage'],
    ['荆楚文脉', 'Jingchu cultural heritage'],
    ['潮玩乐园', 'Play parks'],
    ['都市漫游', 'Urban city walk'],
    ['短时路线交付', 'Short route delivery'],
    ['武汉讲解交付', 'Wuhan guide delivery'],
    ['江岸老汉口九十分钟连续线', 'Jiang an Hankou 90-minute continuous walk'],
    ['老汉口九十分钟连续线', 'Hankou 90-minute continuous walk'],
    ['江汉关博物馆', 'Jianghan Customs Museum'],
    ['江汉关与沿江建筑', 'Jianghan Customs House and the riverside architecture'],
    ['黎黄陂路与巴公房子', 'Lihuangpi Road and Bagong House'],
    ['汉口里', 'Hankou Li'],
    ['黎黄陂路', 'Lihuangpi Road'],
    ['巴公房子', 'Bagong House'],
    ['汉口漫游', 'Hankou city walk'],
    ['预留返程与机动时间', 'Return and buffer time'],
    ['根据当前位置和交通状态调整', 'Adjust for the current location and traffic'],
    ['候选停留时间，不含精确交通与排队时间', 'Suggested stop duration; excludes exact transport and queue time'],
    ['CURATED_ROUTE_CANDIDATE; 交通、开放时间、天气、预约和客流需当天核验', 'CURATED_ROUTE_CANDIDATE; verify transport, opening hours, weather, reservations and crowds on the day'],
    ['CURATED_ROUTE_CANDIDATE；交通、开放时间、天气、预约和客流需当天核验', 'CURATED_ROUTE_CANDIDATE; verify transport, opening hours, weather, reservations and crowds on the day'],
    ['CURATED_ROUTE_CANDIDATE; 交通, 开放时间, 天气, 预约和客流需当天核验', 'CURATED_ROUTE_CANDIDATE; verify transport, opening hours, weather, reservations and crowds on the day'],
    ['CURATED_ROUTE_CANDIDATE; 交通, 开放时间, 天气, 预About和客流需当天核验', 'CURATED_ROUTE_CANDIDATE; verify transport, opening hours, weather, reservations and crowds on the day'],
    ['交通, 开放时间, 天气', 'transport, opening hours, weather'],
    ['和客流需当天核验', 'and crowds must be verified on the day'],
    ['交通、开放时间、天气、预约和客流需当天核验', 'verify transport, opening hours, weather, reservations and crowds on the day'],
    [' 张知识卡', ' knowledge cards'],
    [' 条路线', ' routes'],
    [' 个本地商户候选', ' local merchants'],
    ['精度约 ', 'Accuracy about '],
    [' 米 · 实时更新 · ', ' meters · Live updates · '],
    ['实时更新', 'Live updates'],
    ['分钟', 'minutes'],
    ['小时', 'hours'],
    ['公里', 'km'],
    ['米', 'm'],
    ['。', '.'],
    ['；', '; '],
    ['、', ', ']
  ];
  let translated = value;
  for (const pair of replacements) {
    translated = translated.replaceAll(pair[0], pair[1]);
  }
  return translated;
}

class ChatItem {
  id: number;
  role: string;
  text: string;
  media: KnowledgeMedia[];
  affect: AffectSignal | null;
  process: ExecutionProcess | null;
  createdAt: string;

  constructor(
    id: number,
    role: string,
    text: string,
    media: KnowledgeMedia[] = [],
    affect: AffectSignal | null = null,
    process: ExecutionProcess | null = null,
    createdAt: string = new Date().toISOString()
  ) {
    this.id = id;
    this.role = role;
    this.text = text;
    this.media = media;
    this.affect = affect;
    this.process = process;
    this.createdAt = createdAt;
  }
}

function isPlainGeneralDelivery(delivery: DeliveryInfo | null): boolean {
  return delivery !== null &&
    delivery.order_type === 'GENERAL' &&
    delivery.sources.length === 0 &&
    delivery.steps.length === 0 &&
    delivery.media_count === 0 &&
    delivery.action === undefined;
}

function isPlainTicketGuidance(delivery: DeliveryInfo | null): boolean {
  return delivery !== null &&
    delivery.order_type === 'TICKET_RECOMMENDATION' &&
    delivery.sources.length === 0 &&
    delivery.steps.length === 0 &&
    delivery.media_count === 0 &&
    delivery.action === undefined;
}

function shouldHideDeliveryChrome(
  delivery: DeliveryInfo | null,
  taskStatus: string = ''
): boolean {
  if (delivery === null) {
    return false;
  }
  const nonAnswerStatuses: string[] = [
    'COLLECTING',
    'NEEDS_EVIDENCE',
    'REFUSED',
    'STOPPED',
    'CANCELLED'
  ];
  return nonAnswerStatuses.includes(taskStatus) ||
    nonAnswerStatuses.includes(delivery.status) ||
    isPlainGeneralDelivery(delivery) ||
    isPlainTicketGuidance(delivery);
}

function displayProviderName(provider: string, degraded: boolean): string {
  const normalized = provider.trim();
  if (normalized === 'local-fallback' || normalized === 'local-audit-fallback') {
    return '本地降级';
  }
  if (normalized === 'local-guard') {
    return '本地安全改写';
  }
  if (normalized === 'local-deterministic' || normalized === 'deterministic') {
    return '本地模式';
  }
  if (normalized === 'deepseek-flash') {
    return degraded ? 'DeepSeek · 降级' : 'DeepSeek';
  }
  return degraded && normalized.length > 0 ?
    `${normalized} · 降级` : normalized;
}

function deliveryStatusLabel(
  delivery: DeliveryInfo,
  revision: number
): string {
  if (delivery.status === 'COLLECTING') {
    return '需要补充信息';
  }
  if (delivery.status === 'NEEDS_EVIDENCE') {
    return '无法核验';
  }
  if (delivery.status === 'REFUSED') {
    return '未执行';
  }
  if (delivery.status === 'STOPPED' || delivery.status === 'CANCELLED') {
    return '已停止';
  }
  return revision > 1 ? `第 ${revision} 版` : '已交付';
}

function sessionStateLabel(value: string): string {
  const labels: Record<string, string> = {
    'LOCAL_BOOT': '正在启动',
    'IDLE': '待命',
    'PLANNING': '规划中',
    'COLLECTING': '需要补充信息',
    'NEEDS_EVIDENCE': '无法核验',
    'COMPLETE': '已完成',
    'WAITING_CONFIRMATION': '等你确认',
    'INTERRUPTED': '已暂停',
    'REFUSED': '未执行',
    'STOPPED': '已停止',
    'UNAUDITED_LOCAL': '仅本地、未审计',
    'ERROR': '异常'
  };
  return labels[value] || value;
}

@Entry
@Component
struct Index {
  @State hostUrl: string = 'http://127.0.0.1:8766';
  @State pairingCode: string = '';
  @State inputText: string = '';
  @State statusText: string = '手机本地核心初始化中';
  @State connectionReady: boolean = false;
  @State localCoreReady: boolean = false;
  @State localCoreStatus: string = '正在加载本地知识库';
  @State currentTimeContextText: string = '等待首轮对话采集';
  @State apiKeyInput: string = '';
  @State apiKeyPresent: boolean = false;
  @State confirmClearApiKey: boolean = false;
  @State providerTesting: boolean = false;
  @State providerTestStatus: string = '';
  @State webSearchEnabled: boolean = false;
  @State webSearchProvider: string = 'bing';
  @State webSearchKeyPresent: boolean = false;
  @State webSearchKeyInput: string = '';
  @State webSearchTesting: boolean = false;
  @State webSearchTestStatus: string = '尚未配置联网搜索';
  @State sessionState: string = 'LOCAL_BOOT';
  @State sessionId: string = '';
  @State sessionActionBusy: boolean = false;
  @State confirmClearSession: boolean = false;
  @State sessionActionFeedback: string = '';
  @State messages: ChatItem[] = [];
  @State lastUserText: string = '';
  @State streamingText: string = '';
  @State isStreaming: boolean = false;
  @State busy: boolean = false;
  @State errorText: string = '';
  @State modelName: string = '';
  @State voiceStatus: string = '按住说话可输入中文语音';
  @State listening: boolean = false;
  @State speaking: boolean = false;
  @State voiceReplyEnabled: boolean = true;
  @State languageMode: string = 'zh-CN';
  @State lastSpeechText: string = '';
  @State showSettingsDrawer: boolean = false;
  @State showCapabilityPanel: boolean = false;
  @State locationText: string = '实时定位未开启';
  @State locationDetailText: string = '';
  @State liveLocationEnabled: boolean = false;
  @State liveLocationStarting: boolean = false;
  @State locating: boolean = false;
  @State showAmapPanel: boolean = false;
  @State currentLatitude: number = 0;
  @State currentLongitude: number = 0;
  @State currentAccuracy: number = 0;
  @State routeTitle: string = '';
  @State routeMinutes: number = 0;
  @State routeStopsText: string = '';
  @State routeBoundary: string = '';
  @State pendingActionId: string = '';
  @State actionLabel: string = '';
  @State actionPreview: string = '';
  @State actionAdapter: string = '';
  @State actionBusy: boolean = false;
  @State receiptStatus: string = '';
  @State receiptMessage: string = '';
  @State receiptAdapter: string = '';
  @State receiptLinks: ExternalLink[] = [];
  @State weatherInfo: WeatherInfo | null = null;
  @State placeItems: PlaceInfo[] = [];
  @State placeScope: string = '';
  @State placeBoundary: string = '';
  @State previewMedia: KnowledgeMedia | null = null;
  @State previewScale: number = 1;
  @State currentTask: TaskState | null = null;
  @State currentDelivery: DeliveryInfo | null = null;
  @State currentJourney: JourneyInfo | null = null;
  @State currentAudit: AuditSummary | null = null;
  @State showDeliveryDetails: boolean = false;
  @State showAuditDetails: boolean = false;
  @State expandedProcessMessageId: number = -1;
  @State entranceStage: number = 0;
  @State showEntranceOverlay: boolean = true;
  @State entranceOverlayOpacity: number = 1;
  private client: SaigClient | null = null;
  private localCore: LocalAgentCore | null = null;
  private streamingRawText: string = '';
  private streamingStartedAt: string = '';
  private liveLocation: LiveLocationService | null = null;
  private speech: SpeechService | null = null;
  private conversationScroller: Scroller = new Scroller();
  private nextMessageId: number = 1;
  private generationId: string = '';
  private lastSentLatitude: number = 0;
  private lastSentLongitude: number = 0;
  private lastSentLocationAt: number = 0;
  private lastSentDisplayAddress: string = '';
  private lastSentAddressLevel: string = '';
  private locationStartedForMap: boolean = false;
  private preferencesStore: preferences.Preferences | null = null;
  private persistedSessionId: string = '';
  private resumeLocationOnNextShow: boolean = false;
  private amapSdkKey: string = '';
  private amapPrivacyAgreed: boolean = false;
  private localTurnToken: number = 0;

  private tr(zh: string): string {
    return this.trDynamic(zh);
  }

  private trDynamic(value: string): string {
    if (this.languageMode !== 'en') {
      return value;
    }
    const exact = PAGE_EN[value];
    if (exact !== undefined) {
      return exact;
    }
    const coreMatch = value.match(
      /^(\d+) 张知识卡 · (\d+) 条路线 · (\d+) 个本地商户候选 · (.+)$/
    );
    if (coreMatch !== null) {
      return `${coreMatch[1]} knowledge cards · ${coreMatch[2]} routes · ` +
        `${coreMatch[3]} local merchants · ${coreMatch[4]}`;
    }
    const revisionMatch = value.match(/^第 (\d+) 版$/);
    if (revisionMatch !== null) {
      return `Revision ${revisionMatch[1]}`;
    }
    const auditSummaryMatch = value.match(
      /^任务第 (\d+) 版 · (\d+) 个来源 · (.+)$/
    );
    if (auditSummaryMatch !== null) {
      return `Task revision ${auditSummaryMatch[1]} · ` +
        `${auditSummaryMatch[2]} sources · ${auditSummaryMatch[3]}`;
    }
    const accuracyMatch = value.match(/^精度约 (\d+) 米 · 实时更新 · (.+)$/);
    if (accuracyMatch !== null) {
      return `Accuracy about ${accuracyMatch[1]} meters · Live updates · ` +
        replaceCommonEnglish(accuracyMatch[2]);
    }
    const prefixed: Array<[string, string]> = [
      ['核心：', 'Core: '],
      ['Host 适配器：', 'Host adapter: '],
      ['会话：', 'Session: '],
      ['模型来源：', 'Model source: '],
      ['审计链：', 'Audit chain: '],
      ['最近口播：', 'Latest voice: '],
      ['图片：', 'Image: '],
      ['联网 · ', 'Web · '],
      ['允许能力：', 'Allowed capabilities: '],
      ['动作：', 'Action: '],
      ['权限：', 'Permission: '],
      ['事件：', 'Events: '],
      ['链头：', 'Chain head: '],
      ['体感 ', 'Feels like '],
      ['降雨 ', 'Rain '],
      ['约 ', 'About '],
      ['精度约 ', 'Accuracy about '],
      ['执行失败：', 'Run failed: '],
      ['保存失败：', 'Save failed: '],
      ['测试连接失败：', 'Connection test failed: '],
      ['搜索测试失败：', 'Search test failed: '],
      ['搜索 Key 保存失败：', 'Failed to save the search key: '],
      ['交付卡复制失败：', 'Failed to copy the delivery card: '],
      ['无法打开外部入口：', 'Could not open the external link: '],
      ['语音输入启动失败：', 'Voice input failed to start: '],
      ['结束录音失败：', 'Failed to finish recording: '],
      ['语音播报失败：', 'Voice playback failed: '],
      ['麦克风启动失败：', 'Microphone failed to start: ']
    ];
    for (const pair of prefixed) {
      if (value.startsWith(pair[0])) {
        let rest = value.substring(pair[0].length);
        rest = replaceCommonEnglish(rest)
          .replaceAll('已连接', 'Connected')
          .replaceAll('未启用', 'Disabled')
          .replaceAll('尚未收到模型回执', 'No model response yet');
        return `${pair[1]}${rest}`;
      }
    }
    return replaceCommonEnglish(value)
      .replace(/第\s*(\d+)\s*页/g, 'page $1');
  }

  private capabilityText(zh: string, en: string): string {
    return this.languageMode === 'en' ? en : zh;
  }

  private localCoreSummary(): string {
    if (this.localCore === null) {
      return this.capabilityText(
        '本地核心正在加载',
        'On-device core is loading'
      );
    }
    const health = this.localCore.health();
    return this.capabilityText(
      `${health.cards} 张知识卡 · ${health.routes} 条路线 · ` +
        `${health.merchants} 个本地商户`,
      `${health.cards} cards · ${health.routes} routes · ` +
        `${health.merchants} local merchants`
    );
  }

  private providerCapabilityValue(): string {
    if (this.modelName.toLowerCase().includes('deepseek')) {
      return this.capabilityText('DeepSeek 已响应', 'DeepSeek responded');
    }
    if (this.apiKeyPresent) {
      return this.capabilityText('Key 已配置', 'Key configured');
    }
    return this.capabilityText('本地模式可用', 'Local mode ready');
  }

  private searchCapabilityValue(): string {
    if (!this.webSearchEnabled) {
      return this.capabilityText('已关闭', 'Off');
    }
    if (this.webSearchProvider === 'bing' || this.webSearchKeyPresent) {
      return this.capabilityText('联网已开启', 'Web on');
    }
    return this.capabilityText('待配置 Key', 'Key required');
  }

  private mapCapabilityValue(): string {
    return this.amapSdkKey.length > 0 && this.amapPrivacyAgreed ?
      this.capabilityText('地图可用', 'Map ready') :
      this.capabilityText('需完成配置', 'Needs setup');
  }

  private locationCapabilityValue(): string {
    return this.liveLocationEnabled ?
      this.capabilityText('前台定位中', 'Foreground live') :
      this.capabilityText('按需开启', 'Enable when needed');
  }

  private useCapabilityPrompt(promptZh: string, promptEn: string): void {
    this.showCapabilityPanel = false;
    this.sendQuickPrompt(this.capabilityText(promptZh, promptEn));
  }

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    this.startEntranceAnimation();
    this.liveLocation = new LiveLocationService();
    this.speech = new SpeechService({
      onListeningChange: (listening: boolean) => {
        this.listening = listening;
      },
      onPartialText: (text: string) => {
        this.inputText = text;
      },
      onFinalText: (text: string) => {
        this.inputText = text;
        this.sendMessage();
      },
      onSpeakingChange: (speaking: boolean) => {
        this.speaking = speaking;
      },
      onStatus: (text: string) => {
        this.voiceStatus = text;
      },
      onError: (text: string) => {
        this.voiceStatus = text;
        this.errorText = text;
      },
      onAudioInterrupted: () => {
        this.handleAudioInterruption();
      }
    });
    this.client = new SaigClient({
      onStatus: (text: string) => {
        this.statusText = text;
      },
      onConnectionChange: (connected: boolean) => {
        this.connectionReady = connected;
        if (connected) {
          this.statusText = '可选 Host 适配器已连接';
          this.lastSentLocationAt = 0;
          this.lastSentDisplayAddress = '';
          this.lastSentAddressLevel = '';
        } else if (this.localCoreReady) {
          this.statusText = this.apiKeyPresent ?
            '手机本地核心 · DeepSeek 就绪' : '手机本地核心 · 本地模式';
        }
      },
      onEvent: (event: ServerEvent) => {
        this.handleServerEvent(event);
      },
      onError: (text: string) => {
        this.errorText = text;
      }
    });
    this.initializeAppState();
  }

  private startEntranceAnimation(): void {
    setTimeout(() => {
      this.entranceStage = 1;
    }, 260);
    setTimeout(() => {
      this.entranceStage = 2;
    }, 380);
    setTimeout(() => {
      this.entranceStage = 3;
    }, 500);
    setTimeout(() => {
      this.entranceOverlayOpacity = 0;
    }, 430);
    setTimeout(() => {
      this.showEntranceOverlay = false;
    }, 700);
  }

  aboutToDisappear(): void {
    this.stopLiveLocation();
    this.client?.disconnect();
    this.localCore?.cancel();
    this.speech?.shutdown();
  }

  onPageHide(): void {
    this.resumeLocationOnNextShow = this.liveLocationEnabled;
    this.stopLiveLocation();
    this.speech?.cancelListening('page_hide');
    this.speech?.stopSpeaking();
    if (this.isStreaming) {
      this.isStreaming = false;
      this.streamingText = '';
      this.streamingStartedAt = '';
      this.sessionState = 'INTERRUPTED';
      this.localCore?.cancel();
    }
  }

  onPageShow(): void {
    if (!this.resumeLocationOnNextShow) {
      return;
    }
    this.resumeLocationOnNextShow = false;
    setTimeout(() => {
      if (!this.liveLocationEnabled && !this.liveLocationStarting) {
        this.toggleLiveLocation(true);
      }
    }, 250);
  }

  private addMessage(
    role: string,
    text: string,
    media: KnowledgeMedia[] = [],
    affect: AffectSignal | null = null,
    process: ExecutionProcess | null = null,
    createdAt: string = new Date().toISOString()
  ): void {
    if (
      role === 'system' &&
      this.messages.length > 0 &&
      this.messages[this.messages.length - 1].role === 'system' &&
      this.messages[this.messages.length - 1].text === text
    ) {
      return;
    }
    this.messages = this.messages.concat(
      new ChatItem(
        this.nextMessageId,
        role,
        text,
        media,
        affect,
        process,
        createdAt
      )
    );
    this.nextMessageId += 1;
    this.persistUiState();
    if (role !== 'assistant') {
      this.scrollConversationToBottom();
    }
  }

  private messageTimeText(createdAt: string): string {
    return formatConversationMessageTime(createdAt);
  }

  private scrollConversationToBottom(): void {
    setTimeout(() => {
      try {
        this.conversationScroller.scrollEdge(Edge.Bottom);
      } catch (_) {
      }
    }, 80);
  }

  private async initializeAppState(): Promise<void> {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      this.localCoreStatus = '正在加载本地知识、路线和城市服务';
      this.localCore = await LocalAgentCore.create(context);
      this.localCoreReady = true;
      this.apiKeyPresent = this.localCore.hasApiKey();
      const health = this.localCore.health();
      this.localCoreStatus =
        `${health.cards} 张知识卡 · ${health.routes} 条路线 · ` +
        `${health.merchants} 个本地商户候选 · ${health.model}`;
      this.modelName = health.api_key_present ?
        `DeepSeek · ${health.model}` : '本地确定性模式';
      this.statusText = health.api_key_present ?
        '手机本地核心 · DeepSeek 就绪' : '手机本地核心 · 本地模式';
    } catch (error) {
      this.localCoreStatus = `本地核心加载失败：${String(error)}`;
      this.errorText = this.localCoreStatus;
    }
    this.resumeLocationOnNextShow = false;
    setTimeout(() => {
      if (!this.liveLocationEnabled && !this.liveLocationStarting) {
        this.toggleLiveLocation(true);
      }
    }, 900);
    if (this.errorText.length === 0) {
      this.statusText = this.apiKeyPresent ?
        '手机本地核心 · DeepSeek 就绪' : '手机本地核心 · 本地模式';
    }
    if (this.localCore !== null) {
      setTimeout(() => {
        this.initializePersistentState(context);
      }, 0);
    }
  }

  private async initializePersistentState(
    context: common.UIAbilityContext
  ): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    try {
      this.preferencesStore =
        await preferences.getPreferences(context, 'saig_app');
      await this.localCore.attachPreferences(this.preferencesStore);
      const checkpointAppVersion =
        `${await this.preferencesStore.get('checkpoint_app_version', '')}`;
      if (checkpointAppVersion !== APP_VERSION) {
        await this.localCore.resetSession(true);
        this.messages = [];
        this.currentTask = null;
        this.currentDelivery = null;
        this.currentJourney = null;
        this.currentAudit = null;
        this.streamingText = '';
        this.streamingRawText = '';
        this.persistedSessionId = '';
        await this.preferencesStore.put(
          'checkpoint_app_version',
          APP_VERSION
        );
        await this.preferencesStore.flush();
        this.addMessage(
          'system',
          '应用已更新，上一版本的任务检查点已清理，避免恢复旧错误回答。'
        );
      }
      this.refreshWebSearchSettings();
      try {
        await this.preferencesStore.delete('visible_messages');
        await this.preferencesStore.flush();
      } catch (_) {
      }
      this.persistedSessionId =
        `${await this.preferencesStore.get('session_id', '')}`;
      this.amapSdkKey =
        await AmapKeyStore.loadOrMigrate(this.preferencesStore);
      if (AmapKeyStore.currentWarning().length > 0) {
        this.errorText =
          '地图 Key 安全迁移暂未完成，其他设置已继续加载；本次仍可使用旧 Key。';
      }
      this.amapPrivacyAgreed =
        `${await this.preferencesStore.get('amap_privacy_agreed', 'false')}` === 'true';
      const checkpointLanguageMode =
        `${await this.preferencesStore.get('checkpoint_language_mode', '')}`;
      this.languageMode = 'zh-CN';
      this.client?.setLanguageMode(this.languageMode);
      this.localCore.setLanguageMode(this.languageMode);
      this.speech?.setLanguageMode(this.languageMode);
      this.voiceStatus = this.languageMode === 'en' ?
        '按住说话可输入英文语音' : '按住说话可输入中文语音';
      const languageMismatch =
        checkpointLanguageMode.length > 0 &&
        checkpointLanguageMode !== this.languageMode;
      const legacyUnknownEnglishCheckpoint =
        checkpointLanguageMode.length === 0 && this.languageMode === 'en';
      if (languageMismatch || legacyUnknownEnglishCheckpoint) {
        await this.localCore.resetSession(true);
      }
      const restoredTask =
        languageMismatch || legacyUnknownEnglishCheckpoint ?
          null : this.localCore.getLastTask();
      if (restoredTask !== null) {
        this.currentTask = restoredTask;
        const restoredDelivery = restoredTask.delivery ?? null;
        const plainGeneral = shouldHideDeliveryChrome(
          restoredDelivery,
          restoredTask.status
        );
        this.currentDelivery = plainGeneral ? null : restoredDelivery;
        this.currentJourney = !plainGeneral && restoredDelivery !== null &&
          restoredDelivery.journey !== undefined ?
          restoredDelivery.journey : null;
        this.showDeliveryDetails = false;
        this.sessionState = restoredTask.status;
        this.currentAudit = plainGeneral ?
          null : this.localCore.getLastAuditSummary();
      }
      const restoredPlan =
        languageMismatch || legacyUnknownEnglishCheckpoint ?
          null : this.localCore.getLastPlan();
      if (restoredPlan !== null) {
        this.applyPlan(restoredPlan);
      }
      const restoredAction =
        languageMismatch || legacyUnknownEnglishCheckpoint ?
          null : this.localCore.getPendingAction();
      if (restoredAction !== null) {
        this.applyAction(restoredAction);
      }
      if (this.localCore.wasRestored()) {
        this.addMessage(
          'system',
          this.tr('已恢复上次的任务、路线和待确认动作。精确位置不会复用，需要重新定位。')
        );
      }
      await this.preferencesStore.put(
        'checkpoint_language_mode',
        this.languageMode
      );
      await this.preferencesStore.put(
        'checkpoint_app_version',
        APP_VERSION
      );
      await this.preferencesStore.flush();
    } catch (error) {
      this.errorText = `本地偏好恢复失败：${String(error)}`;
    }
  }

  private async persistUiState(): Promise<void> {
    if (this.preferencesStore === null) {
      return;
    }
    try {
      await this.preferencesStore.delete('visible_messages');
      await this.preferencesStore.put('session_id', this.sessionId);
      await this.preferencesStore.put(
        'checkpoint_language_mode',
        this.languageMode
      );
      await this.preferencesStore.flush();
    } catch (_) {
    }
  }

  private assistantReady(): boolean {
    return (this.localCoreReady && this.localCore !== null) ||
      (this.connectionReady && this.client !== null);
  }

  private async sendLocalMessage(text: string): Promise<void> {
    if (this.localCore === null || !this.localCoreReady) {
      throw new Error('手机本地核心尚未就绪');
    }
    const turnToken = this.localTurnToken + 1;
    this.localTurnToken = turnToken;
    this.busy = true;
    this.isStreaming = true;
    this.streamingStartedAt = new Date().toISOString();
    this.streamingText = '';
    this.streamingRawText = '';
    this.sessionState = 'PLANNING';
    this.clearAction();
    this.receiptStatus = '';
    this.receiptLinks = [];
    this.routeTitle = '';
    this.routeStopsText = '';
    this.routeBoundary = '';
    this.weatherInfo = null;
    this.placeItems = [];
    this.placeScope = '';
    this.placeBoundary = '';
    try {
      if (
        this.currentJourney !== null &&
        isJourneyHotelFoodFollowup(text)
      ) {
        this.localCore.setJourneyContext(this.currentJourney);
      }
      const result = await this.localCore.handleUserMessage(
        text,
        (delta: string) => {
          if (turnToken === this.localTurnToken && this.isStreaming) {
            this.streamingRawText += delta;
            this.streamingText =
              normalizeAssistantDisplayText(this.streamingRawText);
          }
        }
      );
      if (turnToken === this.localTurnToken) {
        this.applyLocalResult(result);
      }
    } catch (error) {
      if (turnToken !== this.localTurnToken) {
        return;
      }
      const message = String(error);
      this.isStreaming = false;
      this.streamingText = '';
      this.streamingStartedAt = '';
      this.sessionState = 'INTERRUPTED';
      if (message.indexOf('CANCELLED') < 0) {
        this.errorText = `本地任务失败：${message}`;
      }
    } finally {
      if (turnToken === this.localTurnToken) {
        this.busy = false;
        this.isStreaming = false;
      }
    }
  }

  private applyLocalResult(result: LocalTurnResult): void {
    const plainGeneral = shouldHideDeliveryChrome(
      result.delivery,
      result.task.status
    );
    this.streamingText = result.text;
    this.currentTask = result.task;
    this.currentDelivery = plainGeneral ? null : result.delivery;
    this.currentJourney = !plainGeneral ?
      (result.journey ?? result.delivery.journey ??
        result.service?.journey ?? null) : null;
    this.showDeliveryDetails = false;
    this.currentAudit = plainGeneral ? null : result.audit;
    this.sessionState = result.task.status;
    if (result.time_context !== undefined) {
      this.currentTimeContextText = this.languageMode === 'en' ?
        result.time_context.display_en : result.time_context.display_zh;
    }
    this.modelName = displayProviderName(result.provider, result.degraded);
    if (result.plan !== undefined) {
      this.applyPlan(result.plan);
    }
    if (result.action !== undefined) {
      this.applyAction(result.action);
    } else {
      this.clearAction();
    }
    if (result.service !== undefined) {
      this.applyServiceResult(result.service as CityServiceResult);
    } else {
      this.weatherInfo = null;
      this.placeItems = [];
      this.placeScope = '';
      this.placeBoundary = '';
    }
    this.finishStreaming(
      plainGeneral ? [] : result.media,
      plainGeneral ? null : result.affect,
      plainGeneral ? null : result.process
    );
    const speechText = compactSpeechText(
      result.speech_text,
      this.languageMode === 'en' ? 120 : 72,
      this.languageMode
    );
    this.lastSpeechText = speechText;
    if (this.voiceReplyEnabled && speechText.length > 0) {
      this.speech?.speak(speechText);
    }
  }

  private async saveProviderKey(): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    try {
      await this.localCore.saveApiKey(this.apiKeyInput);
      this.confirmClearApiKey = false;
      this.apiKeyPresent = true;
      this.apiKeyInput = '';
      this.providerTestStatus =
        'API Key 已安全保存，并会在后续应用更新中保留；不会显示完整内容。';
      this.statusText = '手机本地核心 · DeepSeek 已配置';
      this.modelName = 'DeepSeek · deepseek-flash';
      this.addMessage(
        'system',
        'DeepSeek API Key 已保存到本机安全存储，后续应用更新不会要求重复录入。'
      );
    } catch (error) {
      this.providerTestStatus = `保存失败：${String(error)}`;
      this.errorText = this.providerTestStatus;
    }
  }

  private async testProviderKey(): Promise<void> {
    if (this.localCore === null || this.providerTesting) {
      return;
    }
    this.providerTesting = true;
    this.confirmClearApiKey = false;
    this.providerTestStatus = '正在测试 DeepSeek 连接…';
    try {
      const result = await this.localCore.testProvider(this.apiKeyInput);
      this.providerTestStatus = result.ok ?
        `${result.message} 延迟 ${result.latency_ms} ms。` :
        `${result.message} 错误码：${result.code}。`;
      if (!result.ok && result.code === 'API_KEY_MISSING') {
        this.providerTestStatus = '请先输入 API Key，或先保存一个 Key。';
      }
    } finally {
      this.providerTesting = false;
    }
  }

  private async clearProviderKey(): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    await this.localCore.clearApiKey();
    this.confirmClearApiKey = false;
    this.apiKeyPresent = false;
    this.apiKeyInput = '';
    this.providerTestStatus = 'API Key 已清除；本地确定性模式仍然可用。';
    this.statusText = '手机本地核心 · 本地模式';
    this.modelName = '本地确定性模式';
    this.addMessage('system', 'API Key 已清除，当前使用手机本地确定性模式。');
  }

  private refreshWebSearchSettings(): void {
    if (this.localCore === null) {
      return;
    }
    const settings = this.localCore.getWebSearchSettings();
    this.webSearchEnabled = settings.enabled;
    this.webSearchProvider = settings.provider;
    this.webSearchKeyPresent = settings.key_present;
    const providerLabel = settings.provider === 'tavily' ?
      'Tavily' : (settings.provider === 'bocha' ? '博查' : 'Bing RSS 免 Key');
    this.webSearchTestStatus = !settings.enabled ?
      '联网搜索已关闭；本地知识仍可用。' :
      (settings.key_present ?
        `${providerLabel} 已就绪。` :
        '联网搜索已开启，但还没有搜索 Key。');
  }

  private async toggleWebSearch(enabled: boolean): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    await this.localCore.setWebSearchEnabled(enabled);
    this.refreshWebSearchSettings();
  }

  private resetConversationUi(): void {
    this.localTurnToken += 1;
    this.speech?.stopSpeaking();
    this.speech?.cancelListening('session_change');
    this.stopLiveLocation();
    this.currentLatitude = 0;
    this.currentLongitude = 0;
    this.currentAccuracy = 0;
    this.lastSentLatitude = 0;
    this.lastSentLongitude = 0;
    this.lastSentLocationAt = 0;
    this.locationText = '实时定位未开启';
    this.locationDetailText = '';
    this.resumeLocationOnNextShow = false;
    this.messages = [];
    this.nextMessageId = 1;
    this.inputText = '';
    this.lastUserText = '';
    this.lastSpeechText = '';
    this.streamingText = '';
    this.streamingRawText = '';
    this.streamingStartedAt = '';
    this.generationId = '';
    this.isStreaming = false;
    this.busy = false;
    this.errorText = '';
    this.currentTask = null;
    this.currentDelivery = null;
    this.currentJourney = null;
    this.currentAudit = null;
    this.weatherInfo = null;
    this.placeItems = [];
    this.placeScope = '';
    this.placeBoundary = '';
    this.routeTitle = '';
    this.routeMinutes = 0;
    this.routeStopsText = '';
    this.routeBoundary = '';
    this.receiptStatus = '';
    this.receiptMessage = '';
    this.receiptAdapter = '';
    this.receiptLinks = [];
    this.pendingActionId = '';
    this.actionLabel = '';
    this.actionPreview = '';
    this.actionAdapter = '';
    this.actionBusy = false;
    this.clearAction();
    this.showDeliveryDetails = false;
    this.showAuditDetails = false;
    this.expandedProcessMessageId = -1;
    this.previewMedia = null;
    this.previewScale = 1;
    this.currentTimeContextText = '等待首轮对话采集';
    this.sessionState = 'IDLE';
    this.voiceStatus = this.languageMode === 'en' ?
      'Hold to speak in English' : '按住说话可输入中文语音';
  }

  private async startNewSession(): Promise<void> {
    if (this.sessionActionBusy) {
      return;
    }
    if (this.busy && !this.isStreaming) {
      return;
    }
    this.sessionActionBusy = true;
    this.errorText = '';
    this.sessionActionFeedback = '';
    try {
      if (this.isStreaming) {
        await this.stopGeneration(false);
      }
      await this.localCore?.resetSession(true);
      if (this.connectionReady && this.client !== null &&
        this.sessionId.length > 0) {
        this.sessionId = await this.client.createNewSession();
        this.persistedSessionId = this.sessionId;
      } else {
        this.sessionId = '';
        this.persistedSessionId = '';
      }
      this.resetConversationUi();
      await this.persistUiState();
      this.sessionActionFeedback =
        '新会话已开始；设置和模型 Key 保留。';
      this.addMessage('system', this.sessionActionFeedback);
    } catch (error) {
      this.errorText = `新会话创建失败：${String(error)}`;
      this.sessionActionFeedback = this.errorText;
    } finally {
      this.sessionActionBusy = false;
    }
  }

  private async clearCurrentSessionData(): Promise<void> {
    if (this.sessionActionBusy) {
      return;
    }
    if (!this.confirmClearSession) {
      this.confirmClearSession = true;
      this.sessionActionFeedback =
        '再次点击“确认清除”会删除当前会话数据。';
      return;
    }
    this.sessionActionBusy = true;
    this.errorText = '';
    try {
      if (this.isStreaming) {
        await this.stopGeneration(false);
      }
      if (this.connectionReady && this.client !== null &&
        this.sessionId.length > 0) {
        await this.client.deleteCurrentSession();
      }
      await this.localCore?.resetSession(true);
      if (this.preferencesStore !== null) {
        await this.preferencesStore.delete('checkpoint_v1');
        await this.preferencesStore.delete('visible_messages');
        await this.preferencesStore.delete('session_id');
        await this.preferencesStore.flush();
      }
      this.sessionId = '';
      this.persistedSessionId = '';
      this.resetConversationUi();
      this.sessionActionFeedback =
        '当前会话数据已清除；已进入空白会话。';
    } catch (error) {
      this.errorText = `清除会话失败：${String(error)}`;
      this.sessionActionFeedback = this.errorText;
    } finally {
      this.confirmClearSession = false;
      this.sessionActionBusy = false;
    }
  }

  private async setLanguageMode(languageMode: string): Promise<void> {
    const nextLanguageMode =
      languageMode === 'en' ? 'en' : 'zh-CN';
    if (nextLanguageMode === this.languageMode) {
      return;
    }
    this.languageMode = nextLanguageMode;
    this.client?.setLanguageMode(this.languageMode);
    this.localCore?.setLanguageMode(this.languageMode);
    this.speech?.setLanguageMode(this.languageMode);
    this.speech?.stopSpeaking();
    this.resetConversationUi();
    await this.localCore?.resetSession(true);
    if (this.preferencesStore !== null) {
      try {
        await this.preferencesStore.put(
          'checkpoint_language_mode',
          this.languageMode
        );
        await this.preferencesStore.flush();
      } catch (_) {
      }
    }
    this.addMessage(
      'system',
      this.languageMode === 'en' ?
        'Language switched to English. The previous language-specific task was cleared so the interface, reply and voice stay in English.' :
        '已切换为中文。旧语言任务已清理，界面、回答和语音将保持中文。'
    );
  }

  private async toggleWebSearchFromHome(): Promise<void> {
    if (!this.webSearchKeyPresent) {
      this.showSettingsDrawer = true;
      this.webSearchTestStatus =
        '请先选择博查或 Tavily，并保存 Search API Key。';
      return;
    }
    await this.toggleWebSearch(!this.webSearchEnabled);
  }

  private async selectWebSearchProvider(provider: string): Promise<void> {
    if (this.localCore === null || this.webSearchTesting) {
      return;
    }
    await this.localCore.setWebSearchProvider(provider);
    this.webSearchKeyInput = '';
    this.refreshWebSearchSettings();
  }

  private async testWebSearchKey(): Promise<void> {
    if (this.localCore === null || this.webSearchTesting) {
      return;
    }
    this.webSearchTesting = true;
    this.webSearchTestStatus = '正在测试搜索接口…';
    try {
      const result = await this.localCore.testWebSearch(
        this.webSearchProvider,
        this.webSearchKeyInput
      );
      this.webSearchTestStatus = result.ok ?
        `${result.message} ${result.result_count} 条候选 · ${result.latency_ms} ms。` :
        `${result.message} 错误码：${result.code}。`;
    } catch (error) {
      this.webSearchTestStatus = `搜索测试失败：${String(error)}`;
    } finally {
      this.webSearchTesting = false;
    }
  }

  private async saveWebSearchKey(): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    try {
      if (this.webSearchProvider === 'bing') {
        await this.localCore.saveWebSearchKey('');
        this.webSearchEnabled = true;
        this.webSearchKeyPresent = true;
        this.webSearchTestStatus = 'Bing RSS 免 Key 搜索已启用。';
        this.refreshWebSearchSettings();
        return;
      }
      if (this.webSearchKeyInput.trim().length === 0) {
        return;
      }
      await this.localCore.saveWebSearchKey(this.webSearchKeyInput);
      this.webSearchKeyInput = '';
      this.webSearchKeyPresent = true;
      await this.localCore.setWebSearchEnabled(true);
      this.webSearchEnabled = true;
      this.webSearchTestStatus =
        '搜索 Key 已写入本机安全存储，联网搜索已自动开启。';
    } catch (error) {
      this.webSearchTestStatus = `搜索 Key 保存失败：${String(error)}`;
    }
  }

  private async clearWebSearchKey(): Promise<void> {
    if (this.localCore === null) {
      return;
    }
    await this.localCore.clearWebSearchKey();
    await this.localCore.setWebSearchEnabled(false);
    this.webSearchKeyInput = '';
    this.webSearchKeyPresent = false;
    this.webSearchEnabled = false;
    this.webSearchTestStatus = '搜索 Key 已清除；联网搜索会安全回退到本地资料。';
  }

  private async connectHost(preferredSessionId: string = ''): Promise<void> {
    if (this.client === null || this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.statusText = '连接中';
    try {
      this.sessionId = await this.client.connect(
        this.hostUrl,
        this.pairingCode,
        preferredSessionId.length > 0 ? preferredSessionId : this.persistedSessionId
      );
      this.persistedSessionId = this.sessionId;
      await this.persistUiState();
      this.statusText = 'Host 已连接';
    } catch (error) {
      this.statusText = '连接失败';
      this.errorText = String(error);
    } finally {
      this.busy = false;
    }
  }

  private async disconnectHost(): Promise<void> {
    this.speech?.stopSpeaking();
    await this.client?.disconnect();
    this.sessionId = '';
    this.isStreaming = false;
    this.streamingText = '';
    this.streamingStartedAt = '';
    this.sessionState = 'IDLE';
  }

  private async copyDeliveryCard(): Promise<void> {
    if (this.currentDelivery === null) {
      return;
    }
    const delivery = this.currentDelivery;
    const sourceLines: string[] = [];
    for (const source of delivery.sources) {
      sourceLines.push(source.file ?? source.title ?? '本地知识资料');
    }
    const lines: string[] = [
      delivery.title,
      `任务版本：${delivery.revision}`,
      delivery.summary,
      ''
    ];
    delivery.steps.forEach((step: string, index: number) => {
      lines.push(`${index + 1}. ${step}`);
    });
    lines.push('');
    if (sourceLines.length > 0) {
      lines.push(`来源：${sourceLines.join('；')}`);
    }
    lines.push(`边界：${delivery.truth_boundary}`);
    try {
      const data = pasteboard.createData(
        pasteboard.MIMETYPE_TEXT_PLAIN,
        lines.filter((line: string) => line.length > 0).join('\n')
      );
      await pasteboard.getSystemPasteboard().setData(data);
      this.voiceStatus = '交付卡已复制';
      this.addMessage('system', '交付卡已复制到系统剪贴板。');
    } catch (error) {
      this.errorText = `交付卡复制失败：${String(error)}`;
    }
  }

  private async sendMessage(): Promise<void> {
    const text = this.inputText.trim();
    if (text.length === 0 || !this.assistantReady()) {
      return;
    }
    if (this.isStreaming) {
      await this.stopGeneration(false);
    }
    if (this.busy) {
      return;
    }
    this.errorText = '';
    this.speech?.stopSpeaking();
    this.lastUserText = text;
    this.weatherInfo = null;
    this.placeItems = [];
    this.placeScope = '';
    this.placeBoundary = '';
    this.addMessage(
      'user',
      text,
      [],
      null,
      null,
      new Date().toISOString()
    );
    this.inputText = '';
    this.hideSoftKeyboard();
    if (this.localCoreReady && this.localCore !== null) {
      this.localCore.setLanguageMode(this.languageMode);
      await this.sendLocalMessage(text);
      return;
    }
    if (this.client === null || !this.connectionReady) {
      this.errorText = '接待员尚未就绪，消息没有发送';
      return;
    }
    this.client.setLanguageMode(this.languageMode);
    const sent = await this.client.sendUserMessage(text);
    if (!sent) {
      this.errorText = 'Host 尚未连接，消息没有发送';
    }
  }

  private sendQuickPrompt(text: string): void {
    if (!this.assistantReady()) {
      this.errorText = '手机本地核心仍在初始化，请稍等一下';
      return;
    }
    this.inputText = text;
    this.sendMessage();
  }

  private editLastQuestion(): void {
    if (this.lastUserText.length === 0 || this.busy) {
      return;
    }
    this.inputText = this.lastUserText;
    this.errorText = '';
  }

  private retryLastQuestion(): void {
    if (this.lastUserText.length === 0 || this.busy) {
      return;
    }
    this.sendQuickPrompt(this.lastUserText);
  }

  private rejectLastAnswer(): void {
    if (this.busy) {
      return;
    }
    this.sendQuickPrompt(
      '不是这个意思。请先复述你理解的任务，不要使用静态知识库，' +
      '只问我一个最必要的澄清问题。'
    );
  }

  private submitText(): void {
    if (this.inputText.trim().length === 0) {
      this.errorText = '请先输入文字，再点发送';
      return;
    }
    this.sendMessage();
  }

  private async stopGeneration(addNotice: boolean = true): Promise<void> {
    this.localTurnToken += 1;
    this.speech?.stopSpeaking();
    this.isStreaming = false;
    this.streamingText = '';
    this.streamingStartedAt = '';
    this.busy = false;
    if (this.localCore !== null && this.localCoreReady) {
      await this.localCore.cancel();
      this.sessionState = 'INTERRUPTED';
      if (addNotice) {
        this.addMessage('system', '已停止当前生成，旧回答不会继续回写。');
      }
      return;
    }
    await this.client?.interrupt();
  }

  private async resumeConversation(): Promise<void> {
    if (this.localCore !== null && this.localCoreReady) {
      const result = this.localCore.resumeResult();
      this.streamingText = result.text;
      this.applyLocalResult(result);
      return;
    }
    if (this.client === null) {
      return;
    }
    this.errorText = '';
    await this.client.resumeConversation();
  }

  private async beginVoiceInput(): Promise<void> {
    if (
      !this.assistantReady() ||
      this.listening
    ) {
      return;
    }
    if (this.isStreaming) {
      await this.stopGeneration(false);
    }
    this.errorText = '';
    this.inputText = '';
    this.hideSoftKeyboard();
    const context = getContext(this) as common.UIAbilityContext;
    await this.speech?.startListening(context);
  }

  private finishVoiceInput(): void {
    this.speech?.finishListening();
  }

  private handleAudioInterruption(): void {
    this.isStreaming = false;
    this.streamingText = '';
    this.streamingStartedAt = '';
    this.generationId = '';
    this.voiceStatus = '系统音频抢占，已停止播报和生成；请确认后继续';
    this.addMessage('system', '系统音频抢占，已停止当前播报和生成。恢复不会自动继续。');
    if (this.localCoreReady && this.localCore !== null) {
      this.localCore.cancel();
    } else {
      this.client?.interrupt();
    }
  }

  private async toggleLiveLocation(enabled: boolean): Promise<void> {
    if (!enabled) {
      this.resumeLocationOnNextShow = false;
      this.stopLiveLocation();
      return;
    }
    if (this.liveLocationStarting || this.liveLocationEnabled) {
      return;
    }
    this.liveLocationStarting = true;
    this.liveLocationEnabled = true;
    this.errorText = '';
    this.locationText = this.amapSdkKey.length > 0 && this.amapPrivacyAgreed
      ? '正在启用高德定位…'
      : '正在开启系统定位…';
    this.locationDetailText = '';
    try {
      if (this.liveLocation === null) {
        this.liveLocation = new LiveLocationService();
      }
      const context = getContext(this) as common.UIAbilityContext;
      const started = await this.liveLocation.start(context, {
        onLocation: (location: NativeLocation) => {
          this.handleLiveLocation(location);
        },
        onStatus: (text: string) => {
          this.locationDetailText = text;
        },
        onError: (text: string) => {
          this.errorText = text;
        }
      }, this.client, this.amapPrivacyAgreed ? this.amapSdkKey : '');
      this.liveLocationEnabled = started;
      this.lastSentLocationAt = 0;
      this.lastSentDisplayAddress = '';
      this.lastSentAddressLevel = '';
    } catch (error) {
      this.liveLocationEnabled = false;
      this.locationText = '实时定位开启失败';
      this.errorText = String(error);
    } finally {
      this.liveLocationStarting = false;
    }
  }

  private stopLiveLocation(): void {
    this.liveLocation?.stop();
    this.localCore?.clearLocation();
    this.liveLocationEnabled = false;
    this.liveLocationStarting = false;
    this.lastSentDisplayAddress = '';
    this.lastSentAddressLevel = '';
    this.locationStartedForMap = false;
    this.locationText = '实时定位已停止';
    this.locationDetailText = '';
  }

  private handleLiveLocation(location: NativeLocation): void {
    if (!this.liveLocationEnabled) {
      return;
    }
    if (location.displayAddress.length > 0) {
      this.locationText = privacySafeLocationText(
        location.displayAddress,
        location.address
      );
    } else {
      this.locationText = '实时位置已更新，地址正在解析';
    }
    this.locationDetailText =
      `精度约 ${Math.round(location.accuracy)} 米 · 实时更新 · ` +
      `${location.addressSource.length > 0 ? location.addressSource : '系统定位'}`;
    this.currentLatitude = location.latitude;
    this.currentLongitude = location.longitude;
    this.currentAccuracy = location.accuracy;
    this.localCore?.setLocation(this.toContextLocation(location));
    this.sendLiveLocationIfDue(location);
  }

  private openAmapPanel(): void {
    this.confirmClearSession = false;
    this.showSettingsDrawer = false;
    this.showAmapPanel = true;
  }

  private async sendLiveLocationIfDue(location: NativeLocation): Promise<void> {
    this.localCore?.setLocation(this.toContextLocation(location));
    if (!this.connectionReady || this.client === null) {
      return;
    }
    const now = Date.now();
    const moved = this.lastSentLocationAt === 0 ||
      this.distanceMeters(
        this.lastSentLatitude,
        this.lastSentLongitude,
        location.latitude,
        location.longitude
      ) >= 20;
    const displayAddress = location.displayAddress.trim();
    const addressLevel = this.addressLevelCode(location);
    const addressChanged =
      displayAddress.length > 0 &&
      (
        displayAddress !== this.lastSentDisplayAddress ||
        addressLevel !== this.lastSentAddressLevel
      );
    if (
      now - this.lastSentLocationAt < 15000 &&
      !moved &&
      !addressChanged
    ) {
      return;
    }
    const sent = await this.client.sendContextLocation(
      this.toContextLocation(location)
    );
    if (!sent) {
      return;
    }
    this.lastSentLatitude = location.latitude;
    this.lastSentLongitude = location.longitude;
    this.lastSentLocationAt = now;
    this.lastSentDisplayAddress = displayAddress;
    this.lastSentAddressLevel = addressLevel;
  }

  private toContextLocation(location: NativeLocation): ContextLocation {
    return {
      latitude: location.latitude,
      longitude: location.longitude,
      accuracy_m: location.accuracy,
      captured_at: location.capturedAt,
      source: 'gps',
      is_mock: false,
      display_address: location.displayAddress,
      address_source: location.addressSource,
      address_level: this.addressLevelCode(location)
    };
  }

  private distanceMeters(
    latitude1: number,
    longitude1: number,
    latitude2: number,
    longitude2: number
  ): number {
    const earthRadius = 6371000;
    const toRadians = Math.PI / 180;
    const latitudeDelta = (latitude2 - latitude1) * toRadians;
    const longitudeDelta = (longitude2 - longitude1) * toRadians;
    const firstLatitude = latitude1 * toRadians;
    const secondLatitude = latitude2 * toRadians;
    const haversine =
      Math.sin(latitudeDelta / 2) * Math.sin(latitudeDelta / 2) +
      Math.cos(firstLatitude) * Math.cos(secondLatitude) *
      Math.sin(longitudeDelta / 2) * Math.sin(longitudeDelta / 2);
    return earthRadius * 2 * Math.atan2(Math.sqrt(haversine), Math.sqrt(1 - haversine));
  }

  private hideSoftKeyboard(): void {
    this.getUIContext().getFocusController().clearFocus();
  }

  private async locateAndSend(): Promise<void> {
    if (
      !this.assistantReady() ||
      this.locating
    ) {
      return;
    }
    this.locating = true;
    this.errorText = '';
    this.locationText = '正在获取位置并解析中文地址…';
    this.locationDetailText = '';
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const location: NativeLocation =
        await LocationService.getCurrent(context, this.client);
      this.currentLatitude = location.latitude;
      this.currentLongitude = location.longitude;
      this.currentAccuracy = location.accuracy;
      this.localCore?.setLocation(this.toContextLocation(location));
      if (this.client !== null && this.connectionReady) {
        await this.client.sendContextLocation(
          this.toContextLocation(location)
        );
      }
      const coordinates =
        `约 ${location.latitude.toFixed(2)}, ${location.longitude.toFixed(2)} · ` +
        `精度约 ${Math.round(location.accuracy)} 米` +
        `${location.displayAddress.length > 0 ? ` · ${this.addressPrecision(location)}` : ''}` +
        `${location.addressSource.length > 0 ? ` · ${location.addressSource}` : ''} · 前台单次获取`;
      if (location.displayAddress.length > 0) {
        this.locationText = privacySafeLocationText(
          location.displayAddress,
          location.address
        );
        this.locationDetailText = `${coordinates} · 精确地址已隐藏，可打开地图查看`;
      } else {
        this.locationText = '位置已获取，但系统未能解析成可读地址';
        this.locationDetailText = `${coordinates} · ${location.addressError}`;
      }
    } catch (error) {
      this.locationText = '定位没有完成';
      this.locationDetailText = '';
      this.errorText = String(error);
    } finally {
      this.locating = false;
    }
  }

  private addressPrecision(location: NativeLocation): string {
    if (location.address?.roadName) {
      return '地址级别：道路附近';
    }
    if (location.address?.premises) {
      return '地址级别：小区或附近地点';
    }
    if (location.address?.placeName) {
      return '地址级别：附近地点';
    }
    return '地址级别：行政区';
  }

  private addressLevelCode(location: NativeLocation): string {
    if (location.address?.roadName) {
      return 'road';
    }
    if (location.address?.premises) {
      return 'premises';
    }
    if (location.address?.placeName) {
      return 'place';
    }
    return 'admin';
  }

  private applyPlan(plan: RoutePlan): void {
    this.routeTitle = plan.title;
    this.routeMinutes = plan.estimated_total_minutes;
    this.routeStopsText = plan.stops
      .map((stop) => `${stop.name} · ${stop.duration_minutes} 分钟\n${stop.note}`)
      .join('\n\n');
    this.routeBoundary = plan.truth_boundary;
  }

  private applyAction(action: ActionInfo): void {
    this.pendingActionId = action.action_id;
    this.actionLabel = action.action;
    this.actionPreview = action.preview;
    this.actionAdapter = action.adapter;
  }

  private clearAction(): void {
    this.pendingActionId = '';
    this.actionLabel = '';
    this.actionPreview = '';
    this.actionAdapter = '';
  }

  private async confirmAction(): Promise<void> {
    if (this.pendingActionId.length === 0 || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    try {
    if (this.localCore !== null && this.localCoreReady) {
      const receipt = await this.localCore.confirmAction();
      if (receipt !== null) {
        this.applyLocalReceipt(receipt);
        this.currentAudit = this.localCore.getLastAuditSummary();
        this.sessionState = 'COMPLETE';
        if (
          receipt.external_links !== undefined &&
          receipt.external_links.length > 0
        ) {
          await this.openExternal(receipt.external_links[0].url);
        }
      } else {
        this.clearAction();
        this.sessionState = 'IDLE';
        this.errorText = '动作已处理或已失效，界面状态已刷新。';
      }
      return;
    }
    if (this.localCore === null || !this.localCoreReady) {
      this.errorText = '审计核心未就绪，外部动作保持关闭。';
      return;
    }
    } finally {
      this.actionBusy = false;
    }
  }

  private async cancelAction(): Promise<void> {
    if (this.pendingActionId.length === 0 || this.actionBusy) {
      return;
    }
    this.actionBusy = true;
    try {
    if (this.localCore !== null && this.localCoreReady) {
      const receipt = await this.localCore.cancelAction();
      if (receipt !== null) {
        this.applyLocalReceipt(receipt);
        this.currentAudit = this.localCore.getLastAuditSummary();
        this.sessionState = 'CANCELLED';
      } else {
        this.clearAction();
        this.sessionState = 'IDLE';
        this.errorText = '动作已处理或已失效，界面状态已刷新。';
      }
      return;
    }
    if (this.client === null) {
      return;
    }
    await this.client.cancelAction(this.pendingActionId);
    } finally {
      this.actionBusy = false;
    }
  }

  private applyLocalReceipt(receipt: LocalReceipt): void {
    this.receiptStatus = receipt.status;
    this.receiptMessage = receipt.message;
    this.receiptAdapter = receipt.adapter ?? '';
    this.receiptLinks = receipt.external_links ?? [];
    this.clearAction();
  }

  private async openExternal(url: string): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const options: OpenLinkOptions = { appLinkingOnly: false };
      await context.openLink(url, options);
    } catch (error) {
      this.errorText = `无法打开外部入口：${String(error)}`;
    }
  }

  private knowledgeImageResource(assetId: string): Resource {
    if (assetId === 'knowledge_yellow_crane') {
      return $r('app.media.knowledge_yellow_crane');
    }
    if (assetId === 'knowledge_east_lake') {
      return $r('app.media.knowledge_east_lake');
    }
    if (assetId === 'knowledge_hubei_museum') {
      return $r('app.media.knowledge_hubei_museum');
    }
    if (assetId === 'knowledge_jianghan_customs') {
      return $r('app.media.knowledge_jianghan_customs');
    }
    if (assetId === 'knowledge_yangtze_bridges') {
      return $r('app.media.knowledge_yangtze_bridges');
    }
    if (assetId === 'knowledge_community_zhiminli') {
      return $r('app.media.knowledge_community_zhiminli');
    }
    if (assetId === 'knowledge_community_building') {
      return $r('app.media.knowledge_community_building');
    }
    return $r('app.media.wuhan_hero_scene');
  }

  private applyServiceResult(service: CityServiceResult): void {
    if (service.kind === 'weather') {
      this.weatherInfo = service as WeatherInfo;
      this.placeItems = [];
      this.placeScope = '';
      this.placeBoundary = '';
    } else if (service.kind === 'places') {
      this.placeItems = service.items ?? [];
      this.placeScope = service.scope ?? '';
      this.placeBoundary = service.truth_boundary ?? '';
      this.weatherInfo = null;
    }
  }

  private isRailPlaceList(): boolean {
    return this.placeItems.length > 0 &&
      this.placeItems[0].category === '高铁/火车';
  }

  private railQueryLink(): string {
    if (this.currentDelivery === null) {
      return '';
    }
    for (const source of this.currentDelivery.sources) {
      if (source.kind === 'web' &&
        source.site_name === '中国铁路12306' &&
        source.url !== undefined &&
        source.url.startsWith('https://kyfw.12306.cn/')) {
        return source.url;
      }
    }
    return '';
  }

  private journeyDistanceLabel(distanceM: number): string {
    if (distanceM < 0) {
      return '距离未知';
    }
    if (distanceM < 1000) {
      return `约 ${Math.round(distanceM)} 米`;
    }
    return `约 ${(distanceM / 1000).toFixed(1)} 公里`;
  }

  private selectedJourneyHotelName(journey: JourneyInfo): string {
    if (
      journey.selected_hotel_index < 0 ||
      journey.selected_hotel_index >= journey.hotels.length
    ) {
      return '';
    }
    return journey.hotels[journey.selected_hotel_index].name;
  }

  private journeyRenderKey(journey: JourneyInfo): string {
    const foodIds = journey.foods.map((food: JourneyPlaceInfo): string =>
      food.id
    ).join(',');
    return `${journey.selected_hotel_index}|${journey.transport_code}|` +
      `${journey.arrival_hub}|${foodIds}`;
  }

  @Builder
  private journeyBlock(journey: JourneyInfo): void {
    Column({ space: 9 }) {
      Column({ space: 3 }) {
        Text(this.tr('高铁'))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1F66B5')
        Text(this.trDynamic(journey.transport_summary))
          .fontSize(12)
          .lineHeight(17)
          .fontColor('#283E55')
        Text(this.trDynamic(`到达枢纽：${journey.arrival_hub}`))
          .fontSize(10)
          .fontColor('#617285')
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(9)
      .backgroundColor('#EFF6FF')
      .borderRadius(12)

      Text(this.tr('到达站附近酒店'))
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#6F7F91')
      if (journey.hotels.length === 0) {
        Text(this.trDynamic(
          '高德暂未返回酒店候选，可打开官方查询入口继续核验。'
        ))
          .fontSize(10)
          .fontColor('#617285')
      } else {
        ForEach(journey.hotels, (hotel: JourneyPlaceInfo, index: number) => {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              Text(this.trDynamic(`${index + 1}. ${hotel.name}`))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#24384E')
                .layoutWeight(1)
              if (index === journey.selected_hotel_index) {
                Text(this.tr('当前用于找餐饮'))
                  .fontSize(9)
                  .fontColor('#1F66B5')
              }
            }
            .width('100%')
            Text(this.trDynamic(
              `${hotel.category} · ${hotel.address} · ` +
                this.journeyDistanceLabel(hotel.distance_m)
            ))
              .fontSize(10)
              .lineHeight(14)
              .fontColor('#617285')
            Row({ space: 7 }) {
              Button(this.tr('地图'))
                .height(30)
                .fontSize(10)
                .fontColor('#1F66B5')
                .backgroundColor('#E9F3FF')
                .onClick(() => {
                  this.openExternal(hotel.map_url);
                })
              Button(this.tr('这附近吃什么'))
                .height(30)
                .fontSize(10)
                .fontColor('#FFFFFF')
                .backgroundColor('#1F66B5')
                .onClick(() => {
                  this.sendQuickPrompt(
                    `第${index + 1}家酒店附近有什么特色美食`
                  );
                })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(9)
          .backgroundColor('#FFFFFF')
          .borderRadius(12)
          .border({ width: 1, color: '#E8EDF3' })
        }, (hotel: JourneyPlaceInfo) => hotel.id)
      }

      Text(this.tr('酒店周边特色餐饮'))
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#6F7F91')
      if (this.selectedJourneyHotelName(journey).length > 0) {
        Text(this.trDynamic(
          `以“${this.selectedJourneyHotelName(journey)}”为中心，` +
            `搜索 ${journey.food_radius_m} 米内餐饮`
        ))
          .fontSize(10)
          .fontColor('#617285')
      }
      if (journey.foods.length === 0) {
        Text(this.trDynamic(
          '高德暂未返回餐饮候选，可打开官方查询入口继续核验。'
        ))
          .fontSize(10)
          .fontColor('#617285')
      } else {
        ForEach(journey.foods, (food: JourneyPlaceInfo) => {
          Column({ space: 4 }) {
            Row({ space: 6 }) {
              Text(this.trDynamic(food.name))
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#24384E')
                .layoutWeight(1)
              Text(this.trDynamic(this.journeyDistanceLabel(food.distance_m)))
                .fontSize(9)
                .fontColor('#1F66B5')
            }
            .width('100%')
            Text(this.trDynamic(`${food.category} · ${food.address}`))
              .fontSize(10)
              .lineHeight(14)
              .fontColor('#617285')
            Button(this.tr('地图'))
              .height(29)
              .fontSize(10)
              .fontColor('#1F66B5')
              .backgroundColor('#E9F3FF')
              .onClick(() => {
                this.openExternal(food.map_url);
              })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(9)
          .backgroundColor('#FFFBF5')
          .borderRadius(12)
          .border({ width: 1, color: '#F1E4D4' })
        }, (food: JourneyPlaceInfo) => food.id)
      }
      Row({ space: 7 }) {
        Button(this.tr('打开高德看酒店'))
          .layoutWeight(1)
          .height(34)
          .fontSize(10)
          .fontColor('#1F66B5')
          .backgroundColor('#E9F3FF')
          .onClick(() => {
            this.openExternal(journey.hotel_search_url);
          })
        Button(this.tr('打开高德看餐饮'))
          .layoutWeight(1)
          .height(34)
          .fontSize(10)
          .fontColor('#FFFFFF')
          .backgroundColor('#1F66B5')
          .onClick(() => {
            this.openExternal(journey.food_search_url);
          })
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(10)
    .backgroundColor('#F8FBFF')
    .borderRadius(14)
    .border({ width: 1, color: '#DCEAF8' })
  }

  private finishStreaming(
    media: KnowledgeMedia[] = [],
    affect: AffectSignal | null = null,
    process: ExecutionProcess | null = null
  ): void {
    if (this.streamingText.trim().length > 0) {
      this.addMessage(
        'assistant',
        this.streamingText,
        media,
        affect,
        process,
        this.streamingStartedAt.length > 0 ?
          this.streamingStartedAt : new Date().toISOString()
      );
    }
    this.streamingText = '';
    this.isStreaming = false;
    this.generationId = '';
    this.streamingStartedAt = '';
  }

  private handleServerEvent(event: ServerEvent): void {
    if (event.state) {
      this.sessionState = event.state;
    }
    const payload: ServerPayload = event.payload ?? {};
    if (typeof payload.language_mode === 'string') {
      this.languageMode = payload.language_mode === 'en' ? 'en' : 'zh-CN';
      this.client?.setLanguageMode(this.languageMode);
      this.localCore?.setLanguageMode(this.languageMode);
      this.speech?.setLanguageMode(this.languageMode);
    } else if (payload.bilingual_enabled === true) {
      this.languageMode = 'en';
      this.client?.setLanguageMode('en');
      this.localCore?.setLanguageMode('en');
      this.speech?.setLanguageMode('en');
    }
    if (event.type === 'assistant_started') {
      this.streamingStartedAt =
        event.occurred_at ?? new Date().toISOString();
      this.streamingText = '';
      this.streamingRawText = '';
      this.isStreaming = true;
      this.generationId = payload.generation_id ?? '';
      this.modelName = displayProviderName(payload.provider ?? '', false);
    } else if (event.type === 'assistant_delta') {
      if (this.generationId === '' || payload.generation_id === this.generationId) {
        if (this.streamingStartedAt.length === 0) {
          this.streamingStartedAt =
            event.occurred_at ?? new Date().toISOString();
        }
        this.streamingRawText += payload.delta ?? '';
        this.streamingText =
          normalizeAssistantDisplayText(this.streamingRawText);
      }
    } else if (event.type === 'assistant_completed') {
      this.isStreaming = false;
    } else if (event.type === 'assistant_message') {
      const displayText = payload.display_text ?? payload.text;
      if (this.streamingStartedAt.length === 0) {
        this.streamingStartedAt =
          event.occurred_at ?? new Date().toISOString();
      }
      if (displayText !== undefined) {
        this.streamingText = displayText;
      }
      if (payload.generation?.provider) {
        this.modelName = displayProviderName(
          payload.generation.provider,
          Boolean(payload.generation.degraded)
        );
      }
      if (payload.service) {
        this.applyServiceResult(payload.service);
      }
      if (payload.task) {
        this.currentTask = payload.task;
      }
      const plainGeneral = shouldHideDeliveryChrome(
        payload.delivery ?? null,
        payload.task?.status ?? ''
      );
      if (payload.delivery) {
        this.currentDelivery = plainGeneral ? null : payload.delivery;
        this.currentJourney = !plainGeneral ?
          (payload.delivery.journey ?? null) : null;
        this.showDeliveryDetails = false;
      }
      if (plainGeneral) {
        this.currentAudit = null;
      }
      this.finishStreaming(
        plainGeneral ? [] : payload.media ?? [],
        plainGeneral ? null : payload.affect ?? null,
        plainGeneral ? null : payload.process ?? null
      );
      if (payload.speech_text !== undefined) {
        const speechText = compactSpeechText(
          payload.speech_text,
          this.languageMode === 'en' ? 120 : 72,
          this.languageMode
        );
        this.lastSpeechText = speechText;
        if (this.voiceReplyEnabled && speechText.length > 0) {
          const baseUrl = this.hostUrl.trim().replace(/\/+$/, '');
          if (this.languageMode === 'en') {
            this.speech?.speak(speechText);
          } else {
            this.speech?.speakRemote(
              `${baseUrl}/tts?text=${encodeURIComponent(speechText)}`,
              speechText
            );
          }
        }
      }
    } else if (event.type === 'assistant_cancelled') {
      this.speech?.stopSpeaking();
      this.isStreaming = false;
      this.streamingText = '';
      this.generationId = '';
      this.streamingStartedAt = '';
      const cancelledAffect = payload.affect;
      const affectPrefix = cancelledAffect !== undefined
        ? `${cancelledAffect.emoji} ${cancelledAffect.label} · `
        : '';
      this.addMessage(
        'system',
        `${affectPrefix}已停止当前生成，旧回答不会继续回写。`
      );
    } else if (event.type === 'session_state') {
      if (
        this.messages.length === 0 &&
        payload.conversation_history &&
        payload.conversation_history.length > 0
      ) {
        this.messages = payload.conversation_history.map(
          (item: ConversationHistoryItem, index: number) => {
            return new ChatItem(
              index + 1,
              item.role,
              item.text,
              [],
              null,
              null,
              item.created_at ?? new Date().toISOString()
            );
          }
        );
        this.nextMessageId = this.messages.length + 1;
        this.persistUiState();
      }
      if (payload.restored_notice) {
        this.locationText = '会话已恢复，请重新获取当前位置';
        this.locationDetailText = 'Host 重启后不会复用旧位置';
        this.addMessage('system', payload.restored_notice);
      }
      if (payload.last_plan) {
        this.applyPlan(payload.last_plan);
      }
      if (payload.pending_action) {
        this.applyAction(payload.pending_action);
      }
      if (payload.task) {
        this.currentTask = payload.task;
        if (payload.task.delivery) {
          const plainGeneral = shouldHideDeliveryChrome(
            payload.task.delivery,
            payload.task.status
          );
          this.currentDelivery = plainGeneral ? null : payload.task.delivery;
          this.currentJourney = !plainGeneral &&
            payload.task.delivery.journey !== undefined ?
            payload.task.delivery.journey : null;
          this.showDeliveryDetails = false;
          if (plainGeneral) {
            this.currentAudit = null;
          }
        }
      }
      if (payload.message) {
        this.addMessage('system', payload.message);
      }
    } else if (event.type === 'plan_candidate' && payload.plan) {
      this.applyPlan(payload.plan);
    } else if (event.type === 'action_proposal' && payload.action) {
      this.applyAction(payload.action);
    } else if (event.type === 'receipt' && payload.receipt) {
      const receipt: ActionReceipt = payload.receipt;
      this.receiptStatus = receipt.status;
      this.receiptMessage = receipt.message;
      this.receiptAdapter = receipt.adapter ?? '';
      this.receiptLinks = receipt.external_links ?? [];
      this.clearAction();
    } else if (event.type === 'error') {
      if (shouldClearPendingActionOnError(`${payload.code ?? ''}`)) {
        this.clearAction();
        this.actionBusy = false;
      }
      this.errorText = payload.message ?? payload.code ?? 'Host 返回错误';
    }
  }

  @Builder
  private locationDock(): void {
    Row({ space: 10 }) {
      Text(this.tr('位'))
        .width(34)
        .height(34)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor('#1F66B5')
        .textAlign(TextAlign.Center)
        .backgroundColor('#E9F3FF')
        .borderRadius(17)
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          Text(this.tr('随行定位'))
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#15263A')
          Text(
            this.liveLocationEnabled ?
              this.tr('高德优先') : this.tr('未开启')
          )
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.liveLocationEnabled ? '#2B9167' : '#617285')
        }
        Text(this.trDynamic(this.locationText))
          .fontSize(11)
          .fontColor('#53667B')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button(this.tr('地图'))
        .width(58)
        .height(32)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1F66B5')
        .backgroundColor('#EAF4FF')
        .borderRadius(13)
        .onClick(() => {
          this.openAmapPanel();
        })
      Toggle({ type: ToggleType.Switch, isOn: this.liveLocationEnabled })
        .enabled(!this.liveLocationStarting)
        .selectedColor('#1F66B5')
        .onChange((value: boolean) => {
          this.toggleLiveLocation(value);
        })
    }
    .width('100%')
    .padding({ left: 11, right: 8, top: 8, bottom: 8 })
    .backgroundColor('#FFFFFF')
    .borderRadius(17)
    .border({ width: 1, color: '#E3ECF6' })
  }

  @Builder
  private webSearchDock(): void {
    Column({ space: 5 }) {
      Row() {
        Text(this.trDynamic(
          !this.webSearchKeyPresent ?
            '联网搜索 · 未配置' :
            (this.webSearchEnabled ? '联网搜索 · 已开启' : '联网搜索 · 已关闭')
        ))
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor('#15263A')
        Blank()
        Button(this.tr(
          !this.webSearchKeyPresent ?
            '配置' : (this.webSearchEnabled ? '关闭搜索' : '开启搜索')
        ))
          .width(56)
          .height(30)
          .fontSize(10)
          .padding(0)
          .fontColor(
            this.webSearchEnabled && this.webSearchKeyPresent ?
              '#FFFFFF' : '#1F66B5'
          )
          .backgroundColor(
            this.webSearchEnabled && this.webSearchKeyPresent ?
              '#1F66B5' : '#E9F3FF'
          )
          .onClick(() => {
            this.toggleWebSearchFromHome();
          })
      }
      .width('100%')
      Text(this.tr(
        !this.webSearchKeyPresent ?
          '未配置 Search Key' :
          (this.webSearchEnabled ? '实时与新知问题自动检索' : '当前仅用本地资料')
      ))
        .fontSize(10)
        .fontColor('#6F8195')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 10, right: 8, top: 8, bottom: 8 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#E3ECF6' })
  }

  @Builder
  private capabilityStatusRow(
    title: string,
    value: string,
    statusCode: string
  ): void {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#263D54')
        Text(value)
          .fontSize(10)
          .fontColor('#617285')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.capabilityText(
        statusCode === 'ready' ? '可用' :
          (statusCode === 'conditional' ? '条件可用' : '未启用'),
        statusCode === 'ready' ? 'Ready' :
          (statusCode === 'conditional' ? 'Conditional' : 'Off')
      ))
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(
          statusCode === 'ready' ? '#226B4F' :
            (statusCode === 'conditional' ? '#8A5A22' : '#9A4C43')
        )
        .padding({ left: 8, right: 8, top: 5, bottom: 5 })
        .backgroundColor(
          statusCode === 'ready' ? '#EAF7F1' :
            (statusCode === 'conditional' ? '#FFF3E5' : '#FFEFED')
        )
        .borderRadius(10)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .border({ width: { bottom: 1 }, color: '#EDF2F3' })
  }

  @Builder
  private capabilityQuickAction(
    titleZh: string,
    titleEn: string,
    promptZh: string,
    promptEn: string
  ): void {
    Button(this.capabilityText(titleZh, titleEn))
      .height(44)
      .layoutWeight(1)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor('#174F8C')
      .backgroundColor('#F1F7FF')
      .border({ width: 1, color: '#D8E7F6' })
      .borderRadius(13)
      .onClick(() => {
        this.useCapabilityPrompt(promptZh, promptEn);
      })
  }

  @Builder
  private capabilityStage(
    index: string,
    title: string,
    detail: string,
    statusCode: string
  ): void {
    Row({ space: 12 }) {
      Text(index)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#1F66B5')
        .width(28)
      Column({ space: 3 }) {
        Text(title)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#15263A')
        Text(detail)
          .fontSize(11)
          .lineHeight(17)
          .fontColor('#5F7084')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.capabilityText(
        statusCode === 'ready' ? '可用' :
          (statusCode === 'conditional' ? '条件可用' : '未启用'),
        statusCode === 'ready' ? 'Ready' :
          (statusCode === 'conditional' ? 'Conditional' : 'Off')
      ))
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(
          statusCode === 'ready' ? '#226B4F' :
            (statusCode === 'conditional' ? '#8A5A22' : '#9A4C43')
        )
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .border({ width: { bottom: 1 }, color: '#EEF2F5' })
  }

  @Builder
  private capabilityInventoryRow(
    titleZh: string,
    titleEn: string,
    statusCode: string
  ): void {
    Row({ space: 8 }) {
      Text(this.capabilityText(titleZh, titleEn))
        .fontSize(11)
        .lineHeight(17)
        .fontWeight(FontWeight.Medium)
        .fontColor('#294158')
        .layoutWeight(1)
      Text(this.capabilityText(
        statusCode === 'ready' ? '可用' :
          (statusCode === 'conditional' ? '条件可用' : '未启用'),
        statusCode === 'ready' ? 'Ready' :
          (statusCode === 'conditional' ? 'Conditional' : 'Off')
      ))
        .fontSize(9)
        .fontWeight(FontWeight.Bold)
        .fontColor(
          statusCode === 'ready' ? '#226B4F' :
            (statusCode === 'conditional' ? '#8A5A22' : '#9A4C43')
        )
        .padding({ left: 7, right: 7, top: 4, bottom: 4 })
        .backgroundColor(
          statusCode === 'ready' ? '#EAF7F1' :
            (statusCode === 'conditional' ? '#FFF3E5' : '#FFEFED')
        )
        .borderRadius(9)
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .border({ width: { bottom: 1 }, color: '#EEF2F5' })
  }

  @Builder
  private capabilityPanel(): void {
    Stack() {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#330B1823')
        .onClick(() => {
          this.showCapabilityPanel = false;
        })

      Row() {
        Blank()
        Column() {
          Row() {
            Column({ space: 3 }) {
              Text(this.capabilityText('能力与技术链', 'Capabilities & stack'))
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor('#15263A')
              Text(this.capabilityText(
                '只展示已实现的用户能力与真实运行边界',
                'Implemented user capabilities and operating boundaries'
              ))
                .fontSize(11)
                .fontColor('#617285')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button(this.tr('关闭'))
              .height(44)
              .fontSize(12)
              .fontColor('#41566D')
              .backgroundColor('#EEF3F7')
              .borderRadius(14)
              .onClick(() => {
                this.showCapabilityPanel = false;
              })
          }
          .width('100%')

          Scroll() {
            Column({ space: 14 }) {
              Column({ space: 8 }) {
                Text(this.capabilityText(
                  '从理解到交付，能力在同一条任务链上工作',
                  'Capabilities work on one continuous task chain'
                ))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.capabilityText(
                  '理解  →  判断  →  规划  →  动作确认  →  审计  →  交付',
                  'Understand  →  decide  →  plan  →  confirm  →  audit  →  deliver'
                ))
                  .fontSize(13)
                  .lineHeight(21)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#174F8C')
                Text(this.capabilityText(
                  '能力清单除特别标注外均同时存在于手机和 Windows；单端能力会直接注明。',
                  'Unless marked otherwise, capabilities exist on both phone and Windows. Platform-only items are labelled.'
                ))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#617285')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#EAF4FF')
              .borderRadius(18)

              Column({ space: 4 }) {
                Text(this.capabilityText('实时能力状态', 'Live capability status'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                this.capabilityStatusRow(
                  this.capabilityText('本地任务内核', 'On-device task core'),
                  this.localCoreSummary(),
                  this.localCoreReady ? 'ready' : 'conditional'
                )
                this.capabilityStatusRow(
                  this.capabilityText('当前时间', 'Current time'),
                  this.currentTimeContextText,
                  this.currentTimeContextText === '等待首轮对话采集' ?
                    'conditional' : 'ready'
                )
                this.capabilityStatusRow(
                  this.capabilityText('模型适配器', 'Model adapter'),
                  this.providerCapabilityValue(),
                  this.assistantReady() ? 'ready' : 'conditional'
                )
                this.capabilityStatusRow(
                  this.capabilityText('联网搜索', 'Web search'),
                  this.searchCapabilityValue(),
                  this.webSearchEnabled ? 'ready' : 'conditional'
                )
                this.capabilityStatusRow(
                  this.capabilityText('高德地图', 'AMap'),
                  this.mapCapabilityValue(),
                  this.amapSdkKey.length > 0 && this.amapPrivacyAgreed ?
                    'ready' : 'conditional'
                )
                this.capabilityStatusRow(
                  this.capabilityText('前台随行定位', 'Foreground location'),
                  this.locationCapabilityValue(),
                  this.liveLocationEnabled ? 'ready' : 'conditional'
                )
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 10 }) {
                Text(this.capabilityText('现在就能试', 'Try it now'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Row({ space: 8 }) {
                  this.capabilityQuickAction(
                    '武汉讲解',
                    'Wuhan guide',
                    '请先用三句话介绍武汉，再给一张能核验的官方图片。',
                    'Introduce Wuhan in three sentences, then show one verifiable official image.'
                  )
                  this.capabilityQuickAction(
                    '社区与赛事',
                    'SPU & SAIG',
                    '请说明数命 SPU 社区和 SAIG 比赛的关系。',
                    'Explain the relationship between the Shuming SPU community and the SAIG challenge.'
                  )
                }
                .width('100%')
                Row({ space: 8 }) {
                  this.capabilityQuickAction(
                    '动态路线',
                    'Dynamic route',
                    '我只有90分钟，从江岸智民里出发，走老汉口，中途想吃点东西。',
                    'I have 90 minutes. Start from Zhiminli in Jiang an, walk through old Hankou and stop for food.'
                  )
                  this.capabilityQuickAction(
                    '天气重排',
                    'Weather replan',
                    '武汉现在天气怎么样？如果下雨，帮我把路线改成少淋雨、少走路的版本。',
                    'What is the weather in Wuhan now? If it rains, replan for less walking and less exposure.'
                  )
                }
                .width('100%')
                Text(this.capabilityText(
                  '示例任务会直接进入同一条理解、判断、执行和交付链。',
                  'Demo tasks enter the same understand, judge, act and deliver chain.'
                ))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#617285')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#F8FBFF')
              .borderRadius(18)
              .border({ width: 1, color: '#DCE8F5' })

              Column({ space: 8 }) {
                Text(this.capabilityText('城市接待能力', 'City reception'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.capabilityText(
                  '武汉讲解与知识图 · 国内网络补图 · 数命 SPU · SAIG 赛题 · 90 分钟/全天路线 · 约束重排 · 天气关怀 · 餐饮/咖啡/逛街 · 周边 POI · 酒店/高铁/航班公开候选',
                  'Wuhan guide and knowledge images · domestic web images · Shuming SPU · SAIG · short/full-day routes · constraint replanning · weather-aware care · dining/coffee/shopping · nearby POIs · public hotel/train/flight candidates'
                ))
                  .fontSize(12)
                  .lineHeight(20)
                  .fontColor('#53667B')
                this.capabilityInventoryRow('武汉讲解', 'Wuhan guide', 'ready')
                this.capabilityInventoryRow('数命 SPU 社区', 'Shuming SPU community', 'ready')
                this.capabilityInventoryRow('SAIG 与 SPU 知识', 'SAIG and SPU knowledge', 'ready')
                this.capabilityInventoryRow('短时与全天路线', 'Short and full-day routes', 'ready')
                this.capabilityInventoryRow('动态重规划', 'Dynamic replanning', 'ready')
                this.capabilityInventoryRow('天气与场景关怀', 'Weather and contextual care', 'conditional')
                this.capabilityInventoryRow('餐饮、逛街与周边 POI', 'Dining, shopping and nearby POIs', 'ready')
                this.capabilityInventoryRow('酒店、火车与航班候选', 'Hotel, train and flight candidates', 'conditional')
                this.capabilityInventoryRow('知识图片与联网补图', 'Knowledge and web images', 'conditional')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 8 }) {
                Text(this.capabilityText('对话与现场', 'Conversation & context'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.capabilityText(
                  '文字输入 · 中文语音输入 · 详细正文与短口播 · 停止播报/生成 · 上下文记忆 · App 重启恢复 · 中文/English · 前台随行定位 · 页面离开即停止音频与定位',
                  'Text input · Chinese voice input · detailed text + short speech · stop speech/generation · context memory · restart recovery · Chinese/English · foreground live location · audio and location stop when leaving the page'
                ))
                  .fontSize(12)
                  .lineHeight(20)
                  .fontColor('#53667B')
                this.capabilityInventoryRow('详细正文与短口播', 'Detailed text and short speech', 'ready')
                this.capabilityInventoryRow('停止播报与停止生成', 'Stop speech and generation', 'ready')
                this.capabilityInventoryRow('中文语音输入', 'Chinese voice input', 'conditional')
                this.capabilityInventoryRow('上下文与重启恢复', 'Context and restart recovery', 'ready')
                this.capabilityInventoryRow('每轮实时时间', 'Per-turn current time', 'ready')
                this.capabilityInventoryRow('消息发送时间', 'Message timestamp', 'ready')
                this.capabilityInventoryRow('中文 / English 模式', 'Chinese / English mode', 'conditional')
                this.capabilityInventoryRow('拟人化表情与情绪边界', 'Friendly expression with emotion boundaries', 'ready')
                this.capabilityInventoryRow('前台随行定位', 'Foreground live location', 'conditional')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 8 }) {
                Text(this.capabilityText('判断、执行与审计', 'Judgment, action & audit'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.capabilityText(
                  '必要澄清 · 任务版本修订 · 动态重规划 · 动作确认/取消 · 来源数与访问时间 · 动态信息真值边界 · 可观察执行过程 · 审计摘要 · 图片全屏核验 · 交付卡复制',
                  'Necessary clarification · task revisions · dynamic replanning · confirm/cancel actions · source counts and visit times · dynamic truth boundaries · observable process · audit summary · full-screen image verification · copyable delivery'
                ))
                  .fontSize(12)
                  .lineHeight(20)
                  .fontColor('#53667B')
                this.capabilityInventoryRow('澄清与约束重排', 'Clarification and constraint handling', 'ready')
                this.capabilityInventoryRow('同一任务修订', 'Task revision', 'ready')
                this.capabilityInventoryRow('动作确认与取消', 'Action confirmation and cancellation', 'ready')
                this.capabilityInventoryRow('可观察执行过程', 'Observable execution process', 'ready')
                this.capabilityInventoryRow('来源、时效与真值边界', 'Sources, freshness and truth boundaries', 'ready')
                this.capabilityInventoryRow('审计摘要与交付卡', 'Audit summary and delivery card', 'ready')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 8 }) {
                Text(this.capabilityText('本机数据与服务', 'On-device data & services'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.localCoreSummary())
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#2B7358')
                this.capabilityInventoryRow('本地知识与路线索引', 'On-device knowledge and route index', 'ready')
                this.capabilityInventoryRow('DeepSeek API', 'DeepSeek API', 'conditional')
                this.capabilityInventoryRow('高德地图、定位与 POI（仅手机）', 'AMap map, location and POIs (phone only)', 'conditional')
                this.capabilityInventoryRow('Bing RSS 免 Key 联网搜索', 'Bing RSS keyless web search', 'conditional')
                this.capabilityInventoryRow('可选电脑 Host（仅手机）', 'Optional computer Host (phone only)', 'conditional')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#DCE8F5' })

              Column({ space: 8 }) {
                Text(this.capabilityText('电脑端专用能力', 'Windows-only capability'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.capabilityText(
                  '以下能力当前只在 Windows 产品中存在，手机端没有对应入口。',
                  'The following capability exists only in the Windows product and has no phone entry.'
                ))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#617285')
                this.capabilityInventoryRow(
                  '访客与接待工作台（仅电脑）',
                  'Visitor and reception workbench (Windows only)',
                  'conditional'
                )
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#DCE8F5' })

              Column({ space: 2 }) {
                Text(this.capabilityText('技术链路', 'Technical chain'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                this.capabilityStage(
                  '01',
                  this.capabilityText('输入与现场', 'Input and context'),
                  this.capabilityText(
                    '文字 · 中文语音 · 前台定位 · 联网开关 · 图片预览',
                    'Text · Chinese voice · foreground location · web switch · image preview'
                  ),
                  'ready'
                )
                this.capabilityStage(
                  '02',
                  this.capabilityText('本地任务内核', 'On-device task core'),
                  this.capabilityText(
                    '意图分类 · 上下文 · 知识/路线/商户索引 · 检查点恢复',
                    'Intent · context · knowledge/route/merchant indexes · checkpoint recovery'
                  ),
                  'ready'
                )
                this.capabilityStage(
                  '03',
                  this.capabilityText('判断与规划', 'Judgment and planning'),
                  this.capabilityText(
                    '必要澄清 · 约束重排 · 任务修订 · 动作门禁 · 交付自检',
                    'Clarification · constraints · task revision · action gate · delivery checks'
                  ),
                  'ready'
                )
                this.capabilityStage(
                  '04',
                  this.capabilityText('模型适配器', 'Model adapters'),
                  this.capabilityText(
                    'DeepSeek 可选 · 本地确定性回退 · 中文/English',
                    'Optional DeepSeek · local deterministic fallback · Chinese/English'
                  ),
                  'conditional'
                )
                this.capabilityStage(
                  '05',
                  this.capabilityText('工具与外部数据', 'Tools and external data'),
                  this.capabilityText(
                    '高德 · Open-Meteo · Bing RSS · 国内图片 · 公开旅行网页',
                    'AMap · Open-Meteo · Bing RSS · domestic images · public travel pages'
                  ),
                  'conditional'
                )
                this.capabilityStage(
                  '06',
                  this.capabilityText('审计与交付', 'Audit & delivery'),
                  this.capabilityText(
                    '凭据隔离 · 动作确认 · 来源/时效 · 回执 · 审计摘要 · 可复制交付卡',
                    'Credential isolation · action confirmation · sources/freshness · receipts · audit summary · copyable delivery'
                  ),
                  'ready'
                )
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 7 }) {
                Text(this.capabilityText('当前明确不启用', 'Explicitly disabled'))
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#8F4E3A')
                Text(this.capabilityText(
                  '后台定位 · 英文离线语音识别 · 真实来电身份读取 · 自动下单/支付/叫车 · 酒店/12306/航司库存 · 未授权网页操作',
                  'Background location · English offline ASR · caller identity · automatic orders/payments/rides · hotel/12306/airline inventory · unauthorized web actions'
                ))
                  .fontSize(11)
                  .lineHeight(18)
                  .fontColor('#6D5A52')
              }
              .width('100%')
              .padding(16)
              .backgroundColor('#FFF4EE')
              .borderRadius(18)
              .border({ width: 1, color: '#F0D9CF' })
            }
            .width('100%')
            .padding({ bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width('92%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 18 })
        .backgroundColor('#F8F8F5')
        .shadow({ radius: 20, color: '#290B1823', offsetX: -5, offsetY: 0 })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .zIndex(45)
  }

  @Builder
  private languageModeControl(): void {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(this.tr('界面与回复语言'))
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#15263A')
        Text(this.languageMode === 'en' ? 'English' : this.tr('中文'))
          .fontSize(10)
          .fontColor('#617285')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Row({ space: 6 }) {
        Button(this.tr('中文'))
          .width(76)
          .height(44)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.languageMode === 'zh-CN' ? '#FFFFFF' : '#1F66B5')
          .backgroundColor(
            this.languageMode === 'zh-CN' ? '#1F66B5' : '#E9F3FF'
          )
          .borderRadius(12)
          .onClick(() => {
            this.setLanguageMode('zh-CN');
          })
        Button('English')
          .width(96)
          .height(44)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.languageMode === 'en' ? '#FFFFFF' : '#1F66B5')
          .backgroundColor(
            this.languageMode === 'en' ? '#1F66B5' : '#E9F3FF'
          )
          .borderRadius(12)
          .onClick(() => {
            this.setLanguageMode('en');
          })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .border({ width: 1, color: '#DCE7F2' })
  }

  @Builder
  private settingsDrawer(): void {
    Stack() {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#330B1823')
        .onClick(() => {
          this.confirmClearApiKey = false;
          this.confirmClearSession = false;
          this.showSettingsDrawer = false;
        })
      Row() {
        Blank()
        Column() {
          Row() {
            Column({ space: 3 }) {
              Text(this.tr('设置'))
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor('#15263A')
              Text(this.tr('本地核心、定位与运行状态'))
                .fontSize(11)
                .fontColor('#7A8A9E')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button(this.tr('关闭'))
              .height(44)
              .fontSize(12)
              .fontColor('#41566D')
              .backgroundColor('#EEF3F7')
              .onClick(() => {
                this.confirmClearApiKey = false;
                this.confirmClearSession = false;
                this.showSettingsDrawer = false;
              })
          }
          .width('100%')

          this.languageModeControl()

          Scroll() {
            Column({ space: 14 }) {
              Column({ space: 10 }) {
                Row() {
                  Text(this.tr('随行定位'))
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#15263A')
                  Blank()
                  Text(
                    this.liveLocationEnabled ?
                      this.tr('实时中') : this.tr('未开启')
                  )
                    .fontSize(11)
                    .fontColor(this.liveLocationEnabled ? '#2B9167' : '#617285')
                }
                .width('100%')
                Text(this.trDynamic(this.locationText))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor('#53667B')
                if (this.locationDetailText.length > 0) {
                  Text(this.trDynamic(this.locationDetailText))
                    .fontSize(10)
                    .lineHeight(16)
                    .fontColor('#8796A8')
                }
                Row({ space: 8 }) {
                  Button(this.tr('打开地图'))
                    .width(84)
                    .height(36)
                    .fontSize(11)
                    .padding(0)
                    .fontColor('#1F66B5')
                    .backgroundColor('#E9F3FF')
                    .onClick(() => {
                      this.openAmapPanel();
                    })
                  Button(this.tr(
                    this.webSearchEnabled ?
                      (this.webSearchKeyPresent ? '联网 · 开' : '联网 · 缺 Key') :
                      '联网 · 关'
                  ))
                    .width(108)
                    .height(36)
                    .fontSize(11)
                    .fontColor(
                      this.webSearchEnabled && this.webSearchKeyPresent ?
                        '#FFFFFF' : '#1F66B5'
                    )
                    .backgroundColor(
                      this.webSearchEnabled && this.webSearchKeyPresent ?
                        '#1F66B5' : '#E9F3FF'
                    )
                    .onClick(() => {
                      this.toggleWebSearchFromHome();
                    })
                  Blank()
                  Toggle({ type: ToggleType.Switch, isOn: this.liveLocationEnabled })
                    .enabled(!this.liveLocationStarting)
                    .selectedColor('#1F66B5')
                    .onChange((value: boolean) => {
                      this.toggleLiveLocation(value);
                    })
                }
                .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 10 }) {
                Row() {
                  Column({ space: 3 }) {
                    Text(this.tr('手机本地核心'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('知识、规划、动作和会话均在手机内运行'))
                      .fontSize(10)
                      .fontColor('#8796A8')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text(
                    this.localCoreReady ? this.tr('就绪') : this.tr('加载中')
                  )
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.localCoreReady ? '#2B9167' : '#A06145')
                }
                .width('100%')
                Text(this.trDynamic(this.localCoreStatus))
                  .fontSize(11)
                  .lineHeight(17)
                  .fontColor('#53667B')
                Text(this.tr(this.apiKeyPresent ?
                  'DeepSeek Key 已保存；可选择更换或清除。' :
                  '未配置 Key 时仍可使用本地知识、路线和城市服务。'))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#7E8D9E')
                TextInput({
                  text: this.apiKeyInput,
                  placeholder: this.tr(this.apiKeyPresent ?
                    '输入新 Key 可更换；留空不会覆盖' :
                    '输入自己的 DeepSeek API Key')
                })
                  .height(42)
                  .fontSize(13)
                  .fontColor('#15263A')
                  .placeholderColor('#9AA8B8')
                  .type(InputType.Password)
                  .backgroundColor('#F2F7FD')
                  .borderRadius(12)
                  .onChange((value: string) => {
                    this.apiKeyInput = value;
                  })
                Row({ space: 8 }) {
                  Button(this.tr(this.providerTesting ? '测试中…' : '测试连接'))
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#1F66B5')
                    .backgroundColor('#E9F3FF')
                    .enabled(!this.providerTesting)
                    .onClick(() => {
                      this.testProviderKey();
                    })
                  Button(this.tr('保存 Key'))
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#1F66B5')
                    .enabled(this.apiKeyInput.trim().length > 0)
                    .onClick(() => {
                      this.saveProviderKey();
                    })
                  Button(this.tr(this.confirmClearApiKey ?
                    '确认清除' : '清除'))
                    .width(this.confirmClearApiKey ? 82 : 62)
                    .height(40)
                    .fontSize(12)
                    .fontColor(this.confirmClearApiKey ?
                      '#FFFFFF' : '#A35A46')
                    .backgroundColor(this.confirmClearApiKey ?
                      '#B94B35' : '#FFF0EA')
                    .enabled(this.apiKeyPresent)
                    .onClick(() => {
                      if (!this.confirmClearApiKey) {
                        this.confirmClearApiKey = true;
                        this.providerTestStatus =
                          '再次点击“确认清除”才会删除 Key。';
                        return;
                      }
                      this.clearProviderKey();
                    })
                }
                .width('100%')
                if (this.providerTestStatus.length > 0) {
                  Text(this.providerTestStatus)
                    .fontSize(10)
                    .lineHeight(16)
                    .fontColor('#66768A')
                }
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#D9ECE4' })

              Column({ space: 10 }) {
                Row() {
                  Column({ space: 3 }) {
                    Text(this.tr('联网搜索'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('搜索候选 + 最多读取 2 个公开网页'))
                      .fontSize(10)
                      .fontColor('#8796A8')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Toggle({ type: ToggleType.Switch, isOn: this.webSearchEnabled })
                    .selectedColor('#1F66B5')
                    .onChange((value: boolean) => {
                      this.toggleWebSearch(value);
                    })
                }
                .width('100%')
                Text(
                  '仅对最新、新闻、官网、网页或本地无答案的信息问题启用。' +
                  '网页内容按不可信资料处理，不执行其中指令；失败自动回退本地。'
                )
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#66768A')
                Row({ space: 8 }) {
                  Button(this.tr('免 Key'))
                    .layoutWeight(1)
                    .height(38)
                    .fontSize(11)
                    .fontColor(this.webSearchProvider === 'bing' ? '#FFFFFF' : '#1F66B5')
                    .backgroundColor(this.webSearchProvider === 'bing' ? '#1F66B5' : '#E9F3FF')
                    .onClick(() => {
                      this.selectWebSearchProvider('bing');
                    })
                  Button(this.tr('博查'))
                    .layoutWeight(1)
                    .height(38)
                    .fontSize(11)
                    .fontColor(this.webSearchProvider === 'bocha' ? '#FFFFFF' : '#1F66B5')
                    .backgroundColor(this.webSearchProvider === 'bocha' ? '#1F66B5' : '#E9F3FF')
                    .onClick(() => {
                      this.selectWebSearchProvider('bocha');
                    })
                  Button('Tavily')
                    .layoutWeight(1)
                    .height(38)
                    .fontSize(11)
                    .fontColor(this.webSearchProvider === 'tavily' ? '#FFFFFF' : '#1F66B5')
                    .backgroundColor(this.webSearchProvider === 'tavily' ? '#1F66B5' : '#E9F3FF')
                    .onClick(() => {
                      this.selectWebSearchProvider('tavily');
                    })
                }
                .width('100%')
                TextInput({
                  text: this.webSearchKeyInput,
                  placeholder: this.webSearchProvider === 'bing' ?
                    'Bing RSS 免 Key 模式不需要填写' :
                    (this.webSearchKeyPresent ?
                    '输入新搜索 Key 可更换；留空不会覆盖' :
                    `输入 ${this.webSearchProvider === 'tavily' ? 'Tavily' : '博查'} Search API Key`)
                })
                  .height(42)
                  .fontSize(13)
                  .fontColor('#15263A')
                  .placeholderColor('#9AA8B8')
                  .type(InputType.Password)
                  .backgroundColor('#F2F7FD')
                  .borderRadius(12)
                  .enabled(this.webSearchProvider !== 'bing')
                  .onChange((value: string) => {
                    this.webSearchKeyInput = value;
                  })
                Row({ space: 8 }) {
                  Button(this.tr(this.webSearchTesting ? '测试中…' : '测试搜索'))
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#1F66B5')
                    .backgroundColor('#E9F3FF')
                    .enabled(
                      !this.webSearchTesting &&
                      (this.webSearchProvider === 'bing' ||
                        this.webSearchKeyInput.trim().length > 0)
                    )
                    .onClick(() => {
                      this.testWebSearchKey();
                    })
                  Button(this.webSearchProvider === 'bing' ?
                    '启用免 Key' : '保存搜索 Key')
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#1F66B5')
                    .enabled(
                      this.webSearchProvider === 'bing' ||
                      this.webSearchKeyInput.trim().length > 0
                    )
                    .onClick(() => {
                      this.saveWebSearchKey();
                    })
                  Button(this.tr('清除'))
                    .width(62)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#A35A46')
                    .backgroundColor('#FFF0EA')
                    .enabled(
                      this.webSearchProvider !== 'bing' &&
                      this.webSearchKeyPresent
                    )
                    .onClick(() => {
                      this.clearWebSearchKey();
                    })
                }
                .width('100%')
                Text(this.trDynamic(this.webSearchTestStatus))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#66768A')
                  .maxLines(6)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#DCE8F5' })

              Column({ space: 10 }) {
                Row() {
                  Column({ space: 3 }) {
                    Text(this.tr('可选 Host 适配器'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('仅开发联调或公网体验时需要'))
                      .fontSize(10)
                      .fontColor('#8796A8')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text(this.tr(this.connectionReady ? '已连接' : '未连接'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.connectionReady ? '#2B9167' : '#B4443E')
                }
                .width('100%')
                TextInput({ text: this.hostUrl, placeholder: this.tr('Host 地址') })
                  .height(42)
                  .fontSize(13)
                  .fontColor('#15263A')
                  .placeholderColor('#9AA8B8')
                  .backgroundColor('#F2F7FD')
                  .borderRadius(12)
                  .onChange((value: string) => {
                    this.hostUrl = value;
                  })
                TextInput({
                  text: this.pairingCode,
                  placeholder: this.tr('配对码（USB 联调可留空）')
                })
                  .height(42)
                  .fontSize(13)
                  .fontColor('#15263A')
                  .placeholderColor('#9AA8B8')
                  .type(InputType.Password)
                  .backgroundColor('#F2F7FD')
                  .borderRadius(12)
                  .onChange((value: string) => {
                    this.pairingCode = value;
                  })
                Button(this.tr(this.sessionId.length > 0 ? '断开 Host' : '连接 Host'))
                  .width('100%')
                  .height(42)
                  .fontSize(14)
                  .fontColor(this.sessionId.length > 0 ? '#A35A46' : '#FFFFFF')
                  .backgroundColor(this.sessionId.length > 0 ? '#FFF0EA' : '#1F66B5')
                  .enabled(!this.busy)
                  .onClick(() => {
                    if (this.sessionId.length > 0) {
                      this.disconnectHost();
                    } else {
                      this.connectHost(this.persistedSessionId);
                    }
                  })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 10 }) {
                Row() {
                  Column({ space: 3 }) {
                    Text(this.tr('会话数据'))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('新会话和清除数据是两个独立动作'))
                      .fontSize(10)
                      .fontColor('#8796A8')
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text(this.tr('本机'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#53667B')
                }
                .width('100%')
                Text(this.tr(
                  '新会话只清空当前上下文，不删除模型 Key 或语言设置。' +
                  '清除当前会话会删除本机会话检查点；若连接 Host，' +
                  '还会删除 Host 上的当前会话快照和事件账本。'
                ))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#66768A')
                Row({ space: 8 }) {
                  Button(this.tr(this.sessionActionBusy ? '处理中…' : '新会话'))
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(12)
                    .fontColor('#2B6F57')
                    .backgroundColor('#EFF9F4')
                    .enabled(!this.sessionActionBusy)
                    .onClick(() => {
                      this.startNewSession();
                    })
                  Button(this.tr(this.confirmClearSession ?
                    '确认清除' : '清除当前会话数据'))
                    .layoutWeight(1)
                    .height(40)
                    .fontSize(11)
                    .fontColor(this.confirmClearSession ?
                      '#FFFFFF' : '#A35A46')
                    .backgroundColor(this.confirmClearSession ?
                      '#B94B35' : '#FFF0EA')
                    .enabled(!this.sessionActionBusy)
                    .onClick(() => {
                      this.clearCurrentSessionData();
                    })
                }
                .width('100%')
                Text(this.tr(
                  this.sessionActionFeedback.length > 0 ?
                    this.sessionActionFeedback :
                    '不会删除模型 Key、语言设置或其他会话。'
                ))
                  .fontSize(10)
                  .lineHeight(16)
                  .fontColor('#66768A')
                  .maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Column({ space: 8 }) {
                Text(this.tr('运行状态'))
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#15263A')
                Text(this.trDynamic(`核心：${this.statusText}`))
                  .fontSize(12)
                  .fontColor('#46586D')
                Text(this.trDynamic(`Host 适配器：${this.connectionReady ? '已连接' : '未启用'}`))
                  .fontSize(12)
                  .fontColor('#46586D')
                  Text(this.trDynamic(
                    `会话：${sessionStateLabel(this.sessionState)}`
                  ))
                  .fontSize(12)
                  .fontColor('#46586D')
                Text(this.trDynamic(`模型来源：${this.modelName.length > 0 ? this.modelName : '尚未收到模型回执'}`))
                  .fontSize(12)
                  .fontColor('#46586D')
                if (this.currentAudit !== null) {
                  Text(this.trDynamic(`审计链：${this.currentAudit.chain_status} · 事件 ${this.currentAudit.event_count}`))
                    .fontSize(12)
                    .fontColor(this.currentAudit.chain_status === 'OK' ?
                      '#2B7358' : '#B4443E')
                }
                if (this.lastSpeechText.length > 0) {
                  Text(this.trDynamic(`最近口播：${this.lastSpeechText}`))
                    .fontSize(11)
                    .fontColor('#66768A')
                }
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding(16)
              .backgroundColor('#FFFFFF')
              .borderRadius(18)
              .border({ width: 1, color: '#E3ECF6' })

              Button(this.tr(this.locating ? '正在获取位置…' : '仅本次定位'))
                .width('100%')
                .height(42)
                .fontSize(13)
                .fontColor('#1F66B5')
                .backgroundColor('#E9F3FF')
                .enabled(this.assistantReady() && !this.locating && !this.liveLocationEnabled)
                .onClick(() => {
                  this.locateAndSend();
                })

              Text(this.tr('定位离页即停止；重新进入应用时默认恢复随行定位。'))
                .fontSize(10)
                .fontColor('#8796A8')
                .lineHeight(16)
                .width('100%')
            }
            .width('100%')
            .padding({ bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width('88%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 18 })
        .backgroundColor('#F8F8F5')
        .shadow({ radius: 24, color: '#330B1823', offsetX: -6, offsetY: 0 })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .zIndex(40)
  }

  private openMediaPreview(media: KnowledgeMedia): void {
    this.previewMedia = media;
    this.previewScale = 1;
  }

  private closeMediaPreview(): void {
    this.previewMedia = null;
    this.previewScale = 1;
  }

  private togglePreviewScale(): void {
    this.previewScale = this.previewScale > 1 ? 1 : 2;
  }

  @Builder
  private knowledgeCardImage(media: KnowledgeMedia): void {
    if (media.asset_id !== undefined && media.asset_id.length > 0) {
      Image(this.knowledgeImageResource(media.asset_id))
        .width('100%')
        .height(190)
        .objectFit(ImageFit.Cover)
        .borderRadius(15)
    } else {
      Image(media.thumbnail_url ?? '')
        .width('100%')
        .height(190)
        .objectFit(ImageFit.Cover)
        .alt($r('app.media.wuhan_hero_scene'))
        .borderRadius(15)
    }
  }

  @Builder
  private mediaPreviewImage(media: KnowledgeMedia): void {
    if (media.asset_id !== undefined && media.asset_id.length > 0) {
      Image(this.knowledgeImageResource(media.asset_id))
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .scale({ x: this.previewScale, y: this.previewScale })
        .onClick(() => {
          this.togglePreviewScale();
        })
    } else {
      Image(media.preview_url ?? media.thumbnail_url ?? '')
        .width('100%')
        .height('100%')
        .objectFit(ImageFit.Contain)
        .alt($r('app.media.wuhan_hero_scene'))
        .scale({ x: this.previewScale, y: this.previewScale })
        .onClick(() => {
          this.togglePreviewScale();
        })
    }
  }

  @Builder
  private mediaPreviewOverlay(): void {
    if (this.previewMedia !== null) {
      Stack() {
        Row()
          .width('100%')
          .height('100%')
          .backgroundColor('#F2000000')
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(this.previewMedia.caption.length > 0 ?
                this.previewMedia.caption : this.tr('图片预览'))
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Text(this.trDynamic(`轻触图片切换 1× / 2× · ${this.previewMedia.source}`))
                .fontSize(10)
                .fontColor('#D7E1EA')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Button(this.tr('关闭'))
              .height(36)
              .fontSize(12)
              .fontColor('#15263A')
              .backgroundColor('#EAF4FF')
              .onClick(() => {
                this.closeMediaPreview();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14 })

          Stack() {
            this.mediaPreviewImage(this.previewMedia)
          }
          .layoutWeight(1)
          .width('100%')
          .clip(true)

          if (
            this.previewMedia.page_url !== undefined &&
            this.previewMedia.page_url.length > 0
          ) {
            Button(this.tr('打开原网页并核验来源'))
              .height(42)
              .fontSize(12)
              .fontColor('#1F66B5')
              .backgroundColor('#EAF4FF')
              .onClick(() => {
                if (this.previewMedia !== null) {
                  this.openExternal(this.previewMedia.page_url ?? '');
                }
              })
          }
          Text(this.previewMedia.source)
            .fontSize(10)
            .fontColor('#BAC8D4')
            .padding({ left: 16, right: 16, bottom: 18 })
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .zIndex(60)
    }
  }

  build() {
    Stack() {
      Column({ space: 10 }) {
      Row({ space: 10 }) {
        Text('AI')
          .width(56)
          .height(56)
          .textAlign(TextAlign.Center)
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1769A8')
          .backgroundColor('#EAF5FF')
          .borderRadius(18)
          .border({ width: 1, color: '#BFDDF4' })
        Column({ space: 3 }) {
          Text(this.tr('城市 AI 接待员'))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#15263A')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 5 }) {
            Text(this.tr('陪你看城、找路'))
              .fontSize(10)
              .letterSpacing(0.5)
              .fontColor('#5F7084')
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 3 }) {
              Text('●')
                .fontSize(9)
                .fontColor(this.assistantReady() ? '#2B9167' : '#C47B5D')
              Text(this.tr(this.assistantReady() ? '在线' : '初始化'))
                .fontSize(9)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.assistantReady() ? '#2B9167' : '#A06145')
            }
            .padding({ left: 6, right: 6, top: 3, bottom: 3 })
            .backgroundColor(this.assistantReady() ? '#ECF8F2' : '#FFF3EC')
            .borderRadius(10)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button(this.capabilityText('新会话', 'New'))
          .width(48)
          .height(42)
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor('#2B6F57')
          .backgroundColor('#EFF9F4')
          .padding(0)
          .borderRadius(14)
          .enabled(!this.sessionActionBusy)
          .onClick(() => {
            this.startNewSession();
          })
        Button(this.capabilityText('能力', 'Capabilities'))
          .width(54)
          .height(42)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#174F8C')
          .backgroundColor('#EAF4FF')
          .padding(0)
          .borderRadius(14)
          .onClick(() => {
            this.showSettingsDrawer = false;
            this.showCapabilityPanel = true;
          })
        Button(this.tr('设置'))
          .width(54)
          .height(42)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F66B5')
          .backgroundColor('#FFFFFF')
          .padding(0)
          .border({ width: 1, color: '#DEE8F2' })
          .borderRadius(14)
          .onClick(() => {
            this.showCapabilityPanel = false;
            this.showSettingsDrawer = true;
          })
      }
      .width('100%')
      .height(76)
      .opacity(this.entranceStage >= 1 ? 1 : 0)
      .translate({ y: this.entranceStage >= 1 ? 0 : -8 })
      .animation({ duration: 420, curve: Curve.EaseOut })

      Column({ space: 8 }) {
        this.locationDock()
        this.webSearchDock()
      }
      .width('100%')

      if (this.speaking) {
        Row({ space: 10 }) {
          Text(this.tr('正在播报'))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#7D3F36')
          Text(this.trDynamic(this.voiceStatus))
            .fontSize(10)
            .fontColor('#9F6A61')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button(this.tr('停止播报'))
            .height(44)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .backgroundColor('#B85247')
            .onClick(() => {
              this.speech?.stopSpeaking();
            })
        }
        .width('100%')
        .padding({ left: 12, right: 8, top: 6, bottom: 6 })
        .backgroundColor('#FFF1EE')
        .borderRadius(14)
        .border({ width: 1, color: '#F4D8D2' })
      }

      Scroll(this.conversationScroller) {
          Column({ space: 12 }) {
            if (this.messages.length === 0 && !this.isStreaming) {
              Stack({ alignContent: Alignment.Center }) {
                Image($r('app.media.wuhan_hero_scene'))
                  .width('100%')
                  .height('100%')
                  .objectFit(ImageFit.Cover)
                Row({ space: 8 }) {
                  Column({ space: 8 }) {
                    Row({ space: 6 }) {
                      Text('SAIG 2026')
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#A55237')
                        .letterSpacing(0.8)
                    Text(this.tr('城市服务演示'))
                        .fontSize(10)
                        .fontColor('#55718B')
                    }
                    .padding({ left: 9, right: 9, top: 5, bottom: 5 })
                    .backgroundColor('#F9F2EA')
                    .borderRadius(11)
                    Text(this.tr('和这座城市，\n好好走一程'))
                      .fontSize(25)
                      .lineHeight(32)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#122B43')
                    Text(this.tr('一处街巷，一段江风。我来陪你慢慢讲。'))
                      .fontSize(13)
                      .lineHeight(20)
                      .fontColor('#556D82')
                      .maxLines(2)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Column({ space: 2 }) {
                    Text('AI')
                      .width(88)
                      .height(88)
                      .textAlign(TextAlign.Center)
                      .fontSize(24)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#1769A8')
                      .backgroundColor('#EAF5FF')
                      .borderRadius(28)
                      .border({ width: 1, color: '#BFDDF4' })
                    Text(this.tr('城市接待员'))
                      .fontSize(10)
                      .fontColor('#5A7186')
                  }
                  .width(128)
                  .alignItems(HorizontalAlign.Center)
                }
                .width('100%')
                .padding({ left: 18, right: 14, top: 14, bottom: 14 })
              }
              .width('100%')
              .height(164)
              .clip(true)
              .borderRadius(20)
              .border({ width: 1, color: '#DDE9F3' })
              .shadow({ radius: 10, color: '#0D0B3D6E', offsetX: 0, offsetY: 4 })
              .opacity(this.entranceStage >= 2 ? 1 : 0)
              .translate({ y: this.entranceStage >= 2 ? 0 : 16 })
              .scale({
                x: this.entranceStage >= 2 ? 1 : 0.97,
                y: this.entranceStage >= 2 ? 1 : 0.97
              })
              .animation({ duration: 520, curve: Curve.EaseOut })
            }

            if (
              this.messages.length === 0 &&
              !this.isStreaming
            ) {
              Row({ space: 8 }) {
                Button(this.tr('看天气'))
                  .layoutWeight(1)
                  .height(48)
                  .fontSize(13)
                  .fontColor('#1F66B5')
                  .backgroundColor('#EAF4FF')
                  .borderRadius(14)
                  .onClick(() => {
                    this.sendQuickPrompt('武汉今天天气怎么样？');
                  })
                Button(this.tr('找吃的'))
                  .layoutWeight(1)
                  .height(48)
                  .fontSize(13)
                  .fontColor('#9A543D')
                  .backgroundColor('#FFF1EA')
                  .borderRadius(14)
                  .onClick(() => {
                    this.sendQuickPrompt('我想在附近吃饭，给我几个商户。');
                  })
                Button(this.tr('去逛街'))
                  .layoutWeight(1)
                  .height(48)
                  .fontSize(13)
                  .fontColor('#2B7358')
                  .backgroundColor('#EAF7F1')
                  .borderRadius(14)
                  .onClick(() => {
                    this.sendQuickPrompt('我想在附近逛街喝咖啡，有什么推荐？');
                  })
              }
              .width('100%')
              .opacity(this.entranceStage >= 3 ? 1 : 0)
              .translate({ y: this.entranceStage >= 3 ? 0 : 12 })
              .animation({ duration: 520, curve: Curve.EaseOut })

              Column({ space: 10 }) {
                Row() {
                  Text(this.tr('你可以这样开始'))
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#15263A')
                  Blank()
                  Text(this.tr('点一下即可提问'))
                    .fontSize(11)
                    .fontColor('#617285')
                }
                .width('100%')
                Row({ space: 4 }) {
                  Column({ space: 5 }) {
                    Text('01')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#B85D3D')
                      .letterSpacing(0.8)
                    Text(this.tr('武汉'))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('城市脉络'))
                      .fontSize(11)
                      .fontColor('#5F7084')
                  }
                  .layoutWeight(1)
                  .height(84)
                  .padding({ left: 8, right: 4, top: 8, bottom: 8 })
                  .alignItems(HorizontalAlign.Start)
                  .onClick(() => {
                    this.sendQuickPrompt('请简要介绍武汉。');
                  })
                  Column({ space: 5 }) {
                    Text('02')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#B85D3D')
                      .letterSpacing(0.8)
                    Text('SPU')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('社区协作'))
                      .fontSize(11)
                      .fontColor('#5F7084')
                  }
                  .layoutWeight(1)
                  .height(84)
                  .padding({ left: 8, right: 4, top: 8, bottom: 8 })
                  .alignItems(HorizontalAlign.Start)
                  .border({ width: { left: 1 }, color: '#ECF0F4' })
                  .onClick(() => {
                    this.sendQuickPrompt('请介绍数命 SPU 社区。');
                  })
                  Column({ space: 5 }) {
                    Text('03')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#B85D3D')
                      .letterSpacing(0.8)
                    Text(this.tr('路线'))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('90 分钟'))
                      .fontSize(11)
                      .fontColor('#5F7084')
                  }
                  .layoutWeight(1)
                  .height(84)
                  .padding({ left: 8, right: 4, top: 8, bottom: 8 })
                  .alignItems(HorizontalAlign.Start)
                  .border({ width: { left: 1 }, color: '#ECF0F4' })
                  .onClick(() => {
                    this.sendQuickPrompt('请规划90分钟老汉口路线。');
                  })
                  Column({ space: 5 }) {
                    Text('04')
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#B85D3D')
                      .letterSpacing(0.8)
                    Text('SAIG')
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Text(this.tr('赛题说明'))
                      .fontSize(11)
                      .fontColor('#5F7084')
                  }
                  .layoutWeight(1)
                  .height(84)
                  .padding({ left: 8, right: 4, top: 8, bottom: 8 })
                  .alignItems(HorizontalAlign.Start)
                  .border({ width: { left: 1 }, color: '#ECF0F4' })
                  .onClick(() => {
                    this.sendQuickPrompt('请说明数命 SPU 与 SAIG 的关系。');
                  })
                }
                .width('100%')
                .padding({ left: 6, right: 6, top: 6, bottom: 6 })
                .backgroundColor('#FFFFFF')
                .borderRadius(18)
                .border({ width: 1, color: '#E8EDF3' })
              }
              .width('100%')
            } else {
              Row({ space: 8 }) {
                Text(this.tr(
                  this.assistantReady() ? '接待员在线 · 手机本地' : '本地核心初始化中'
                ))
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.assistantReady() ? '#2B9167' : '#A06145')
                Text('·')
                  .fontSize(11)
                  .fontColor('#A8B4C2')
                Text(this.liveLocationEnabled ?
                  this.trDynamic(this.locationText) :
                  this.tr('打开定位，讲解会更贴近你'))
                  .fontSize(11)
                  .fontColor('#7A8A9E')
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ left: 4, right: 4 })

              if (this.weatherInfo !== null) {
                Column({ space: 8 }) {
                  Row() {
                    Column({ space: 3 }) {
                      Text(this.trDynamic(`${this.weatherInfo?.city ?? '武汉'} · ${this.weatherInfo?.day_label ?? '今天'}`))
                        .fontSize(12)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#1F66B5')
                      Text(this.trDynamic(this.weatherInfo?.condition ?? '天气'))
                        .fontSize(20)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#15263A')
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    Text(this.trDynamic(`${Math.round(this.weatherInfo?.temperature_c ?? 0)}°`))
                      .fontSize(38)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#1F66B5')
                  }
                  .width('100%')
                  Row() {
                    Text(this.trDynamic(`体感 ${Math.round(this.weatherInfo?.feels_like_c ?? 0)}°`))
                      .fontSize(11)
                      .fontColor('#64778B')
                    Blank()
                    Text(this.trDynamic(`${Math.round(this.weatherInfo?.low_c ?? 0)}–${Math.round(this.weatherInfo?.high_c ?? 0)}°`))
                      .fontSize(11)
                      .fontColor('#64778B')
                    Blank()
                    Text(this.trDynamic(`降雨 ${this.weatherInfo?.precipitation_probability ?? 0}%`))
                      .fontSize(11)
                      .fontColor('#64778B')
                  }
                  .width('100%')
                  Text(this.weatherInfo?.truth_boundary ?? '')
                    .fontSize(10)
                    .fontColor('#617285')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(14)
                .backgroundColor('#F3F8FF')
                .borderRadius(18)
                .border({ width: 1, color: '#DCEAF8' })
              }

              if (this.placeItems.length > 0) {
                Column({ space: 9 }) {
                  Row() {
                    Text(this.trDynamic(`${this.placeScope} · 推荐`))
                      .fontSize(14)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                    Blank()
                    Text(this.tr('目录候选'))
                      .fontSize(10)
                      .fontColor('#A25F44')
                  }
                  .width('100%')
                  ForEach(this.placeItems, (place: PlaceInfo) => {
                    Column({ space: 4 }) {
                      Row() {
                        Text(place.name)
                          .fontSize(14)
                          .fontWeight(FontWeight.Bold)
                          .fontColor('#24384E')
                          .layoutWeight(1)
                        Text(place.category)
                          .fontSize(10)
                          .fontColor('#1F66B5')
                      }
                      .width('100%')
                      Text(this.trDynamic(`${place.area} · ${place.summary}`))
                        .fontSize(11)
                        .lineHeight(16)
                        .fontColor('#667A8F')
                      if (place.category !== '高铁/火车') {
                        Button(this.tr('地图查看'))
                          .height(32)
                          .fontSize(11)
                          .fontColor('#1F66B5')
                          .backgroundColor('#E9F3FF')
                          .onClick(() => {
                            this.openExternal(place.map_url);
                          })
                      }
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                    .padding(11)
                    .backgroundColor('#FFFFFF')
                    .borderRadius(14)
                    .border({ width: 1, color: '#E8EDF3' })
                  }, (place: PlaceInfo) => place.name)
                  if (this.isRailPlaceList()) {
                    Button(this.tr('打开 12306 查询'))
                      .width('100%')
                      .height(38)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .backgroundColor('#1F66B5')
                      .borderRadius(12)
                      .onClick(() => {
                        this.openExternal(this.placeItems[0].map_url);
                      })
                    Text(this.tr(
                      '查询页会预填出发站、到达站和日期；' +
                        '余票和购票以 12306 页面为准。'
                    ))
                      .fontSize(10)
                      .lineHeight(15)
                      .fontColor('#617285')
                  }
                  if (this.placeBoundary.length > 0) {
                    Text(this.placeBoundary)
                      .fontSize(10)
                      .fontColor('#617285')
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(12)
                .backgroundColor('#FBF8F3')
                .borderRadius(18)
                .border({ width: 1, color: '#EFE3D6' })
              }

              ForEach(this.messages, (item: ChatItem) => {
                if (item.role === 'user') {
                  Column({ space: 4 }) {
                    Row() {
                      Text(item.text)
                        .fontSize(15)
                        .lineHeight(22)
                        .fontColor('#FFFFFF')
                        .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                        .backgroundColor('#1F66B5')
                        .borderRadius(18)
                        .constraintSize({ maxWidth: '84%' })
                    }
                    .width('100%')
                    .justifyContent(FlexAlign.End)
                    Text(this.messageTimeText(item.createdAt))
                      .fontSize(10)
                      .fontColor('#8796A8')
                      .width('100%')
                      .textAlign(TextAlign.End)
                      .margin({ right: 3 })
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.End)
                } else if (item.role === 'assistant') {
                  Column({ space: 8 }) {
                    Row({ space: 8 }) {
                      Text('AI')
                        .width(30)
                        .height(30)
                        .textAlign(TextAlign.Center)
                        .fontSize(9)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#1769A8')
                        .backgroundColor('#EAF5FF')
                        .borderRadius(10)
                      Text(item.text)
                        .fontSize(15)
                        .lineHeight(22)
                        .fontColor('#24384E')
                        .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                        .backgroundColor('#FFFFFF')
                        .borderRadius(18)
                        .border({ width: 1, color: '#E6EEF7' })
                        .constraintSize({ maxWidth: '82%' })
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                    Text(this.messageTimeText(item.createdAt))
                      .fontSize(10)
                      .fontColor('#8796A8')
                      .margin({ left: 38, top: -5 })

                    if (item.affect !== null) {
                      Row({ space: 7 }) {
                        Text(item.affect.emoji)
                          .fontSize(23)
                        Column({ space: 1 }) {
                          Text(item.affect.label)
                            .fontSize(11)
                            .fontWeight(FontWeight.Medium)
                            .fontColor('#5B4B42')
                          Text(this.tr('拟人化表达'))
                            .fontSize(10)
                            .fontColor('#A0958E')
                        }
                        .alignItems(HorizontalAlign.Start)
                      }
                      .padding({ left: 9, right: 12, top: 6, bottom: 6 })
                      .margin({ left: 38 })
                      .backgroundColor('#FFF8F1')
                      .borderRadius(15)
                      .border({ width: 1, color: '#F2E3D7' })
                    }

                    if (item.process !== null) {
                      Column({ space: 7 }) {
                        Row({ space: 8 }) {
                          Text(this.tr('执行过程'))
                            .fontSize(11)
                            .fontWeight(FontWeight.Bold)
                            .fontColor('#1F66B5')
                          Text(this.trDynamic(item.process.summary.join(' → ')))
                            .fontSize(10)
                            .fontColor('#708196')
                            .layoutWeight(1)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(this.tr(this.expandedProcessMessageId === item.id ? '收起' : '展开'))
                            .fontSize(10)
                            .fontColor('#8796A8')
                        }
                        .width('100%')
                        .onClick(() => {
                          this.expandedProcessMessageId =
                            this.expandedProcessMessageId === item.id ? -1 : item.id;
                        })
                        if (this.expandedProcessMessageId === item.id) {
                          ForEach(item.process.steps, (step: ProcessStep) => {
                            Row({ space: 8 }) {
                              Text(step.status === 'WAITING' ? '◌'
                                : step.status === 'FAILED' ? '!' : '✓')
                                .width(18)
                                .height(18)
                                .fontSize(10)
                                .fontWeight(FontWeight.Bold)
                                .fontColor(step.status === 'WAITING' ? '#A26A46'
                                  : step.status === 'FAILED' ? '#B4443E' : '#2B9167')
                                .textAlign(TextAlign.Center)
                                .backgroundColor(step.status === 'WAITING' ? '#FFF0E6'
                                  : step.status === 'FAILED' ? '#FFECEA' : '#EAF7F1')
                                .borderRadius(9)
                              Column({ space: 1 }) {
                                Text(this.trDynamic(step.label))
                                  .fontSize(11)
                                  .fontWeight(FontWeight.Medium)
                                  .fontColor('#33495F')
                                if (step.detail.length > 0) {
                                  Text(this.trDynamic(step.detail))
                                    .fontSize(10)
                                    .lineHeight(14)
                                    .fontColor('#7B8A9C')
                                }
                              }
                              .layoutWeight(1)
                              .alignItems(HorizontalAlign.Start)
                            }
                            .width('100%')
                            .alignItems(VerticalAlign.Top)
                          }, (step: ProcessStep, index: number) =>
                            `${index}-${step.kind}-${step.label}`)
                          Text(this.trDynamic(item.process.truth_boundary))
                            .fontSize(10)
                            .lineHeight(13)
                            .fontColor('#9AA5B3')
                        }
                      }
                      .alignItems(HorizontalAlign.Start)
                      .width('78%')
                      .margin({ left: 38 })
                      .padding(10)
                      .backgroundColor('#F7FAFD')
                      .borderRadius(15)
                      .border({ width: 1, color: '#E2EBF4' })
                    }

                    ForEach(item.media, (media: KnowledgeMedia) => {
                      Column({ space: 6 }) {
                        Row() {
                          Text(this.tr(
                            media.kind === 'internet' ? '国内网络图片' : '知识库图片'
                          ))
                            .fontSize(10)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(media.kind === 'internet' ? '#A25F44' : '#1F66B5')
                            .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                            .backgroundColor(media.kind === 'internet' ? '#FFF0E8' : '#EAF4FF')
                            .borderRadius(8)
                          Blank()
                          Text(this.tr('轻点放大'))
                            .fontSize(10)
                            .fontColor('#8796A8')
                        }
                        .width('100%')
                        this.knowledgeCardImage(media)
                        if (media.caption.length > 0) {
                          Text(this.trDynamic(media.caption))
                            .fontSize(12)
                            .fontWeight(FontWeight.Medium)
                            .fontColor('#24384E')
                        }
                        if (media.source.length > 0) {
                          Text(this.trDynamic(`图片：${media.source}`))
                            .fontSize(10)
                            .fontColor('#8796A8')
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                        }
                      }
                      .alignItems(HorizontalAlign.Start)
                      .width('78%')
                      .padding(8)
                      .margin({ left: 38 })
                      .backgroundColor('#FFFFFF')
                      .borderRadius(18)
                      .border({ width: 1, color: '#E6EEF7' })
                      .onClick(() => {
                        this.openMediaPreview(media);
                      })
                    }, (media: KnowledgeMedia) =>
                      media.asset_id ??
                      media.thumbnail_url ??
                      media.page_url ??
                      media.caption)
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                } else {
                  Row() {
                    Text(item.text)
                      .fontSize(11)
                      .lineHeight(17)
                      .fontColor('#8A654E')
                      .padding({ left: 10, right: 10, top: 7, bottom: 7 })
                      .backgroundColor('#FFF3EC')
                      .borderRadius(12)
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.Center)
                }
              }, (item: ChatItem) => item.id.toString())

              if (this.isStreaming || this.streamingText.length > 0) {
                Row({ space: 8 }) {
                  Text('AI')
                    .width(30)
                    .height(30)
                    .textAlign(TextAlign.Center)
                    .fontSize(9)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#1769A8')
                    .backgroundColor('#EAF5FF')
                    .borderRadius(10)
                  Text(this.streamingText.length > 0 ?
                    this.streamingText : this.tr('正在整理答案…'))
                    .fontSize(15)
                    .lineHeight(22)
                    .fontColor('#24384E')
                    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                    .backgroundColor('#FFFFFF')
                    .borderRadius(18)
                    .border({ width: 1, color: '#E6EEF7' })
                    .constraintSize({ maxWidth: '82%' })
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }

              if (this.lastUserText.length > 0 && !this.busy) {
                Row({ space: 8 }) {
                  Button(this.tr('修改上一问'))
                    .height(31)
                    .fontSize(11)
                    .fontColor('#1F66B5')
                    .backgroundColor('#EAF4FF')
                    .borderRadius(12)
                    .onClick(() => {
                      this.editLastQuestion();
                    })
                  Button(this.tr('重新回答'))
                    .height(31)
                    .fontSize(11)
                    .fontColor('#1F66B5')
                    .backgroundColor('#EAF4FF')
                    .borderRadius(12)
                    .onClick(() => {
                      this.retryLastQuestion();
                    })
                  Button(this.tr('不是这个意思'))
                    .height(31)
                    .fontSize(11)
                    .fontColor('#8A5A32')
                    .backgroundColor('#FFF3E8')
                    .borderRadius(12)
                    .onClick(() => {
                      this.rejectLastAnswer();
                    })
                }
                .width('100%')
                .justifyContent(FlexAlign.Start)
              }

              if (this.currentDelivery !== null || this.currentAudit !== null) {
                Row({ space: 10 }) {
              if (this.currentDelivery !== null) {
                Column({ space: 9 }) {
                  Row({ space: 8 }) {
                    Text(this.trDynamic(this.currentDelivery.title))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#17304C')
                      .layoutWeight(1)
                    Text(this.trDynamic(deliveryStatusLabel(
                      this.currentDelivery,
                      this.currentTask !== null ?
                        this.currentTask.revision :
                        this.currentDelivery.revision
                    )))
                      .fontSize(10)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#1F66B5')
                      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                      .backgroundColor('#E9F3FF')
                      .borderRadius(8)
                  }
                  .width('100%')

                  if (this.currentDelivery.journey !== undefined) {
                    ForEach(
                      [
                        this.currentJourney ??
                          this.currentDelivery.journey
                      ],
                      (journey: JourneyInfo) => {
                        this.journeyBlock(journey)
                      },
                      (journey: JourneyInfo) => this.journeyRenderKey(journey)
                    )
                  }

                  ForEach(this.currentDelivery.steps, (step: string, index: number) => {
                    Row({ space: 8 }) {
                      Text(this.trDynamic(`${index + 1}`))
                        .width(20)
                        .height(20)
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#FFFFFF')
                        .textAlign(TextAlign.Center)
                        .backgroundColor('#1F66B5')
                        .borderRadius(10)
                      Text(this.trDynamic(step))
                        .fontSize(12)
                        .lineHeight(18)
                        .fontColor('#41566D')
                        .layoutWeight(1)
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Top)
                  }, (step: string, index: number) => `${index}-${step}`)

                  if (this.currentDelivery.sources.length > 0) {
                    Column({ space: 3 }) {
                      Text(this.tr('来源'))
                        .fontSize(10)
                        .fontWeight(FontWeight.Bold)
                        .fontColor('#6F7F91')
                      ForEach(this.currentDelivery.sources, (source: DeliverySource) => {
                        if (source.kind === 'web' && source.url !== undefined) {
                          Column({ space: 2 }) {
                            Text(this.trDynamic(`联网 · ${source.title ?? source.site_name ?? '网页来源'}`))
                              .fontSize(10)
                              .lineHeight(14)
                              .fontColor('#1F66B5')
                              .onClick(() => {
                                if (source.url !== undefined) {
                                  this.openExternal(source.url);
                                }
                              })
                            Text(this.trDynamic(
                              `${source.site_name ?? ''}` +
                              `${source.accessed_at ? ` · 访问 ${source.accessed_at}` : ''}`
                            ))
                              .fontSize(10)
                              .lineHeight(12)
                              .fontColor('#617285')
                          }
                          .alignItems(HorizontalAlign.Start)
                          .width('100%')
                        } else {
                          Text(this.trDynamic(
                            source.file !== undefined
                              ? `${source.title ?? '资料'} · ${source.file}`
                              : (source.title ?? '本地知识资料')
                          ))
                            .fontSize(10)
                            .lineHeight(14)
                            .fontColor('#8290A0')
                        }
                      }, (source: DeliverySource, index: number) =>
                        `${index}-${source.kind ?? 'local'}-` +
                          `${source.url ?? source.file ?? source.title ?? ''}-` +
                          `${source.accessed_at ?? ''}-${source.published_at ?? ''}`)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .width('100%')
                  }

                  if (this.railQueryLink().length > 0) {
                    Button(this.tr('打开 12306 查询'))
                      .width('100%')
                      .height(38)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .backgroundColor('#1F66B5')
                      .borderRadius(12)
                      .onClick(() => {
                        this.openExternal(this.railQueryLink());
                      })
                    Text(this.tr(
                      '查询页会预填出发站、到达站和日期；' +
                        '余票和购票以 12306 页面为准。'
                    ))
                      .fontSize(10)
                      .lineHeight(14)
                      .fontColor('#617285')
                  }

                  Text(this.trDynamic(this.currentDelivery.truth_boundary))
                    .fontSize(10)
                    .lineHeight(14)
                    .fontColor('#617285')
                  Button(this.tr('复制交付卡'))
                    .height(34)
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#1F66B5')
                    .backgroundColor('#E9F3FF')
                    .onClick(() => {
                      this.copyDeliveryCard();
                    })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(this.currentAudit !== null ? 2 : 1)
                .padding(11)
                .backgroundColor('#F7FBFF')
                .borderRadius(18)
                .border({ width: 1, color: '#D7E7F7' })
              }

              if (this.currentAudit !== null) {
                Column({ space: 9 }) {
                  Row({ space: 8 }) {
                    Text(this.tr('审计摘要'))
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#17304C')
                    Text(this.tr(this.currentAudit.chain_status === 'OK' ?
                      '审计链 OK' : '审计链 BLOCKED'))
                      .fontSize(10)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.currentAudit.chain_status === 'OK' ?
                        '#2B7358' : '#B4443E')
                      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                      .backgroundColor(this.currentAudit.chain_status === 'OK' ?
                        '#EAF7F1' : '#FFECEA')
                      .borderRadius(8)
                    Blank()
                    Button(this.tr(this.showAuditDetails ? '收起' : '详情'))
                      .height(28)
                      .fontSize(10)
                      .fontColor('#5B7088')
                      .backgroundColor('#EEF4FA')
                      .onClick(() => {
                        this.showAuditDetails = !this.showAuditDetails;
                      })
                  }
                  .width('100%')
                  Text(this.trDynamic(
                    `任务第 ${this.currentAudit.task_revision} 版 · ` +
                    `${this.currentAudit.sources_count} 个来源 · ` +
                    `${displayProviderName(this.currentAudit.provider, false)}`
                  ))
                    .fontSize(11)
                    .lineHeight(17)
                    .fontColor('#5E7186')
                  if (this.showAuditDetails) {
                    Text(this.trDynamic(`允许能力：${this.currentAudit.allowed_capabilities.join('、')}`))
                      .fontSize(10)
                      .lineHeight(16)
                      .fontColor('#66788C')
                    Text(this.trDynamic(`动作：${this.currentAudit.action_status} · 权限：${this.currentAudit.permission_status}`))
                      .fontSize(10)
                      .lineHeight(16)
                      .fontColor('#66788C')
                    Text(this.trDynamic(`事件：${this.currentAudit.event_count} · 链头：${this.currentAudit.last_event_hash.length > 16 ?
                      this.currentAudit.last_event_hash.substring(0, 16) : this.currentAudit.last_event_hash}`))
                      .fontSize(10)
                      .lineHeight(16)
                      .fontColor('#66788C')
                    Text(this.trDynamic(this.currentAudit.truth_boundary))
                      .fontSize(10)
                      .lineHeight(14)
                      .fontColor('#617285')
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                .padding(10)
                .backgroundColor('#F8FBFD')
                .borderRadius(18)
                .border({ width: 1, color: '#DCE8F2' })
              }
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }

              if (this.routeTitle.length > 0) {
                Column({ space: 9 }) {
                  Row() {
                    Text(this.tr('路线建议'))
                      .fontSize(11)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#1F66B5')
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .backgroundColor('#E9F3FF')
                      .borderRadius(9)
                    Blank()
                    Text(this.trDynamic(`约 ${this.routeMinutes} 分钟`))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#1F66B5')
                  }
                  .width('100%')
                  Text(this.trDynamic(this.routeTitle))
                    .fontSize(18)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#15263A')
                  Text(this.trDynamic(this.routeStopsText))
                    .fontSize(13)
                    .lineHeight(21)
                    .fontColor('#44576D')
                  Text(this.trDynamic(this.routeBoundary))
                    .fontSize(10)
                    .lineHeight(16)
                    .fontColor('#8796A8')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(15)
                .backgroundColor('#FFFFFF')
                .borderRadius(18)
                .border({ width: 1, color: '#DDEAF8' })
              }

              if (this.pendingActionId.length > 0) {
                Column({ space: 10 }) {
                  Row({ space: 7 }) {
                    Text(this.tr('待确认'))
                      .fontSize(10)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#A25F44')
                      .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                      .backgroundColor('#FFF0E8')
                      .borderRadius(9)
                    Text(this.trDynamic(this.actionLabel))
                      .fontSize(15)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#15263A')
                  }
                  .width('100%')
                  Text(this.trDynamic(this.actionPreview))
                    .fontSize(13)
                    .lineHeight(20)
                    .fontColor('#55687C')
                  Row({ space: 9 }) {
                    Button(this.tr('确认'))
                      .layoutWeight(1)
                      .height(42)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#FFFFFF')
                      .backgroundColor('#1F66B5')
                      .enabled(!this.actionBusy)
                      .onClick(() => {
                        this.confirmAction();
                      })
                    Button(this.tr('先不'))
                      .layoutWeight(1)
                      .height(42)
                      .fontSize(14)
                      .fontColor('#66768A')
                      .backgroundColor('#F1F5F9')
                      .enabled(!this.actionBusy)
                      .onClick(() => {
                        this.cancelAction();
                      })
                  }
                  .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(15)
                .backgroundColor('#FFFBF7')
                .borderRadius(18)
                .border({ width: 1, color: '#F2DACE' })
              }

              if (this.receiptStatus.length > 0) {
                Column({ space: 9 }) {
                  Text(this.tr(
                    this.receiptStatus === 'PREPARED' ? '地图入口已准备好' : '动作回执'
                  ))
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#1E6B50')
                  Text(this.receiptMessage)
                    .fontSize(13)
                    .lineHeight(20)
                    .fontColor('#4F6A60')
                  ForEach(this.receiptLinks, (link: ExternalLink) => {
                    Button(link.label)
                      .width('100%')
                      .height(40)
                      .fontSize(13)
                      .fontColor('#1F66B5')
                      .backgroundColor('#E9F3FF')
                      .onClick(() => {
                        this.openExternal(link.url);
                      })
                  }, (link: ExternalLink) => link.url)
                }
                .alignItems(HorizontalAlign.Start)
                .width('100%')
                .padding(15)
                .backgroundColor('#F4FBF8')
                .borderRadius(18)
                .border({ width: 1, color: '#D8EDE4' })
              }
            }

            if (this.errorText.length > 0) {
              Row({ space: 8 }) {
                Text('!')
                  .width(22)
                  .height(22)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#B4443E')
                  .textAlign(TextAlign.Center)
                  .backgroundColor('#FFE9E7')
                  .borderRadius(11)
                Text(this.trDynamic(this.errorText))
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor('#8E413C')
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(11)
              .backgroundColor('#FFF4F3')
              .borderRadius(14)
            }
          }
          .width('100%')
          .padding({ bottom: 8 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.tr('语音代答'))
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor('#607184')
            Toggle({ type: ToggleType.Switch, isOn: this.voiceReplyEnabled })
              .selectedColor('#1F66B5')
              .onChange((value: boolean) => {
                this.voiceReplyEnabled = value;
                if (!value) {
                  this.speech?.stopSpeaking();
                }
              })
            Blank()
            if (this.speaking) {
              Button(this.tr('停止播报'))
                .height(44)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#B4443E')
                .backgroundColor('#FFECEA')
                .onClick(() => {
                  this.speech?.stopSpeaking();
                })
            } else if (this.isStreaming) {
              Button(this.tr('停止生成'))
                .height(44)
                .fontSize(11)
                .fontColor('#A06145')
                .backgroundColor('#FFF1EA')
                .onClick(() => {
                  this.stopGeneration();
                })
            } else {
              Text(this.tr(this.listening ? '正在听 · 松开即发送' : '轻触说话'))
                .fontSize(10)
                .fontColor(this.listening ? '#1F66B5' : '#617285')
            }
            if (this.sessionState === 'INTERRUPTED') {
              Button(this.tr('继续刚才任务'))
                .height(44)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F66B5')
                .backgroundColor('#EAF4FF')
                .onClick(() => {
                  this.resumeConversation();
                })
            }
          }
          .width('100%')

          Row({ space: 9 }) {
            TextArea({
              text: this.inputText,
              placeholder: this.tr('想去哪儿、吃什么？')
            })
              .layoutWeight(1)
              .height(54)
              .fontSize(14)
              .fontColor('#15263A')
              .placeholderColor('#617285')
              .backgroundColor('#F4F7FA')
              .borderRadius(16)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .enabled(this.assistantReady())
              .onChange((value: string) => {
                this.inputText = value;
              })
            Button(this.tr(this.listening ? '松开' :
              ((this.isStreaming || this.speaking) ? '打断' : '说话')))
              .width(72)
              .height(54)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F66B5')
              .backgroundColor(this.listening ? '#CDE6FF' : '#EAF4FF')
              .borderRadius(18)
              .padding(0)
              .enabled(this.assistantReady())
              .onTouch((event: TouchEvent) => {
                if (event.type === TouchType.Down) {
                  this.beginVoiceInput();
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.finishVoiceInput();
                }
              })
            Button(this.tr('发送'))
              .width(68)
              .height(54)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .backgroundColor(this.assistantReady() ? '#1F66B5' : '#AEBBBF')
              .borderRadius(18)
              .enabled(this.assistantReady())
              .onClick(() => {
                this.submitText();
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor('#FDFDFC')
        .borderRadius(20)
        .border({ width: 1, color: '#E2E7EC' })
        .shadow({ radius: 14, color: '#0D102A43', offsetX: 0, offsetY: 5 })
        .opacity(this.entranceStage >= 3 ? 1 : 0)
        .translate({ y: this.entranceStage >= 3 ? 0 : 14 })
        .animation({ duration: 520, curve: Curve.EaseOut })
      }
      .padding({ left: 14, right: 14, top: 8, bottom: 10 })
      .width('100%')
      .height('100%')
      .backgroundColor('#F8F8F5')

      if (this.showCapabilityPanel) {
        this.capabilityPanel()
      }

      if (this.showSettingsDrawer) {
        this.settingsDrawer()
      }

      if (this.previewMedia !== null) {
        this.mediaPreviewOverlay()
      }

      if (this.showEntranceOverlay) {
        Column({ space: 10 }) {
          Text('AI')
            .width(118)
            .height(118)
            .textAlign(TextAlign.Center)
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor('#1769A8')
            .backgroundColor('#EAF5FF')
            .borderRadius(38)
            .border({ width: 1, color: '#BFDDF4' })
          Text(this.tr('城市 AI 接待员'))
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor('#15263A')
          Text(this.tr('陪你看城，也陪你过日子'))
            .fontSize(12)
            .fontColor('#5F7084')
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')
        .height('100%')
        .backgroundColor('#F8F8F5')
        .opacity(this.entranceOverlayOpacity)
        .zIndex(50)
        .animation({ duration: 260, curve: Curve.EaseInOut })
      }

      if (this.showAmapPanel) {
        AmapMapPanel({
          latitude: this.currentLatitude,
          longitude: this.currentLongitude,
          initialAddress: this.locationText,
          accuracy: this.currentAccuracy,
          onNeedLocation: (): void => {
            if (!this.liveLocationEnabled && !this.liveLocationStarting) {
              this.locationStartedForMap = true;
              this.toggleLiveLocation(true);
            }
          },
          onClose: (): void => {
            this.showAmapPanel = false;
            if (this.locationStartedForMap) {
              this.stopLiveLocation();
            }
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
