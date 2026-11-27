"use strict";

const state = {
  sessionId: null,
  socket: null,
  sequence: 0,
  reconnectAttempts: 0,
  reconnectTimer: null,
  manualClose: false,
  sessionRecoveryBusy: false,
  connection: "connecting",
  sessionState: "IDLE",
  generationActive: false,
  interruptRequested: false,
  stream: null,
  actionBusy: false,
  pendingAction: null,
  lastAudit: null,
  currentProvider: "",
  sessionCards: new Map(),
  currentPosition: null,
  locationWatchId: null,
  realtimeLocation: false,
  locating: false,
  lastSentAt: 0,
  lastSentPosition: null,
  pairingRequired: false,
  pairingBusy: false,
  listening: false,
  recognition: null,
  recognitionTranscript: "",
  speechUtterance: null,
  speaking: false,
  voiceReplyEnabled: false,
  languageMode: "zh-CN",
  lastTurnTime: null,
  lastUserText: "",
  capabilitiesOpen: false,
  settingsOpen: false,
  toastTimer: null,
  entranceTimer: null,
  noticeKeys: new Set(),
  lastEventSignature: "",
  lastEventAt: 0,
  providerStatus: null,
  providerBusy: false,
  webSearchStatus: null,
  webSearchBusy: false,
  sessionActionBusy: false,
};

const demoMode =
  location.pathname === "/demo" ||
  new URLSearchParams(location.search).get("demo") === "1";

const SpeechRecognition =
  window.SpeechRecognition || window.webkitSpeechRecognition || null;
const supportsSpeechSynthesis = "speechSynthesis" in window;

const localMedia = Object.freeze({
  knowledge_yangtze_bridges: "/assets/media/knowledge_yangtze_bridges.jpg",
  knowledge_jianghan_customs: "/assets/media/knowledge_jianghan_customs.jpg",
  knowledge_yellow_crane: "/assets/media/knowledge_yellow_crane.jpg",
  knowledge_east_lake: "/assets/media/knowledge_east_lake.jpg",
  knowledge_hubei_museum: "/assets/media/knowledge_hubei_museum.jpg",
  knowledge_community_zhiminli:
    "/assets/media/knowledge_community_zhiminli.jpg",
  knowledge_community_building:
    "/assets/media/knowledge_community_building.jpg",
});

const sessionStateLabels = Object.freeze({
  IDLE: "待命",
  LISTENING: "正在听",
  THINKING: "思考中",
  SPEAKING: "回复中",
  WAITING_CONFIRMATION: "待确认",
  EXECUTING: "执行中",
  COLLECTING: "需要补充",
  NEEDS_EVIDENCE: "无法核验",
  COMPLETE: "已完成",
  REFUSED: "未执行",
  STOPPED: "已停止",
  UNAUDITED_LOCAL: "仅本地、未审计",
  INTERRUPTED: "已暂停",
  ERROR: "异常",
});

const uiTranslationPairs = [
  ["城市 AI 接待员", "City AI Receptionist"],
  ["陪你看城，也陪你过日子", "A city companion for exploring and everyday life"],
  ["陪你看城、找路、过日子", "Explore the city, find your way, live well"],
  ["本地确定性", "Local deterministic"],
  ["本地模式", "Local mode"],
  [
    "暂未搭载 DeepSeek API Key。本地知识、路线和地图仍可使用。",
    "DeepSeek API Key is not included. Local knowledge, routes and maps remain available.",
  ],
  ["配置 Key", "Configure Key"],
  ["正在连接", "Connecting"],
  ["待命", "Ready"],
  ["需要补充", "Needs more details"],
  ["无法核验", "Could not verify"],
  ["需要补充信息", "Needs more information"],
  ["修改上一问", "Edit previous question"],
  ["重新回答", "Answer again"],
  ["不是这个意思", "That is not what I meant"],
  ["本地降级", "Local fallback"],
  ["本地安全改写", "Local safety rewrite"],
  ["接待台", "Reception desk"],
  ["新会话", "New session"],
  ["开启新会话并保留旧会话记录", "Start a new session and keep the previous record"],
  ["能力", "Capabilities"],
  ["设置", "Settings"],
  ["能力与技术链", "Capabilities & stack"],
  ["只展示已实现的用户能力与真实运行边界", "Implemented user capabilities and operating boundaries"],
  ["一条连续任务链", "One continuous task chain"],
  ["理解 → 判断 → 规划 → 动作确认 → 审计 → 交付", "Understand → decide → plan → confirm → audit → deliver"],
  ["城市讲解、路线、工具调用和审计不是分散按钮，它们在同一条任务里共享 上下文、约束和交付状态。", "City guidance, routes, tools and audit are not isolated buttons. They share context, constraints and delivery state in one task."],
  ["实时能力状态", "Live capability status"],
  ["来自当前连接、模型、搜索、地图和定位状态", "Based on current connection, model, search, map and location state"],
  ["本地核心", "On-device core"],
  ["当前时间", "Current time"],
  ["每轮实时时间", "Per-turn current time"],
  ["消息发送时间", "Message timestamp"],
  ["模型适配器", "Model adapter"],
  ["高德地图", "AMap"],
  ["前台随行定位", "Foreground live location"],
  ["现在就能试", "Try it now"],
  ["直接进入同一条任务链，不进入固定脚本页", "Enter the same task chain, not a fixed script page"],
  ["武汉讲解", "Wuhan guide"],
  ["社区与赛事", "SPU & SAIG"],
  ["动态路线", "Dynamic route"],
  ["天气重排", "Weather replan"],
  ["能力分组", "Capability groups"],
  ["用户能力、判断治理、现场交互与本机工具", "User capabilities, judgment, live interaction and on-device tools"],
  ["城市接待", "City reception"],
  ["武汉讲解与图片、数命 SPU、SAIG、短时/全天路线、动态重规划、 天气关怀、餐饮/逛街/POI、酒店/火车/航班公开候选。", "Wuhan guidance and images, Shuming SPU, SAIG, short/full-day routes, dynamic replanning, weather-aware care, dining/shopping/POIs and public hotel/train/flight candidates."],
  ["对话与现场", "Conversation & context"],
  ["文字和中英模式、语音代答、长短双路输出、停止播报/生成、 上下文、会话恢复、前台随行定位。", "Text and Chinese/English modes, voice reply, detailed text with short speech, stop speech/generation, context, session recovery and foreground live location."],
  ["判断、执行与审计", "Judgment, action & audit"],
  ["必要澄清、任务版本修订、约束重排、动作确认/取消、来源与访问时间、 真值边界、可观察过程、审计摘要和可复制交付卡。", "Necessary clarification, task revision, constraint replanning, action confirm/cancel, sources and visit times, truth boundaries, observable process, audit summary and copyable delivery."],
  ["本机数据与工具", "On-device data & tools"],
  ["DeepSeek 可选适配、高德 LBS、Open-Meteo、Bing RSS 免 Key 搜索、 国内网络图片、本地知识与路线商户索引。", "Optional DeepSeek adapter, AMap LBS, Open-Meteo, Bing RSS keyless search, domestic web images, and on-device knowledge/route/merchant indexes."],
  ["技术链路", "Technical chain"],
  ["每一步都有产品入口或运行合同", "Every stage has a product entry point or runtime contract"],
  ["输入与现场", "Input and context"],
  ["文字、语音、前台定位、联网开关和图片预览。", "Text, voice, foreground location, web search switch and image preview."],
  ["可用", "Ready"],
  ["本地任务内核", "On-device task core"],
  ["意图分类、上下文、知识/路线/商户索引和检查点恢复。", "Intent routing, context, knowledge/route/merchant indexes and checkpoint recovery."],
  ["判断与规划", "Judgment and planning"],
  ["必要澄清、约束重排、任务修订、动作门禁和交付自检。", "Necessary clarification, constraint replanning, task revision, action gate and delivery checks."],
  ["DeepSeek 可选；未配置时保留本地确定性模式。", "Optional DeepSeek. Local deterministic mode remains available when it is not configured."],
  ["条件可用", "Conditional"],
  ["工具与外部数据", "Tools and external data"],
  ["高德、Open-Meteo、Bing RSS、国内图片和公开旅行网页。", "AMap, Open-Meteo, Bing RSS, domestic images and public travel pages."],
  ["审计与交付", "Audit and delivery"],
  ["来源、时效、回执、审计摘要和可复制交付卡。", "Sources, freshness, receipts, audit summary and copyable delivery."],
  ["当前明确不启用", "Explicitly disabled"],
  ["未实现能力不进入产品主路径", "Unimplemented capabilities stay outside the product path"],
  ["边界", "Boundary"],
  ["后台定位、英文离线语音识别、真实来电身份读取、自动下单/支付/叫车、 酒店/12306/航司库存接口、未授权网页操作。", "Background location, English offline ASR, caller identity, automatic orders/payments/rides, hotel/12306/airline inventory and unauthorized web actions."],
  ["完整能力清单", "Complete capability inventory"],
  ["只列当前手机端和 Windows 端真实存在的能力", "Only capabilities present in the current phone and Windows products"],
  ["除特别标注外均为双端能力；“仅手机”或“仅电脑”表示另一端没有对应入口。", "Unless marked otherwise, capabilities exist on both ends. Phone-only or Windows-only means the other end has no matching entry."],
  ["城市接待 · 双端", "City reception · both"],
  ["对话与现场 · 双端", "Conversation & context · both"],
  ["判断、执行与审计 · 双端", "Judgment, action & audit · both"],
  ["本机数据与服务", "On-device data & services"],
  ["电脑端专用", "Windows only"],
  ["双端", "Both"],
  ["仅手机", "Phone only"],
  ["仅电脑", "Windows only"],
  ["武汉讲解", "Wuhan guide"],
  ["数命 SPU 社区", "Shuming SPU community"],
  ["SAIG 与 SPU 知识", "SAIG and SPU knowledge"],
  ["短时与全天路线", "Short and full-day routes"],
  ["动态重规划", "Dynamic replanning"],
  ["天气与场景关怀", "Weather and contextual care"],
  ["餐饮、逛街与周边 POI", "Dining, shopping and nearby POIs"],
  ["酒店、火车与航班候选", "Hotel, train and flight candidates"],
  ["知识图片与联网补图", "Knowledge and web images"],
  ["详细正文与短口播", "Detailed text and short speech"],
  ["停止播报与停止生成", "Stop speech and generation"],
  ["中文语音输入", "Chinese voice input"],
  ["上下文与重启恢复", "Context and restart recovery"],
  ["中文 / English 模式", "Chinese / English mode"],
  ["拟人化表情与情绪边界", "Friendly expression with emotion boundaries"],
  ["前台随行定位", "Foreground live location"],
  ["澄清与约束重排", "Clarification and constraint handling"],
  ["同一任务修订", "Task revision"],
  ["动作确认与取消", "Action confirmation and cancellation"],
  ["可观察执行过程", "Observable execution process"],
  ["来源、时效与真值边界", "Sources, freshness and truth boundaries"],
  ["审计摘要与交付卡", "Audit summary and delivery card"],
  ["本地知识与路线索引", "On-device knowledge and route index"],
  ["高德地图、定位与 POI", "AMap map, location and POIs"],
  ["Bing RSS 免 Key 联网搜索", "Bing RSS keyless web search"],
  ["可选电脑 Host", "Optional computer Host"],
  ["访客与接待工作台", "Visitor and reception workbench"],
  ["位", "LOC"],
  ["随行定位未开启", "Live location is off"],
  ["按需开启", "Enable when needed"],
  ["打开定位后，接待员才能结合当前位置讲解和排路线。", "Turn on location so the receptionist can provide local guidance and routes."],
  ["地图", "Map"],
  ["临时接入", "Temporary access"],
  ["连接一次性 Host", "Connect to a one-time Host"],
  ["请输入 Host 启动时显示的一次性配对码。", "Enter the one-time pairing code shown when the Host starts."],
  ["配对", "Pair"],
  ["SAIG 2026 · 城市服务演示", "SAIG 2026 · City Service Demo"],
  ["和这座城市，", "Take your time"],
  ["好好走一程", "through this city"],
  ["一处街巷，一段江风。我来陪你慢慢讲。", "A lane, a river breeze. I will guide you at your pace."],
  ["城市接待员", "City receptionist"],
  ["武汉", "Wuhan"],
  ["城市讲解", "City guide"],
  ["社区", "Community"],
  ["数命 SPU", "Shuming SPU"],
  ["路线", "Route"],
  ["90 分钟", "90 minutes"],
  ["赛题说明", "Challenge guide"],
  ["语音代答", "Voice reply"],
  ["接待员准备中", "Receptionist is getting ready"],
  ["停止播报", "Stop speaking"],
  ["继续刚才任务", "Resume task"],
  ["说话", "Speak"],
  ["发送", "Send"],
  ["停止", "Stop"],
  ["本地核心、定位与运行状态", "Local core, location and runtime status"],
  ["关闭", "Close"],
  ["随行定位", "Live location"],
  ["未开启", "Off"],
  ["等待定位", "Waiting for location"],
  ["默认关闭，避免后台持续消耗；打开顶部开关即可随行更新。", "Off by default to avoid background usage. Turn on the top switch for live updates."],
  ["仅本次定位", "Locate once"],
  ["模拟位置", "Mock location"],
  ["浏览器只提供经纬度和精度。页面不会把近似坐标伪装成街道名。", "The browser only provides coordinates and accuracy. Approximate coordinates are not presented as a street address."],
  ["界面与回复语言", "Interface and response language"],
  ["中文回复", "Chinese"],
  ["切换后，页面、接待员正文和语音使用同一种语言。默认中文； 英文回答需要已启用模型。", "The interface, reply text and voice follow the selected language. Chinese is the default. English replies require an enabled model."],
  ["电脑 Host", "Computer Host"],
  ["知识、规划、动作与审计由本机提供", "Knowledge, planning, actions and audit run locally"],
  ["会话数据", "Session data"],
  ["新会话保留旧记录；清除会删除当前会话数据", "New sessions keep old records; clear deletes the current session data"],
  ["本机", "Local"],
  ["清除当前会话数据", "Delete current session data"],
  ["不会删除模型 Key、语言设置或其他会话。", "Model keys, language settings and other sessions are not deleted."],
  ["连接中", "Connecting"],
  ["连接", "Connection"],
  ["未连接", "Disconnected"],
  ["模型", "Model"],
  ["等待回执", "Waiting"],
  ["会话", "Session"],
  ["初始化中", "Initializing"],
  ["审计链", "Audit chain"],
  ["等待审计", "Waiting for audit"],
  ["读取中", "Reading"],
  ["正在读取 Provider 状态。", "Reading provider status."],
  ["正在读取搜索状态。", "Reading search status."],
  ["测试连接", "Test connection"],
  ["保存并启用", "Save and enable"],
  ["切回本地", "Use local"],
  ["联网搜索", "Web search"],
  ["博查", "Bocha"],
  ["测试搜索", "Test search"],
  ["关闭联网", "Disable web"],
  ["最多搜索 5 个候选、读取 2 个公开网页；网页内容按不可信资料处理。", "Search up to 5 candidates and read 2 public pages. Web content is treated as untrusted."],
  ["动作边界", "Action boundary"],
  ["所有外部动作都需要单独确认", "Every external action requires separate confirmation"],
  ["只准备，不代办", "Prepare only"],
  ["最近事件", "Recent events"],
  ["只记录可观察状态，不展示模型隐藏思维链", "Observable status only. Hidden reasoning is not shown."],
  ["图片预览", "Image preview"],
  ["打开原始来源", "Open original source"],
  ["输入消息", "Message"],
  ["正在听", "Listening"],
  ["思考中", "Thinking"],
  ["回复中", "Responding"],
  ["待确认", "Awaiting confirmation"],
  ["执行中", "Executing"],
  ["已完成", "Completed"],
  ["已暂停", "Paused"],
  ["异常", "Error"],
  ["Host 已连接", "Host connected"],
  ["已连接", "Connected"],
  ["Host 尚未连接", "Host is not connected"],
  ["待命", "Ready"],
  ["本地确定性", "Local deterministic"],
  ["DeepSeek 接入", "DeepSeek connection"],
  ["当前使用本地确定性讲解；配置 Key 后可切换到 DeepSeek。", "Local deterministic mode is active. Add a key to switch to DeepSeek."],
  ["不可用", "Unavailable"],
  ["无法读取 Provider 状态。", "Unable to read provider status."],
  ["未配置", "Not configured"],
  ["启动环境", "Startup environment"],
  ["本次进程", "Current process"],
  ["测试注入", "Test injection"],
  ["输入 Key 后测试或保存；不会写入浏览器", "Enter a key to test or save. It is not stored in the browser."],
  ["保存 Key", "Save key"],
  ["清除", "Clear"],
  ["Key 仅在当前 Host 进程内存中存在，重启后需重新输入；不会写入本项目文件。", "The key exists only in the current Host process memory. Re-enter it after restart. It is not written to project files."],
  ["Bing RSS 免 Key", "Bing RSS (no key)"],
  ["Bing RSS 免 Key 模式不需要填写", "No key is required for Bing RSS"],
  ["请先选择博查或 Tavily，并保存 Search API Key。", "Select Bocha or Tavily first, then save a Search API key."],
  ["当前浏览器不支持语音识别，请直接输入。", "This browser does not support speech recognition. Please type your message."],
  ["刷新", "Refresh"],
];

const uiToEnglish = new Map(uiTranslationPairs);
const uiToChinese = new Map(
  uiTranslationPairs.map(([zh, en]) => [en, zh]),
);

const el = {
  appFrame: document.querySelector("#appFrame"),
  entranceOverlay: document.querySelector("#entranceOverlay"),
  modelBadge: document.querySelector("#modelBadge"),
  connectionState: document.querySelector("#connectionState"),
  sessionState: document.querySelector("#sessionState"),
  newSessionButton: document.querySelector("#newSessionButton"),
  settingsButton: document.querySelector("#settingsButton"),
  locationTitle: document.querySelector("#locationTitle"),
  locationMode: document.querySelector("#locationMode"),
  locationDetail: document.querySelector("#locationDetail"),
  locationMeta: document.querySelector("#locationMeta"),
  mapButton: document.querySelector("#mapButton"),
  modelNotice: document.querySelector("#modelNotice"),
  modelNoticeSettings: document.querySelector("#modelNoticeSettings"),
  realtimeToggle: document.querySelector("#realtimeToggle"),
  pairPanel: document.querySelector("#pairPanel"),
  pairInput: document.querySelector("#pairInput"),
  pairButton: document.querySelector("#pairButton"),
  pairDetail: document.querySelector("#pairDetail"),
  conversationViewport: document.querySelector("#conversationViewport"),
  messages: document.querySelector("#messages"),
  welcomeCard: document.querySelector("#welcomeCard"),
  messageInput: document.querySelector("#messageInput"),
  inputStatus: document.querySelector("#inputStatus"),
  speechStopButton: document.querySelector("#speechStopButton"),
  resumeButton: document.querySelector("#resumeButton"),
  micButton: document.querySelector("#micButton"),
  sendButton: document.querySelector("#sendButton"),
  stopButton: document.querySelector("#stopButton"),
  voiceReplyToggle: document.querySelector("#voiceReplyToggle"),
  languageModeSelect: document.querySelector("#languageModeSelect"),
  languageModeStatus: document.querySelector("#languageModeStatus"),
  capabilitiesButton: document.querySelector("#capabilitiesButton"),
  capabilitiesBackdrop: document.querySelector("#capabilitiesBackdrop"),
  capabilitiesDrawer: document.querySelector("#capabilitiesDrawer"),
  capabilitiesClose: document.querySelector("#capabilitiesClose"),
  capabilityCoreStatus: document.querySelector("#capabilityCoreStatus"),
  capabilityTimeStatus: document.querySelector("#capabilityTimeStatus"),
  capabilityModelStatus: document.querySelector("#capabilityModelStatus"),
  capabilitySearchStatus: document.querySelector("#capabilitySearchStatus"),
  capabilityMapStatus: document.querySelector("#capabilityMapStatus"),
  capabilityLocationStatus: document.querySelector("#capabilityLocationStatus"),
  settingsBackdrop: document.querySelector("#settingsBackdrop"),
  settingsDrawer: document.querySelector("#settingsDrawer"),
  settingsClose: document.querySelector("#settingsClose"),
  settingsLocationStatus: document.querySelector("#settingsLocationStatus"),
  settingsLocationAddress: document.querySelector(
    "#settingsLocationAddress",
  ),
  settingsLocationDetail: document.querySelector("#settingsLocationDetail"),
  settingsLocateButton: document.querySelector("#settingsLocateButton"),
  settingsMockButton: document.querySelector("#settingsMockButton"),
  settingsCoreStatus: document.querySelector("#settingsCoreStatus"),
  settingsConnection: document.querySelector("#settingsConnection"),
  settingsModel: document.querySelector("#settingsModel"),
  settingsSession: document.querySelector("#settingsSession"),
  settingsAudit: document.querySelector("#settingsAudit"),
  settingsNewSessionButton: document.querySelector("#settingsNewSessionButton"),
  settingsClearSessionButton: document.querySelector(
    "#settingsClearSessionButton",
  ),
  sessionDataFeedback: document.querySelector("#sessionDataFeedback"),
  providerDetail: document.querySelector("#providerDetail"),
  providerBadge: document.querySelector("#providerBadge"),
  providerKeyInput: document.querySelector("#providerKeyInput"),
  providerTestButton: document.querySelector("#providerTestButton"),
  providerSaveButton: document.querySelector("#providerSaveButton"),
  providerClearButton: document.querySelector("#providerClearButton"),
  providerFeedback: document.querySelector("#providerFeedback"),
  webSearchDetail: document.querySelector("#webSearchDetail"),
  webSearchBadge: document.querySelector("#webSearchBadge"),
  webSearchProvider: document.querySelector("#webSearchProvider"),
  webSearchKeyInput: document.querySelector("#webSearchKeyInput"),
  webSearchTestButton: document.querySelector("#webSearchTestButton"),
  webSearchSaveButton: document.querySelector("#webSearchSaveButton"),
  webSearchDisableButton: document.querySelector("#webSearchDisableButton"),
  webSearchFeedback: document.querySelector("#webSearchFeedback"),
  eventLog: document.querySelector("#eventLog"),
  mediaPreview: document.querySelector("#mediaPreview"),
  previewTitle: document.querySelector("#previewTitle"),
  previewSource: document.querySelector("#previewSource"),
  previewImage: document.querySelector("#previewImage"),
  previewCaption: document.querySelector("#previewCaption"),
  previewPageLink: document.querySelector("#previewPageLink"),
  previewClose: document.querySelector("#previewClose"),
  toast: document.querySelector("#toast"),
};

function textValue(value, fallback = "") {
  return typeof value === "string" ? value : fallback;
}

function applyUiLanguage(mode) {
  const translations = mode === "en" ? uiToEnglish : uiToChinese;
  const walker = document.createTreeWalker(
    document.body,
    NodeFilter.SHOW_TEXT,
  );
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  for (const node of nodes) {
    const parent = node.parentElement;
    if (
      !parent ||
      parent.closest(
        ".assistant-bubble, .user-bubble, .system-message, textarea, script, style",
      )
    ) {
      continue;
    }
    const original = node.nodeValue || "";
    const trimmed = original.trim();
    const normalized = trimmed.replace(/\s+/g, " ");
    const translated =
      translations.get(trimmed) || translations.get(normalized);
    if (translated) node.nodeValue = original.replace(trimmed, translated);
  }
  for (const element of document.querySelectorAll(
    "[placeholder], [aria-label], [title]",
  )) {
    for (const attribute of ["placeholder", "aria-label", "title"]) {
      const value = element.getAttribute(attribute);
      if (!value) continue;
      const normalized = value.trim().replace(/\s+/g, " ");
      const translated =
        translations.get(value.trim()) || translations.get(normalized);
      if (translated) element.setAttribute(attribute, translated);
    }
  }
  document.documentElement.lang = mode === "en" ? "en" : "zh-CN";
  document.title =
    mode === "en" ? "City AI Receptionist" : "城市 AI 接待员";
  if (el.languageModeStatus) {
    el.languageModeStatus.textContent = mode === "en" ? "English" : "中文";
  }
  renderCapabilityStatuses();
}

function setLanguageMode(mode) {
  state.languageMode = mode === "en" ? "en" : "zh-CN";
  el.languageModeSelect.value = state.languageMode;
  applyUiLanguage(state.languageMode);
}

function translateUiMessage(message) {
  const value = textValue(message);
  const translations =
    state.languageMode === "en" ? uiToEnglish : uiToChinese;
  return translations.get(value.trim()) || value;
}

function normalizeDisplayText(value) {
  let text = textValue(value).replace(/\r\n?/g, "\n");
  text = text.replace(/\*\*([\s\S]*?)\*\*/g, "$1");
  text = text.replace(/__([\s\S]*?)__/g, "$1");
  text = text.replace(/`([^`]*)`/g, "$1");
  const lines = text.split("\n").map((line) => {
    let valueLine = line.trim();
    valueLine = valueLine.replace(/^#{1,6}\s*/, "");
    valueLine = valueLine.replace(/^[-*+]\s+/, "• ");
    return valueLine;
  });
  return lines.join("\n").replace(/\n{3,}/g, "\n\n").trim();
}

function finiteNumber(value) {
  return typeof value === "number" && Number.isFinite(value);
}

function make(tag, options = {}) {
  const node = document.createElement(tag);
  if (options.className) node.className = options.className;
  if (options.text !== undefined) node.textContent = String(options.text);
  if (options.title) node.title = options.title;
  if (options.type) node.type = options.type;
  if (options.attributes) {
    for (const [name, value] of Object.entries(options.attributes)) {
      if (value !== undefined && value !== null) {
        node.setAttribute(name, String(value));
      }
    }
  }
  return node;
}

function setText(node, value, fallback = "") {
  node.textContent = textValue(value, fallback);
}

function socketReady() {
  return state.socket?.readyState === WebSocket.OPEN;
}

function providerDisplayName(provider) {
  const rawValue = textValue(provider, "本地模式");
  if (["deterministic", "local-deterministic"].includes(rawValue)) {
    return "本地模式";
  }
  if (["local-fallback", "local-audit-fallback"].includes(rawValue)) {
    return "本地降级";
  }
  if (rawValue === "local-guard") {
    return "本地安全改写";
  }
  if (rawValue === "deepseek-flash") {
    return "DeepSeek";
  }
  return rawValue;
}

function setModel(provider, degraded = false) {
  const value = providerDisplayName(provider);
  state.currentProvider = value;
  const label = degraded && !value.includes("降级")
    ? `${value} · 降级`
    : value;
  el.modelBadge.textContent = label;
  el.settingsModel.textContent = label;
}

function setConnection(mode, label) {
  state.connection = mode;
  const classes = {
    ready: "",
    connecting: "is-connecting",
    offline: "is-offline",
    error: "is-error",
  };
  el.connectionState.className =
    `pill pill-connection ${classes[mode] || ""}`.trim();
  el.connectionState.textContent = label;
  el.settingsConnection.textContent = label;
  el.settingsCoreStatus.textContent =
    mode === "ready" ? "已连接" : mode === "connecting" ? "连接中" : "未连接";
  el.settingsCoreStatus.className =
    mode === "ready"
      ? "settings-badge safe"
      : mode === "connecting"
        ? "settings-badge"
        : "settings-badge blocked";
  syncControls();
}

function setSessionState(value) {
  const normalized = textValue(value, "IDLE").toUpperCase();
  state.sessionState = normalized;
  el.sessionState.textContent =
    sessionStateLabels[normalized] || normalized.replaceAll("_", " ");
  el.settingsSession.textContent =
    `${sessionStateLabels[normalized] || normalized} · ${normalized}`;
  syncControls();
}

function setGenerating(active, requested = false) {
  state.generationActive = Boolean(active);
  state.interruptRequested = requested;
  el.stopButton.textContent = requested ? "正在停止…" : "停止";
  syncControls();
}

function syncControls() {
  const connected = Boolean(state.sessionId && socketReady());
  const hasText = Boolean(el.messageInput.value.trim());
  const generating = state.generationActive;
  const interrupted = state.sessionState === "INTERRUPTED";
  const geolocationSupported = Boolean(navigator.geolocation);

  el.sendButton.disabled = !connected || !hasText || generating;
  el.sendButton.hidden = generating;
  el.stopButton.hidden = !generating;
  el.stopButton.disabled = state.interruptRequested;
  el.micButton.disabled = !connected || generating || !SpeechRecognition;
  el.micButton.textContent = state.listening ? "正在听" : "说话";
  el.micButton.classList.toggle("is-listening", state.listening);
  el.micButton.title = SpeechRecognition
    ? state.listening
      ? "再次点击结束并发送"
      : "点击开始语音输入"
    : "当前浏览器不支持语音识别";

  el.resumeButton.hidden = !connected || generating || !interrupted;
  el.realtimeToggle.disabled = !geolocationSupported || state.locating;
  el.settingsLocateButton.disabled =
    !connected || !geolocationSupported || state.locating || state.realtimeLocation;
  el.settingsLocateButton.textContent = state.locating
    ? "正在获取位置…"
    : "仅本次定位";
  el.settingsMockButton.disabled = state.locating;
  el.mapButton.disabled = !state.currentPosition;
  el.voiceReplyToggle.disabled = !supportsSpeechSynthesis;
  el.speechStopButton.hidden = !state.speaking;
  el.pairButton.disabled =
    state.pairingBusy || el.pairInput.value.trim().length < 12;
  el.pairButton.textContent = state.pairingBusy ? "配对中…" : "配对";
  el.pairInput.disabled = state.pairingBusy;
  el.newSessionButton.disabled = !connected || state.sessionActionBusy;
  el.settingsNewSessionButton.disabled =
    !connected || state.sessionActionBusy;
  el.settingsClearSessionButton.disabled =
    !connected || state.sessionActionBusy;
  const providerHasKey = el.providerKeyInput.value.trim().length >= 16;
  const providerSource = state.providerStatus?.source || "none";
  el.providerKeyInput.disabled = state.providerBusy;
  el.providerTestButton.disabled =
    state.providerBusy || !connected || !providerHasKey;
  el.providerSaveButton.disabled =
    state.providerBusy || !connected || !providerHasKey;
  el.providerClearButton.disabled =
    state.providerBusy || !connected || providerSource === "none";
  const webSearchProvider =
    el.webSearchProvider.value === "tavily"
      ? "tavily"
      : el.webSearchProvider.value === "bocha"
        ? "bocha"
        : "bing";
  const webSearchKeyless = webSearchProvider === "bing";
  const webSearchHasKey =
    webSearchKeyless || el.webSearchKeyInput.value.trim().length >= 16;
  el.webSearchProvider.disabled = state.webSearchBusy;
  el.webSearchKeyInput.disabled = state.webSearchBusy || webSearchKeyless;
  el.webSearchKeyInput.placeholder = webSearchKeyless
    ? "Bing RSS 免 Key 模式不需要填写"
    : "输入 Search API Key；仅保存在当前 Host 内存";
  el.webSearchTestButton.disabled =
    state.webSearchBusy || !connected || !webSearchHasKey;
  el.webSearchSaveButton.disabled =
    state.webSearchBusy || !connected || !webSearchHasKey;
  el.webSearchDisableButton.disabled =
    state.webSearchBusy || !connected || !state.webSearchStatus?.enabled;

  for (const button of document.querySelectorAll(".action-card button")) {
    button.disabled =
      state.actionBusy || !state.pendingAction || !connected;
  }

  if (state.pairingRequired) {
    el.inputStatus.textContent = "需要一次性配对后才能继续";
  } else if (state.connection === "connecting") {
    el.inputStatus.textContent = "正在连接电脑 Host";
  } else if (state.connection !== "ready") {
    el.inputStatus.textContent = "Host 未连接，暂不能发送";
  } else if (generating) {
    el.inputStatus.textContent = state.interruptRequested
      ? "正在停止当前生成"
      : "接待员正在整理答案";
  } else if (state.listening) {
    el.inputStatus.textContent = "正在听，再次点击结束并发送";
  } else if (state.speaking) {
    el.inputStatus.textContent = "正在播报简短口播";
  } else if (interrupted) {
    el.inputStatus.textContent = "任务已暂停，可继续或发送新任务";
  } else {
    el.inputStatus.textContent = "接待员在线 · 手动发送或说话";
  }
  applyUiLanguage(state.languageMode);
}

function showToast(message, duration = 2800) {
  el.toast.textContent = translateUiMessage(
    textValue(message, "操作没有完成"),
  );
  el.toast.hidden = false;
  if (state.toastTimer) window.clearTimeout(state.toastTimer);
  state.toastTimer = window.setTimeout(() => {
    state.toastTimer = null;
    el.toast.hidden = true;
  }, duration);
}

function renderProviderStatus(provider) {
  state.providerStatus = provider || null;
  if (!provider) {
    el.modelNotice.hidden = true;
    el.providerBadge.textContent = "不可用";
    el.providerBadge.className = "settings-badge blocked";
    el.providerDetail.textContent = "无法读取 Provider 状态。";
    syncControls();
    return;
  }
  const sourceLabels = {
    environment: "启动环境",
    runtime: "本次进程",
    injected: "测试注入",
    none: "未配置",
  };
  const sourceLabel = sourceLabels[provider.source] || provider.source;
  const configured = Boolean(provider.configured);
  el.modelNotice.hidden = configured;
  el.providerBadge.textContent = configured ? sourceLabel : "未配置";
  el.providerBadge.className =
    `settings-badge${configured ? " safe" : ""}`.trim();
  el.providerDetail.textContent =
    provider.source === "none"
      ? "当前使用本地确定性讲解；配置 Key 后可切换到 DeepSeek。"
      : `当前模型：${textValue(provider.model, provider.provider)} · 来源：${sourceLabel}`;
  if (provider.provider === "deepseek-flash") {
    setModel("DeepSeek Flash");
  } else {
    setModel("本地确定性");
  }
  syncControls();
}

async function refreshProviderStatus() {
  try {
    const response = await fetch("/api/provider", {
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    if (!response.ok) throw new Error(`HTTP_${response.status}`);
    renderProviderStatus(await response.json());
  } catch {
    renderProviderStatus(null);
  }
}

async function providerAction(action) {
  if (state.providerBusy) return;
  const key = el.providerKeyInput.value.trim();
  if (action !== "deterministic" && key.length < 16) {
    el.providerFeedback.textContent = "请输入有效的 API Key。";
    syncControls();
    return;
  }
  const endpoints = {
    test: "/api/provider/test",
    configure: "/api/provider/configure",
    deterministic: "/api/provider/deterministic",
  };
  const labels = {
    test: "正在测试连接…",
    configure: "正在测试并切换模型…",
    deterministic: "正在切回本地模型…",
  };
  state.providerBusy = true;
  el.providerFeedback.textContent = labels[action];
  syncControls();
  try {
    const response = await fetch(endpoints[action], {
      method: "POST",
      headers: {
        Accept: "application/json",
        "Content-Type": "application/json",
      },
      cache: "no-store",
      body:
        action === "deterministic"
          ? undefined
          : JSON.stringify({ api_key: key }),
    });
    let payload = {};
    try {
      payload = await response.json();
    } catch {}
    if (!response.ok) {
      const detail = payload?.detail;
      const code =
        typeof detail === "object"
          ? textValue(detail.code, `HTTP_${response.status}`)
          : textValue(detail, `HTTP_${response.status}`);
      el.providerFeedback.textContent =
        `切换未完成：${code}。当前 Provider 未改变。`;
      return;
    }
    if (action === "test") {
      const latency = finiteNumber(payload.latency_ms)
        ? ` · ${Math.round(payload.latency_ms)} ms`
        : "";
      el.providerFeedback.textContent = payload.ok
        ? `连接测试通过${latency}。尚未启用，保存后才会切换。`
        : `连接测试失败：${textValue(payload.code, "UNKNOWN")}。`;
      return;
    }
    renderProviderStatus(payload);
    el.providerFeedback.textContent =
      action === "configure"
        ? "DeepSeek 已启用，仅保存在当前 Host 进程内存。"
        : "已切回本地确定性模型。";
  } catch {
    el.providerFeedback.textContent = "Provider 请求失败，当前配置未改变。";
  } finally {
    el.providerKeyInput.value = "";
    state.providerBusy = false;
    syncControls();
  }
}

function renderWebSearchStatus(status) {
  state.webSearchStatus = status || null;
  if (!status) {
    el.webSearchBadge.textContent = "不可用";
    el.webSearchBadge.className = "settings-badge blocked";
    el.webSearchDetail.textContent = "无法读取联网搜索状态。";
    syncControls();
    return;
  }
  const providerLabel =
    status.provider === "tavily"
      ? "Tavily"
      : status.provider === "bocha"
        ? "博查"
        : "Bing RSS 免 Key";
  if (!state.webSearchBusy) {
    el.webSearchProvider.value =
      status.provider === "tavily"
        ? "tavily"
        : status.provider === "bocha"
          ? "bocha"
          : "bing";
  }
  const enabled = Boolean(status.enabled);
  const configured = Boolean(status.configured);
  el.webSearchBadge.textContent = enabled
    ? configured
      ? "已启用"
      : "缺少 Key"
    : "已关闭";
  el.webSearchBadge.className =
    `settings-badge${enabled && configured ? " safe" : ""}`.trim();
  el.webSearchDetail.textContent = enabled
    ? `${providerLabel} · ${configured ? "仅在实时或新知问题触发" : "尚未配置搜索 Key"}`
    : "默认关闭；开启后才允许联网搜索与单页读取。";
  syncControls();
}

async function refreshWebSearchStatus() {
  try {
    const response = await fetch("/api/web-search", {
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
    if (!response.ok) throw new Error(`HTTP_${response.status}`);
    renderWebSearchStatus(await response.json());
  } catch {
    renderWebSearchStatus(null);
  }
}

async function webSearchAction(action) {
  if (state.webSearchBusy) return;
  const key = el.webSearchKeyInput.value.trim();
  const provider =
    el.webSearchProvider.value === "tavily"
      ? "tavily"
      : el.webSearchProvider.value === "bocha"
        ? "bocha"
        : "bing";
  if (action !== "disable" && provider !== "bing" && key.length < 16) {
    el.webSearchFeedback.textContent = "请输入有效的 Search API Key。";
    syncControls();
    return;
  }
  const endpoints = {
    test: "/api/web-search/test",
    configure: "/api/web-search/configure",
    disable: "/api/web-search/disable",
  };
  const labels = {
    test: "正在测试搜索接口…",
    configure: "正在测试并启用联网搜索…",
    disable: "正在关闭联网搜索…",
  };
  state.webSearchBusy = true;
  el.webSearchFeedback.textContent = labels[action];
  syncControls();
  try {
    const response = await fetch(endpoints[action], {
      method: "POST",
      headers: {
        Accept: "application/json",
        "Content-Type": "application/json",
      },
      cache: "no-store",
      body:
        action === "disable"
          ? undefined
          : JSON.stringify({
              provider,
              api_key: key,
              enabled: true,
            }),
    });
    let payload = {};
    try {
      payload = await response.json();
    } catch {}
    if (!response.ok) {
      const detail = payload?.detail;
      const code =
        typeof detail === "object"
          ? textValue(detail.code, `HTTP_${response.status}`)
          : textValue(detail, `HTTP_${response.status}`);
      el.webSearchFeedback.textContent = `联网搜索未改变：${code}。`;
      return;
    }
    if (action === "test") {
      const latency = finiteNumber(payload.latency_ms)
        ? ` · ${Math.round(payload.latency_ms)} ms`
        : "";
      el.webSearchFeedback.textContent = payload.ok
        ? `搜索接口通过，返回 ${finiteNumber(payload.result_count) ? payload.result_count : 0} 条候选${latency}。保存后才会启用。`
        : `搜索测试失败：${textValue(payload.code, "UNKNOWN")}。`;
      return;
    }
    renderWebSearchStatus(payload);
    el.webSearchFeedback.textContent =
      action === "configure"
        ? "联网搜索已启用；Key 仅保存在当前 Host 进程内存。"
        : "联网搜索已关闭，本地知识继续可用。";
  } catch {
    el.webSearchFeedback.textContent = "联网搜索请求失败，当前配置未改变。";
  } finally {
    if (action !== "test") el.webSearchKeyInput.value = "";
    state.webSearchBusy = false;
    syncControls();
  }
}

function scrollToBottom() {
  window.requestAnimationFrame(() => {
    el.conversationViewport.scrollTop = el.conversationViewport.scrollHeight;
  });
}

function hideWelcome() {
  el.welcomeCard.hidden = true;
}

function showWelcome() {
  el.welcomeCard.hidden = false;
}

function autoResizeInput() {
  el.messageInput.style.height = "auto";
  const next = Math.min(el.messageInput.scrollHeight, 126);
  el.messageInput.style.height = `${Math.max(48, next)}px`;
}

function messageTimeLabel(value) {
  const parsed = new Date(value);
  const captured = Number.isNaN(parsed.getTime()) ? new Date() : parsed;
  const messageTime = currentWuhanTime(captured);
  const today = currentWuhanTime();
  const clock = messageTime.time.slice(0, 5);
  const label =
    messageTime.date === today.date
      ? clock
      : `${messageTime.date.slice(5)} ${clock}`;
  return make("time", {
    className: "message-time",
    text: label,
    attributes: { datetime: captured.toISOString() },
  });
}

function appendUserMessage(text, occurredAt = new Date().toISOString()) {
  const row = make("div", { className: "message-row user-message" });
  const stack = make("div", { className: "user-message-stack" });
  stack.append(
    make("div", { className: "user-bubble", text }),
    messageTimeLabel(occurredAt),
  );
  row.append(stack);
  el.messages.append(row);
  scrollToBottom();
}

function appendSystemMessage(
  message,
  isError = false,
  { preserveWelcome = false, key = "" } = {},
) {
  if (key && state.noticeKeys.has(key)) return null;
  if (key) state.noticeKeys.add(key);
  if (!preserveWelcome) hideWelcome();
  const row = make("div", { className: "system-row" });
  row.append(
    make("div", {
      className: `system-message${isError ? " error" : ""}`,
      text: message,
    }),
  );
  el.messages.append(row);
  scrollToBottom();
  return row;
}

function assistantAvatarMark(className) {
  const mark = make("span", {
    className,
    attributes: { "aria-hidden": "true" },
  });
  mark.textContent = "AI";
  return mark;
}

function startAssistantStream(event) {
  const generationId =
    event?.payload?.generation_id || `local-${Date.now().toString(16)}`;
  if (state.stream && state.stream.generationId !== generationId) {
    finishCancelledStream("上一段生成已被新请求替代。");
  }
  if (state.stream && state.stream.generationId === generationId) {
    return state.stream;
  }

  hideWelcome();
  const row = make("div", { className: "message-row assistant-message" });
  row.append(assistantAvatarMark("assistant-avatar-small"));
  const stack = make("div", { className: "assistant-stack" });
  const bubble = make("div", {
    className: "assistant-bubble streaming",
  });
  stack.append(bubble, messageTimeLabel(event?.occurred_at));
  row.append(stack);
  el.messages.append(row);
  state.stream = { row, stack, bubble, generationId, rawText: "" };
  state.generationActive = true;
  syncControls();
  return state.stream;
}

function finishCancelledStream(message) {
  if (state.stream) {
    const bubble = state.stream.bubble;
    bubble.classList.remove("streaming");
    bubble.classList.add("cancelled");
    if (!bubble.textContent.trim()) bubble.textContent = message;
  }
  state.stream = null;
  setGenerating(false);
}

function appendCitations(bubble, citations) {
  if (!Array.isArray(citations) || citations.length === 0) return;
  const footerText = citations
    .map((citation) => {
      const title = textValue(citation.title, "本地资料");
      const pages = Array.isArray(citation.pages)
        ? citation.pages.filter((page) => page !== null && page !== undefined)
        : [];
      return `${title}${pages.length ? `（页 ${pages.join(", ")}）` : ""}`;
    })
    .join("；");
  bubble.append(make("div", { className: "citations", text: `来源：${footerText}` }));
}

function renderAffect(affect) {
  if (!affect?.label) return null;
  const chip = make("div", {
    className: "affect-chip",
    title: textValue(affect.representation, "拟人化表达，不代表真实情绪"),
  });
  chip.append(
    make("b", { text: textValue(affect.emoji, "•") }),
    make("span", { text: textValue(affect.label) }),
  );
  return chip;
}

function renderProcess(process, key, appendToStream = true) {
  if (!process || !Array.isArray(process.steps) || process.steps.length === 0) {
    return null;
  }
  const details = make("details", { className: "detail-card" });
  const summary = make("summary");
  summary.append(
    make("span", { text: "执行过程" }),
    make("span", {
      className: "detail-summary-text",
      text: Array.isArray(process.summary)
        ? process.summary.join(" → ")
        : "查看可观察步骤",
    }),
  );
  details.append(summary);
  const body = make("div", { className: "detail-body" });
  for (const step of process.steps) {
    const status = textValue(step.status, "DONE").toUpperCase();
    const item = make("div", { className: "process-step" });
    item.append(
      make("span", {
        className: `process-status ${status === "WAITING" ? "waiting" : status === "FAILED" ? "failed" : ""}`.trim(),
        text: status === "WAITING" ? "◌" : status === "FAILED" ? "!" : "✓",
      }),
    );
    const copy = make("div", { className: "process-copy" });
    copy.append(
      make("strong", { text: textValue(step.label, "执行步骤") }),
      make("span", { text: textValue(step.detail, status) }),
    );
    item.append(copy);
    body.append(item);
  }
  if (process.truth_boundary) {
    body.append(
      make("p", {
        className: "card-boundary",
        text: process.truth_boundary,
      }),
    );
  }
  details.append(body);
  return appendToStream ? addOrReplaceCard(key, details) : details;
}

function safeHttpUrl(value) {
  try {
    const url = new URL(textValue(value));
    return ["http:", "https:"].includes(url.protocol) ? url.href : "";
  } catch {
    return "";
  }
}

function mediaSource(media) {
  if (media.asset_id && localMedia[media.asset_id]) {
    return localMedia[media.asset_id];
  }
  return (
    safeHttpUrl(media.preview_url) ||
    safeHttpUrl(media.thumbnail_url) ||
    ""
  );
}

function openMediaPreview(media) {
  const source = mediaSource(media);
  if (!source) {
    showToast("这张图片没有可加载的预览地址。");
    return;
  }
  el.previewTitle.textContent = textValue(media.caption, "图片预览");
  el.previewSource.textContent = textValue(media.source, "来源未标注");
  el.previewImage.src = source;
  el.previewImage.alt = textValue(media.caption, "城市接待员提供的图片");
  el.previewCaption.textContent = textValue(media.caption);
  const pageUrl = safeHttpUrl(media.page_url);
  el.previewPageLink.hidden = !pageUrl;
  if (pageUrl) el.previewPageLink.href = pageUrl;
  el.mediaPreview.hidden = false;
  el.appFrame.inert = true;
  el.previewClose.focus();
}

function closeMediaPreview() {
  el.mediaPreview.hidden = true;
  el.previewImage.removeAttribute("src");
  el.previewPageLink.removeAttribute("href");
  el.appFrame.inert = state.settingsOpen || state.capabilitiesOpen;
}

function renderMedia(mediaItems, key, appendToStream = true) {
  if (!Array.isArray(mediaItems) || mediaItems.length === 0) return null;
  const grid = make("div", { className: "media-grid" });
  let rendered = 0;
  for (const media of mediaItems) {
    const source = mediaSource(media);
    if (!source) continue;
    const card = make("button", { className: "media-card", type: "button" });
    card.append(
      make("span", {
        className: `media-kind ${media.kind === "internet" ? "internet" : ""}`.trim(),
        text: media.kind === "internet" ? "国内网络图片" : "知识库图片",
      }),
    );
    card.append(
      make("img", {
        attributes: {
          src: source,
          alt: textValue(media.caption, "知识图片"),
          loading: "lazy",
          referrerpolicy: "no-referrer",
        },
      }),
    );
    card.append(
      make("strong", { text: textValue(media.caption, "城市图片") }),
      make("span", {
        text: `图片：${textValue(media.source, "来源未标注")}`,
      }),
    );
    const image = card.querySelector("img");
    image.addEventListener("error", () => {
      card.disabled = true;
      card.title = "图片加载失败，原始来源仍保留在审计记录中";
    });
    card.addEventListener("click", () => openMediaPreview(media));
    grid.append(card);
    rendered += 1;
  }
  if (rendered === 0) return null;
  return appendToStream ? addOrReplaceCard(key, grid) : grid;
}

async function copyText(text) {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const helper = make("textarea", {
      attributes: { "aria-hidden": "true" },
    });
    helper.value = text;
    helper.style.position = "fixed";
    helper.style.opacity = "0";
    document.body.append(helper);
    helper.select();
    let copied = false;
    try {
      copied = document.execCommand("copy");
    } finally {
      helper.remove();
    }
    return copied;
  }
}

function deliveryText(delivery) {
  const sources = Array.isArray(delivery.sources)
    ? delivery.sources
        .map((source) => source.file || source.title)
        .filter(Boolean)
    : [];
  return [
    textValue(delivery.title, "城市接待员交付"),
    `任务版本：${delivery.revision || 1}`,
    textValue(delivery.summary),
    "",
    ...(Array.isArray(delivery.steps)
      ? delivery.steps.map((step, index) => `${index + 1}. ${step}`)
      : []),
    sources.length ? `来源：${sources.join("；")}` : "",
    delivery.truth_boundary ? `边界：${delivery.truth_boundary}` : "",
  ]
    .filter(Boolean)
    .join("\n");
}

function deliveryStatusLabel(delivery) {
  if (delivery.status === "COLLECTING") return "需要补充信息";
  if (delivery.status === "NEEDS_EVIDENCE") return "无法核验";
  if (delivery.status === "REFUSED") return "未执行";
  if (delivery.status === "STOPPED") return "已停止";
  return delivery.revision > 1 ? `第 ${delivery.revision} 版` : "已交付";
}

function renderDelivery(delivery, key) {
  if (!delivery) return null;
  const card = make("section", { className: "delivery-card" });
  const heading = make("div", { className: "card-heading" });
  heading.append(
    make("h3", { text: textValue(delivery.title, "本次任务交付") }),
    make("span", {
      className: "card-tag",
      text: deliveryStatusLabel(delivery),
    }),
  );
  card.append(heading);
  if (delivery.summary) {
    card.append(make("p", { className: "card-boundary", text: delivery.summary }));
  }
  const list = make("ol", { className: "delivery-steps" });
  for (const [index, step] of (delivery.steps || []).entries()) {
    const item = make("li");
    item.append(
      make("span", { className: "step-number", text: index + 1 }),
      make("span", { text: textValue(step) }),
    );
    list.append(item);
  }
  if (list.children.length) card.append(list);
  if (Array.isArray(delivery.sources) && delivery.sources.length) {
    const sources = make("div", { className: "source-block" });
    sources.append(make("strong", { text: "来源" }));
    for (const source of delivery.sources) {
      const title = textValue(source.title, "本地资料");
      const file = textValue(source.file);
      if (
        source.kind === "web" &&
        /^https:\/\//i.test(file)
      ) {
        const link = make("a", {
          className: "source-link",
          text: `联网 · ${title} · ${textValue(source.site_name, "网页")}`,
          attributes: {
            href: file,
            target: "_blank",
            rel: "noopener noreferrer",
          },
        });
        sources.append(link);
      } else {
        sources.append(
          make("p", { text: file ? `${title} · ${file}` : title }),
        );
      }
    }
    card.append(sources);
  }
  if (delivery.truth_boundary) {
    card.append(
      make("p", {
        className: "card-boundary",
        text: delivery.truth_boundary,
      }),
    );
  }
  const actions = make("div", { className: "card-actions" });
  const copyButton = make("button", {
    className: "soft-button",
    type: "button",
    text: "复制交付卡",
  });
  copyButton.addEventListener("click", async () => {
    const copied = await copyText(deliveryText(delivery));
    copyButton.textContent = copied ? "已复制" : "复制失败";
    window.setTimeout(() => {
      copyButton.textContent = "复制交付卡";
    }, 1500);
    if (!copied) showToast("浏览器未允许复制，请手动选中交付内容。");
  });
  actions.append(copyButton);
  card.append(actions);
  return addOrReplaceCard(key, card);
}

function renderPlan(plan, key) {
  if (!plan) return null;
  const card = make("section", { className: "plan-card" });
  const heading = make("div", { className: "card-heading" });
  heading.append(
    make("h3", { text: textValue(plan.title, "路线建议") }),
    make("span", {
      className: "card-tag",
      text: `约 ${plan.estimated_total_minutes || 0} 分钟`,
    }),
  );
  card.append(heading);
  const list = make("ol", { className: "plan-stops" });
  for (const [index, stop] of (plan.stops || []).entries()) {
    const item = make("li", { className: "plan-stop" });
    const copy = make("div");
    copy.append(
      make("strong", {
        text: `${textValue(stop.name, "停靠点")} · ${stop.duration_minutes || 0} 分钟`,
      }),
      make("small", { text: textValue(stop.note) }),
    );
    item.append(
      make("span", { className: "plan-stop-num", text: index + 1 }),
      copy,
    );
    list.append(item);
  }
  card.append(list);
  if (plan.truth_boundary) {
    card.append(
      make("p", {
        className: "card-boundary",
        text: plan.truth_boundary,
      }),
    );
  }
  return addOrReplaceCard(key, card);
}

function setLastAudit(audit) {
  if (!audit) return;
  state.lastAudit = audit;
  const chainOk = textValue(audit.chain_status, "UNKNOWN") === "OK";
  el.settingsAudit.textContent =
    `${chainOk ? "OK" : "BLOCKED"} · ${audit.event_count || 0} 个事件`;
  el.settingsAudit.style.color = chainOk ? "var(--green)" : "var(--danger)";
}

function renderAudit(audit, key) {
  if (!audit) return null;
  setLastAudit(audit);
  const card = make("section", { className: "audit-card" });
  const header = make("div", { className: "audit-summary" });
  const chainOk = textValue(audit.chain_status, "UNKNOWN") === "OK";
  header.append(
    make("strong", { text: "审计摘要" }),
    make("span", {
      className: `audit-chain${chainOk ? "" : " blocked"}`,
      text: chainOk ? "审计链 OK" : "审计链 BLOCKED",
    }),
  );
  const toggle = make("button", {
    className: "audit-toggle",
    type: "button",
    text: "详情",
  });
  header.append(toggle);
  card.append(header);
  card.append(
    make("p", {
      className: "audit-line",
      text:
        `任务第 ${audit.task_revision || 1} 版 · ` +
        `${audit.sources_count || 0} 个来源 · ` +
        `${providerDisplayName(audit.provider)} · ` +
        `${audit.degraded ? "已降级" : "正常"}`,
    }),
  );
  const details = make("div", { className: "audit-details" });
  details.hidden = true;
  const allowed = Array.isArray(audit.allowed_capabilities)
    ? audit.allowed_capabilities.join("、")
    : "未记录";
  const hash = textValue(audit.last_event_hash);
  details.append(
    make("p", { text: `允许能力：${allowed}` }),
    make("p", {
      text:
        `动作：${textValue(audit.action_status, "NONE")} · ` +
        `权限：${textValue(audit.permission_status, "NONE")}`,
    }),
    make("p", {
      text:
        `事件：${audit.event_count || 0} · ` +
        `链头：${hash ? hash.slice(0, 16) : "未生成"}`,
    }),
    make("p", {
      text: textValue(
        audit.truth_boundary,
        "这是可核验的审计摘要，不是模型隐藏思维链。",
      ),
    }),
  );
  card.append(details);
  toggle.addEventListener("click", () => {
    details.hidden = !details.hidden;
    toggle.textContent = details.hidden ? "详情" : "收起";
  });
  return addOrReplaceCard(key, card);
}

function addOrReplaceCard(key, content) {
  if (!key) {
    const wrapper = make("div", { className: "message-assist-row" });
    wrapper.append(content);
    el.messages.append(wrapper);
    return wrapper;
  }
  const existing = state.sessionCards.get(key);
  const wrapper = make("div", {
    className: "message-assist-row",
    attributes: { "data-card-key": key },
  });
  wrapper.append(content);
  if (existing?.isConnected) {
    existing.replaceWith(wrapper);
  } else {
    hideWelcome();
    el.messages.append(wrapper);
  }
  state.sessionCards.set(key, wrapper);
  return wrapper;
}

function removePendingActionCards() {
  for (const [key, wrapper] of state.sessionCards.entries()) {
    if (key.startsWith("pending-action:")) {
      wrapper.remove();
      state.sessionCards.delete(key);
    }
  }
  state.pendingAction = null;
}

function shouldClearPendingActionOnError(code) {
  return ["NO_PENDING_ACTION", "ACTION_MISMATCH", "TASK_MISSING"].includes(
    textValue(code),
  );
}

function setActionBusy(busy) {
  state.actionBusy = busy;
  for (const button of document.querySelectorAll(".action-card button")) {
    button.disabled = busy || !state.pendingAction || !socketReady();
  }
  syncControls();
}

function confirmCurrentAction() {
  if (!state.pendingAction || state.actionBusy) return;
  setActionBusy(true);
  const sent = send("action_confirm", {
    action_id: state.pendingAction.action_id,
  });
  if (!sent) {
    setActionBusy(false);
    showToast("Host 尚未连接，动作没有提交。");
  }
}

function cancelCurrentAction() {
  if (!state.pendingAction || state.actionBusy) return;
  setActionBusy(true);
  const sent = send("action_cancel", {
    action_id: state.pendingAction.action_id,
  });
  if (!sent) {
    setActionBusy(false);
    showToast("Host 尚未连接，取消没有提交。");
  }
}

function renderAction(action) {
  if (!action) return;
  removePendingActionCards();
  state.pendingAction = action;
  state.actionBusy = false;
  const key = `pending-action:${action.action_id}`;
  const card = make("section", { className: "action-card" });
  card.append(
    make("span", { className: "action-label", text: "待确认动作" }),
    make("h3", {
      text: textValue(action.label, textValue(action.action, "准备外部动作")),
    }),
    make("p", { text: textValue(action.preview, "请核对参数后再确认。") }),
    make("p", {
      className: "action-adapter",
      text: `适配器：${textValue(action.adapter, "未标注")}`,
    }),
  );
  const row = make("div", { className: "action-row" });
  const confirm = make("button", {
    className: "confirm-action",
    type: "button",
    text: "确认",
  });
  const cancel = make("button", {
    className: "cancel-action",
    type: "button",
    text: "先不",
  });
  confirm.addEventListener("click", confirmCurrentAction);
  cancel.addEventListener("click", cancelCurrentAction);
  row.append(confirm, cancel);
  card.append(row);
  addOrReplaceCard(key, card);
  setActionBusy(false);
  setSessionState("WAITING_CONFIRMATION");
}

function appendExternalLink(card, link) {
  const url = safeHttpUrl(link.url);
  if (!url) return;
  card.append(
    make("a", {
      className: "external-link",
      text: textValue(link.label, "打开外部地图"),
      attributes: {
        href: url,
        target: "_blank",
        rel: "noopener noreferrer",
      },
    }),
  );
}

function renderReceipt(receipt, audit) {
  removePendingActionCards();
  state.actionBusy = false;
  const cancelled =
    textValue(receipt.status).toUpperCase() === "CANCELLED";
  const card = make("section", {
    className: `receipt-card${cancelled ? " cancelled" : ""}`,
  });
  card.append(
    make("h3", {
      text: cancelled
        ? "动作已取消"
        : textValue(receipt.status) === "PREPARED"
          ? "地图入口已准备好"
          : "动作回执",
    }),
    make("p", { text: textValue(receipt.message, "动作状态已更新。") }),
  );
  if (receipt.adapter) {
    card.append(
      make("p", {
        className: "card-boundary",
        text: `适配器：${receipt.adapter}`,
      }),
    );
  }
  const links = Array.isArray(receipt.external_links)
    ? receipt.external_links
    : [];
  for (const link of links) appendExternalLink(card, link);
  if (!cancelled) {
    card.append(
      make("p", {
        className: "card-boundary",
        text: "只准备地图入口；叫车、价格和支付仍由你在第三方应用内确认。",
      }),
    );
  }
  addOrReplaceCard(`receipt:${receipt.action_id || Date.now()}`, card);
  if (audit) renderAudit(audit, `audit:${audit.run_id || "current"}`);
  state.interruptRequested = false;
  syncControls();
}

function isPlainGeneralReply(payload) {
  const delivery = payload?.delivery;
  const nonAnswerStatuses = new Set([
    "COLLECTING",
    "NEEDS_EVIDENCE",
    "REFUSED",
    "STOPPED",
    "CANCELLED",
  ]);
  if (
    nonAnswerStatuses.has(String(payload?.task?.status || "")) ||
    (
      delivery &&
      nonAnswerStatuses.has(String(delivery.status || ""))
    )
  ) {
    return true;
  }
  return Boolean(
    delivery &&
      delivery.order_type === "GENERAL" &&
      (!Array.isArray(delivery.sources) || delivery.sources.length === 0) &&
      (!Array.isArray(delivery.steps) || delivery.steps.length === 0) &&
      !delivery.action &&
      Number(delivery.media_count || 0) === 0 &&
      (!Array.isArray(payload.citations) || payload.citations.length === 0) &&
      (!Array.isArray(payload.media) || payload.media.length === 0) &&
      !payload.plan,
  );
}

function deliveryCardKey(delivery, fallback) {
  return (
    `delivery:${delivery.delivery_id || delivery.task_id || fallback || "current"}:` +
    `${delivery.revision || 1}`
  );
}

function renderRestoredGeneralReply(delivery, key) {
  const text = textValue(delivery.summary);
  if (!text) return null;
  const existing = state.sessionCards.get(key);
  if (
    existing?.isConnected &&
    existing.querySelector(".assistant-bubble")?.textContent === text
  ) {
    return existing;
  }
  const row = make("div", { className: "message-row assistant-message" });
  row.append(assistantAvatarMark("assistant-avatar-small"));
  const stack = make("div", { className: "assistant-stack" });
  stack.append(
    make("div", {
      className: "assistant-bubble",
      text,
    }),
    messageTimeLabel(delivery.updated_at),
  );
  row.append(stack);
  if (existing?.isConnected) {
    existing.replaceWith(row);
  } else {
    hideWelcome();
    el.messages.append(row);
  }
  state.sessionCards.set(key, row);
  return row;
}

function finalizeAssistantMessage(payload) {
  const generationId = payload.generation?.generation_id || "";
  if (
    !state.stream ||
    (generationId && state.stream.generationId !== generationId)
  ) {
    startAssistantStream({
      occurred_at: new Date().toISOString(),
      payload: { generation_id: generationId },
    });
  }
  const stream = state.stream;
  const bubble = stream.bubble;
  bubble.classList.remove("streaming", "cancelled");
  const answer = textValue(payload.display_text, textValue(payload.text, ""));
  bubble.textContent = answer;
  appendCitations(bubble, payload.citations);
  const stack = stream.stack;
  const plainGeneral = isPlainGeneralReply(payload);
  const simpleReplyKey =
    plainGeneral && payload.delivery
      ? deliveryCardKey(
          payload.delivery,
          generationId || payload.speech_text || Date.now(),
        )
      : "";
  if (simpleReplyKey) {
    stream.row.dataset.cardKey = simpleReplyKey;
    state.sessionCards.set(simpleReplyKey, stream.row);
  }

  const affect = plainGeneral ? null : renderAffect(payload.affect);
  if (affect) stack.append(affect);

  if (!plainGeneral && payload.process) {
    const processCard = renderProcess(
      payload.process,
      `process:${generationId || payload.speech_text || Date.now()}`,
      false,
    );
    if (processCard) stack.append(processCard);
  }
  if (Array.isArray(payload.media) && payload.media.length) {
    const mediaCard = renderMedia(
      payload.media,
      `media:${generationId || Date.now()}`,
      false,
    );
    if (mediaCard) stack.append(mediaCard);
  }
  stack.append(renderCorrectionActions());

  state.stream = null;
  setGenerating(false);
  if (payload.generation?.provider) {
    setModel(
      payload.generation.provider,
      Boolean(payload.generation.degraded),
    );
  }
  if (!plainGeneral && payload.delivery) {
    const deliveryKey = deliveryCardKey(
      payload.delivery,
      generationId || "current",
    );
    renderDelivery(payload.delivery, deliveryKey);
  }
  if (payload.plan) {
    renderPlan(
      payload.plan,
      `plan:${payload.plan.route_id || payload.plan.title || "current"}`,
    );
  }
  if (!plainGeneral && payload.audit) {
    renderAudit(
      payload.audit,
      `audit:${payload.audit.run_id || generationId || "current"}`,
    );
  }
  if (payload.speech_text && state.voiceReplyEnabled) {
    speak(payload.speech_text);
  }
}

function renderCorrectionActions() {
  const english = state.languageMode === "en";
  const row = make("div", { className: "correction-actions" });
  const edit = make("button", {
    className: "soft-button",
    type: "button",
    text: english ? "Edit previous question" : "修改上一问",
  });
  edit.addEventListener("click", () => {
    if (!state.lastUserText) return;
    el.messageInput.value = state.lastUserText;
    autoResizeInput();
    el.messageInput.focus();
  });
  const retry = make("button", {
    className: "soft-button",
    type: "button",
    text: english ? "Answer again" : "重新回答",
  });
  retry.addEventListener("click", () => {
    if (state.lastUserText) sendMessage(state.lastUserText);
  });
  const reject = make("button", {
    className: "soft-button",
    type: "button",
    text: english ? "That is not what I meant" : "不是这个意思",
  });
  reject.addEventListener("click", () => {
    sendMessage(
      english
        ? "That is not what I meant. Restate the task and ask me one necessary clarification without using the static knowledge base."
        : "不是这个意思。请先复述你理解的任务，不要使用静态知识库，只问我一个最必要的澄清问题。",
    );
  });
  for (const button of [edit, retry, reject]) {
    button.disabled = !state.lastUserText;
  }
  row.append(edit, retry, reject);
  return row;
}

function setLocationUi(position, options = {}) {
  const source = textValue(options.source, "browser");
  const isMock = Boolean(options.isMock);
  const realtime = Boolean(options.realtime);
  state.currentPosition = position;
  el.locationTitle.textContent = isMock
    ? "模拟测试位置"
    : realtime
      ? "随行定位更新中"
      : "已获取当前位置";
  el.locationMode.textContent = isMock
    ? "模拟数据"
    : realtime
      ? "实时更新"
      : "单次定位";
  el.locationDetail.textContent =
    `约 ${position.latitude.toFixed(2)}, ${position.longitude.toFixed(2)} · ` +
    `精度约 ${Math.round(position.accuracy)} 米`;
  el.locationMeta.hidden = false;
  el.locationMeta.textContent =
    `来源：${source} · ${new Date(position.capturedAt).toLocaleTimeString()} · ` +
    "浏览器未提供街道地址时不伪造";

  el.settingsLocationStatus.textContent = isMock
    ? "模拟位置已就绪"
    : realtime
      ? "实时中"
      : "已获取单次位置";
  el.settingsLocationAddress.textContent = isMock ? "模拟" : realtime ? "实时" : "单次";
  el.settingsLocationDetail.textContent =
    `约 ${position.latitude.toFixed(2)}, ${position.longitude.toFixed(2)} · ` +
    `精度约 ${Math.round(position.accuracy)} 米 · ${source}`;
  syncControls();
}

function sendCurrentLocation(position, force = false) {
  if (!position || !socketReady()) return false;
  const now = Date.now();
  const previous = state.lastSentPosition;
  const moved = previous ? distanceMeters(previous, position) : Infinity;
  if (
    !force &&
    now - state.lastSentAt < 15000 &&
    moved < 20
  ) {
    return false;
  }
  const locationPayload = {
    latitude: position.latitude,
    longitude: position.longitude,
    accuracy_m: position.accuracy,
    captured_at: position.capturedAt,
    source: position.source,
    is_mock: position.isMock,
  };
  if (position.displayAddress) {
    locationPayload.display_address = position.displayAddress;
  }
  if (position.addressSource) {
    locationPayload.address_source = position.addressSource;
  }
  if (position.addressLevel) {
    locationPayload.address_level = position.addressLevel;
  }
  const sent = send("context_update", { location: locationPayload });
  if (sent) {
    state.lastSentAt = now;
    state.lastSentPosition = position;
  }
  return sent;
}

function distanceMeters(first, second) {
  const earthRadius = 6371000;
  const toRad = (degrees) => (degrees * Math.PI) / 180;
  const lat1 = toRad(first.latitude);
  const lat2 = toRad(second.latitude);
  const deltaLat = lat2 - lat1;
  const deltaLon = toRad(second.longitude - first.longitude);
  const value =
    Math.sin(deltaLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(deltaLon / 2) ** 2;
  return 2 * earthRadius * Math.atan2(Math.sqrt(value), Math.sqrt(1 - value));
}

function normalizePosition(coords, source, isMock = false) {
  if (
    !finiteNumber(coords.latitude) ||
    !finiteNumber(coords.longitude) ||
    !finiteNumber(coords.accuracy) ||
    coords.accuracy <= 0
  ) {
    throw new Error("定位返回的坐标或精度无效。");
  }
  return {
    latitude: coords.latitude,
    longitude: coords.longitude,
    accuracy: coords.accuracy,
    capturedAt: new Date().toISOString(),
    source,
    isMock,
  };
}

function handleBrowserPosition(browserPosition, realtime) {
  const position = normalizePosition(
    browserPosition.coords,
    "browser",
    false,
  );
  setLocationUi(position, {
    source: "浏览器定位",
    isMock: false,
    realtime,
  });
  sendCurrentLocation(position, !realtime);
}

function locationErrorMessage(error) {
  if (error?.code === 1) {
    return "定位权限被拒绝。请在浏览器站点权限中允许位置后重试。";
  }
  if (error?.code === 2) {
    return "系统定位服务或设备位置暂不可用。";
  }
  if (error?.code === 3) {
    return "定位超时。请确认 Windows 定位服务已开启后重试。";
  }
  return `定位失败：${error?.message || "未知错误"}`;
}

function locationContextAllowed() {
  const localhost = ["localhost", "127.0.0.1", "[::1]"].includes(
    location.hostname,
  );
  return window.isSecureContext || localhost;
}

function stopRealtimeLocation(showMessage = false) {
  if (state.locationWatchId !== null && navigator.geolocation) {
    navigator.geolocation.clearWatch(state.locationWatchId);
  }
  state.locationWatchId = null;
  state.realtimeLocation = false;
  el.realtimeToggle.checked = false;
  if (showMessage) {
    el.locationMode.textContent = state.currentPosition ? "已停止" : "按需开启";
  }
  syncControls();
}

function startRealtimeLocation() {
  if (state.realtimeLocation || state.locating) return;
  if (!navigator.geolocation) {
    el.realtimeToggle.checked = false;
    showToast("当前浏览器不支持定位。");
    return;
  }
  if (!locationContextAllowed()) {
    el.realtimeToggle.checked = false;
    showToast("浏览器定位要求 HTTPS 或 localhost。");
    return;
  }

  state.locating = true;
  state.realtimeLocation = true;
  el.realtimeToggle.checked = true;
  el.locationTitle.textContent = "正在开启随行定位";
  el.locationDetail.textContent = "等待 Windows 与浏览器返回位置。";
  syncControls();

  state.locationWatchId = navigator.geolocation.watchPosition(
    (position) => {
      state.locating = false;
      handleBrowserPosition(position, true);
      syncControls();
    },
    (error) => {
      state.locating = false;
      stopRealtimeLocation(false);
      el.locationTitle.textContent = "实时定位没有开启";
      el.locationDetail.textContent = locationErrorMessage(error);
      showToast(locationErrorMessage(error), 4500);
    },
    {
      enableHighAccuracy: true,
      maximumAge: 5000,
      timeout: 15000,
    },
  );
}

function requestSingleLocation() {
  if (state.locating) return;
  if (!navigator.geolocation) {
    showToast("当前浏览器不支持定位。");
    return;
  }
  if (!locationContextAllowed()) {
    showToast("浏览器定位要求 HTTPS 或 localhost。");
    return;
  }
  if (!socketReady()) {
    showToast("Host 尚未连接，位置没有发送。");
    return;
  }

  state.locating = true;
  el.locationTitle.textContent = "正在获取单次位置";
  el.locationDetail.textContent = "只取一次，不会在后台持续监听。";
  syncControls();
  navigator.geolocation.getCurrentPosition(
    (position) => {
      state.locating = false;
      handleBrowserPosition(position, false);
      syncControls();
    },
    (error) => {
      state.locating = false;
      el.locationTitle.textContent = "定位没有完成";
      el.locationDetail.textContent = locationErrorMessage(error);
      showToast(locationErrorMessage(error), 4500);
      syncControls();
    },
    {
      enableHighAccuracy: true,
      maximumAge: 0,
      timeout: 15000,
    },
  );
}

function useMockLocation() {
  stopRealtimeLocation(false);
  const position = normalizePosition(
    {
      latitude: 30.5928,
      longitude: 114.3055,
      accuracy: 20,
    },
    "mock",
    true,
  );
  setLocationUi(position, {
    source: "明确标注的模拟位置",
    isMock: true,
    realtime: false,
  });
  if (!sendCurrentLocation(position, true)) {
    showToast("模拟位置已显示，Host 连接后可重新发送。");
  } else {
    showToast("已发送明确标注的模拟位置。");
  }
}

function openCurrentMap() {
  if (!state.currentPosition) {
    showToast("还没有可用位置，请先定位。");
    return;
  }
  const position = state.currentPosition;
  const url =
    "https://uri.amap.com/marker" +
    `?position=${position.longitude},${position.latitude}` +
    `&name=${encodeURIComponent(position.isMock ? "模拟当前位置" : "当前位置")}` +
    "&coordinate=gaode&callnative=1&src=SAIGCityAgent";
  const opened = window.open(url, "_blank");
  if (opened) {
    opened.opener = null;
  } else {
    showToast("浏览器拦截了新窗口，请允许本站打开外部地图。");
  }
}

function chooseVoice(languageMode) {
  if (!supportsSpeechSynthesis) return null;
  const voices = window.speechSynthesis.getVoices();
  const languagePrefix = languageMode === "en" ? "en" : "zh";
  return (
    voices.find(
      (voice) =>
        voice.lang?.toLowerCase().startsWith(languagePrefix) &&
        /xiaoxiao|female|女|huihui|tingting|aria|jenny|samantha/i.test(
          voice.name,
        ),
    ) ||
    voices.find((voice) =>
      voice.lang?.toLowerCase().startsWith(languagePrefix),
    ) ||
    null
  );
}

function stopSpeaking() {
  if (supportsSpeechSynthesis) window.speechSynthesis.cancel();
  state.speaking = false;
  state.speechUtterance = null;
  syncControls();
}

function speak(text) {
  if (
    !supportsSpeechSynthesis ||
    !state.voiceReplyEnabled ||
    !textValue(text).trim()
  ) {
    return;
  }
  stopSpeaking();
  const utterance = new SpeechSynthesisUtterance(textValue(text).trim());
  utterance.lang =
    state.languageMode === "en" ? "en-US" : "zh-CN";
  utterance.rate = 1.08;
  utterance.pitch = 1.05;
  utterance.volume = 1;
  const voice = chooseVoice(state.languageMode);
  if (voice) utterance.voice = voice;
  utterance.onstart = () => {
    state.speaking = true;
    syncControls();
  };
  utterance.onend = () => {
    state.speaking = false;
    state.speechUtterance = null;
    syncControls();
  };
  utterance.onerror = () => {
    state.speaking = false;
    state.speechUtterance = null;
    syncControls();
  };
  state.speechUtterance = utterance;
  state.speaking = true;
  syncControls();
  window.speechSynthesis.speak(utterance);
}

function resetSpeechRecognition() {
  state.recognition = null;
  state.recognitionTranscript = "";
  state.listening = false;
  syncControls();
}

function stopVoiceInput(submit = false) {
  if (!state.recognition) return;
  state.recognition.shouldSubmit = submit;
  try {
    state.recognition.stop();
  } catch {
    resetSpeechRecognition();
  }
}

function startVoiceInput() {
  if (!SpeechRecognition) {
    showToast("当前浏览器不支持语音识别，请直接输入。");
    return;
  }
  if (state.generationActive || !socketReady()) {
    return;
  }
  stopSpeaking();
  const recognition = new SpeechRecognition();
  recognition.lang =
    state.languageMode === "en" ? "en-US" : "zh-CN";
  recognition.continuous = false;
  recognition.interimResults = true;
  recognition.maxAlternatives = 1;
  recognition.shouldSubmit = true;
  state.recognition = recognition;
  state.recognitionTranscript = "";
  state.listening = true;
  syncControls();

  recognition.onresult = (event) => {
    let finalText = "";
    let interimText = "";
    for (let index = event.resultIndex; index < event.results.length; index += 1) {
      const result = event.results[index];
      const transcript = result[0]?.transcript || "";
      if (result.isFinal) finalText += transcript;
      else interimText += transcript;
    }
    state.recognitionTranscript += finalText;
    el.messageInput.value =
      `${state.recognitionTranscript}${interimText}`.trim();
    autoResizeInput();
    syncControls();
  };
  recognition.onerror = (event) => {
    const ignored = ["aborted", "no-speech"].includes(event.error);
    resetSpeechRecognition();
    if (!ignored) showToast(`语音识别失败：${event.error || "未知错误"}`);
  };
  recognition.onend = () => {
    const shouldSubmit = recognition.shouldSubmit;
    const transcript = state.recognitionTranscript.trim();
    resetSpeechRecognition();
    if (shouldSubmit && transcript) {
      sendMessage(transcript);
    } else if (shouldSubmit && !transcript) {
      showToast("没有识别到语音，请再试一次。");
    }
  };
  try {
    recognition.start();
  } catch {
    resetSpeechRecognition();
    showToast("语音识别未能启动，请稍后重试。");
  }
}

function toggleVoiceInput() {
  if (state.listening) {
    stopVoiceInput(true);
  } else {
    startVoiceInput();
  }
}

function send(type, payload = {}, occurredAt = new Date().toISOString()) {
  if (!socketReady()) return false;
  state.sequence += 1;
  try {
    state.socket.send(
      JSON.stringify({
        type,
        session_id: state.sessionId,
        seq: state.sequence,
        occurred_at: occurredAt,
        payload,
      }),
    );
    return true;
  } catch {
    return false;
  }
}

function sendMessage(textOverride) {
  const message =
    typeof textOverride === "string"
      ? textOverride.trim()
      : el.messageInput.value.trim();
  if (!message || state.generationActive) return;
  if (!socketReady()) {
    showToast("Host 尚未连接，消息没有发送。");
    return;
  }
  state.lastTurnTime = currentWuhanTime();
  const occurredAt = state.lastTurnTime.iso_utc;
  renderCapabilityStatuses();
  stopSpeaking();
  removePendingActionCards();
  const sent = send(
    "user_message",
    {
      text: message,
      language_mode: state.languageMode,
    },
    occurredAt,
  );
  if (!sent) {
    showToast("消息发送失败，请检查 Host 连接。");
    return;
  }
  state.lastUserText = message;
  appendUserMessage(message, occurredAt);
  el.messageInput.value = "";
  autoResizeInput();
  state.sessionState = "THINKING";
  state.interruptRequested = false;
  el.sessionState.textContent = "思考中";
  setGenerating(true);
}

function requestInterrupt() {
  if (!state.generationActive || state.interruptRequested) return;
  state.interruptRequested = true;
  syncControls();
  if (!send("interrupt", { reason: "user_stop" })) {
    state.interruptRequested = false;
    syncControls();
    showToast("停止请求没有送达 Host。");
  }
}

function appendEvent(type, sessionStateValue) {
  const signature = `${textValue(type)}:${textValue(
    sessionStateValue,
    state.sessionState,
  )}`;
  const now = Date.now();
  if (
    type === "session_state" &&
    signature === state.lastEventSignature &&
    now - state.lastEventAt < 1000
  ) {
    return;
  }
  state.lastEventSignature = signature;
  state.lastEventAt = now;
  const line = make("p", {
    text:
      `${new Date().toLocaleTimeString()} · ${textValue(type, "event")} · ` +
      `${textValue(sessionStateValue, state.sessionState)}`,
  });
  el.eventLog.prepend(line);
  while (el.eventLog.children.length > 24) el.eventLog.lastElementChild.remove();
  el.eventLog.hidden = false;
}

function handleSessionStatePayload(payload = {}) {
  if (Number.isSafeInteger(payload.last_client_seq)) {
    state.sequence = Math.max(state.sequence, payload.last_client_seq);
  }
  const plainGeneralDelivery = Boolean(
    payload.task?.delivery &&
      isPlainGeneralReply({
        delivery: payload.task.delivery,
        task: payload.task,
      }),
  );
  if (payload.location) {
    const latitude = payload.location.latitude;
    const longitude = payload.location.longitude;
    const accuracy = payload.location.accuracy_m;
    if (
      finiteNumber(latitude) &&
      finiteNumber(longitude) &&
      finiteNumber(accuracy)
    ) {
      setLocationUi(
        {
          latitude,
          longitude,
          accuracy,
          capturedAt:
            payload.location.captured_at || new Date().toISOString(),
          source: payload.location.source || "browser",
          isMock: Boolean(payload.location.is_mock),
          displayAddress: payload.location.display_address || "",
          addressSource: payload.location.address_source || "",
          addressLevel: payload.location.address_level || "",
        },
        {
          source: payload.location.address_source || "Host 已接收",
          isMock: Boolean(payload.location.is_mock),
          realtime: state.realtimeLocation,
        },
      );
    }
  }
  if (payload.pending_action) renderAction(payload.pending_action);
  if (payload.last_plan) {
    renderPlan(
      payload.last_plan,
      `plan:${payload.last_plan.route_id || payload.last_plan.title || "current"}`,
    );
  }
  if (payload.task?.delivery) {
    const delivery = payload.task.delivery;
    const deliveryKey = deliveryCardKey(delivery, "restored");
    if (plainGeneralDelivery) {
      renderRestoredGeneralReply(delivery, deliveryKey);
    } else {
      renderDelivery(delivery, deliveryKey);
    }
  }
  if (payload.audit && !plainGeneralDelivery) {
    renderAudit(
      payload.audit,
      `audit:${payload.audit.run_id || "current"}`,
    );
  }
  if (payload.restored_notice) {
    appendSystemMessage(payload.restored_notice, false, {
      preserveWelcome: true,
      key: `restored:${state.sessionId}:${payload.restored_notice}`,
    });
  }
}

function handleServerEvent(event) {
  if (!event?.type) return;
  const payload = event.payload || {};

  if (event.type === "assistant_started") {
    if (payload.provider) setModel(payload.provider);
    startAssistantStream(event);
    setGenerating(true);
  } else if (event.type === "assistant_delta") {
    const stream = startAssistantStream(event);
    stream.rawText += textValue(payload.delta);
    stream.bubble.textContent = normalizeDisplayText(stream.rawText);
  } else if (event.type === "assistant_completed") {
    state.stream?.bubble.classList.remove("streaming");
    if (payload.provider) {
      setModel(payload.provider, Boolean(payload.degraded));
    }
  } else if (event.type === "assistant_cancelled") {
    finishCancelledStream(
      payload.already_stopped
        ? "生成已经停止。"
        : "已停止当前生成，旧回答不会继续回写。",
    );
    state.interruptRequested = false;
    appendSystemMessage("已停止。没有自动恢复，也不会继续未确认动作。");
  } else if (event.type === "assistant_message") {
    finalizeAssistantMessage(payload);
  } else if (event.type === "session_state") {
    handleSessionStatePayload(payload);
  } else if (event.type === "plan_candidate") {
    renderPlan(
      payload.plan,
      `plan:${payload.plan?.route_id || payload.plan?.title || "current"}`,
    );
  } else if (event.type === "action_proposal") {
    renderAction(payload.action);
  } else if (event.type === "receipt") {
    renderReceipt(payload.receipt || {}, payload.audit);
  } else if (event.type === "error") {
    setActionBusy(false);
    setGenerating(false);
    if (shouldClearPendingActionOnError(payload.code)) {
      removePendingActionCards();
    }
    appendSystemMessage(
      textValue(payload.message, textValue(payload.code, "Host 返回错误")),
      true,
    );
  }

  if (event.state) setSessionState(event.state);
  if (
    event.state === "INTERRUPTED" &&
    state.pendingAction
  ) {
    removePendingActionCards();
  }
  appendEvent(event.type, event.state);
  syncControls();
  applyUiLanguage(state.languageMode);
}

function showPairPanel(message) {
  state.pairingRequired = true;
  el.pairPanel.hidden = false;
  el.pairDetail.textContent =
    message || "请输入 Host 启动时显示的一次性配对码。";
  el.pairInput.focus();
  syncControls();
}

function hidePairPanel() {
  state.pairingRequired = false;
  el.pairPanel.hidden = true;
  syncControls();
}

async function pairHost() {
  if (state.pairingBusy) return;
  const code = el.pairInput.value.trim();
  if (code.length < 12) {
    el.pairDetail.textContent = "配对码至少 12 位。";
    return;
  }
  state.pairingBusy = true;
  syncControls();
  el.pairDetail.textContent = "正在验证一次性配对码。";
  try {
    const response = await fetch("/api/pair", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code }),
    });
    if (!response.ok) {
      el.pairDetail.textContent =
        response.status === 429
          ? "尝试次数过多，请等待一分钟后重试。"
          : response.status === 403
            ? "页面来源不允许连接此 Host。"
            : "配对码错误或已经使用。";
      return;
    }
    el.pairInput.value = "";
    hidePairPanel();
    state.manualClose = true;
    state.socket?.close();
    state.socket = null;
    state.manualClose = false;
    await resolveSession();
  } catch {
    el.pairDetail.textContent = "配对请求失败，请确认 Host 仍在运行。";
  } finally {
    state.pairingBusy = false;
    syncControls();
  }
}

function closeSocket() {
  state.manualClose = true;
  if (state.reconnectTimer) window.clearTimeout(state.reconnectTimer);
  state.reconnectTimer = null;
  state.socket?.close();
  state.socket = null;
  state.stream = null;
  state.generationActive = false;
  state.interruptRequested = false;
}

function connectSocket() {
  if (!state.sessionId) return;
  if (
    state.socket &&
    [WebSocket.OPEN, WebSocket.CONNECTING].includes(state.socket.readyState)
  ) {
    return;
  }
  const protocol = location.protocol === "https:" ? "wss" : "ws";
  const socket = new WebSocket(
    `${protocol}://${location.host}/ws/${encodeURIComponent(state.sessionId)}`,
  );
  state.socket = socket;
  state.manualClose = false;
  setConnection("connecting", "正在连接");

  socket.addEventListener("open", () => {
    if (state.socket !== socket) return;
    state.reconnectAttempts = 0;
    hidePairPanel();
    setConnection("ready", "Host 已连接");
    if (state.currentPosition) sendCurrentLocation(state.currentPosition);
    refreshProviderStatus();
    refreshWebSearchStatus();
  });
  socket.addEventListener("close", (event) => {
    if (state.socket !== socket) return;
    state.socket = null;
    setGenerating(false);
    setConnection("offline", "Host 已断开");
    if (state.manualClose) return;
    if ([4401, 4403, 4404].includes(event.code)) {
      if (event.code === 4404) {
        recoverSession();
      } else {
        showPairPanel(
          event.code === 4401
            ? "连接授权已失效，请重新与当前临时 Host 配对。"
            : "页面来源不在 Host 的允许列表中。",
        );
      }
      return;
    }
    scheduleReconnect();
  });
  socket.addEventListener("error", () => {
    if (state.socket === socket) setConnection("error", "连接错误");
  });
  socket.addEventListener("message", (event) => {
    try {
      handleServerEvent(JSON.parse(event.data));
    } catch {
      appendSystemMessage("收到无法解析的 Host 事件。", true);
    }
  });
}

function scheduleReconnect() {
  if (state.manualClose || state.reconnectTimer) return;
  const delay = Math.min(
    1000 * 2 ** Math.min(state.reconnectAttempts, 3),
    8000,
  );
  state.reconnectAttempts += 1;
  setConnection(
    "connecting",
    state.reconnectAttempts > 3
      ? "Host 未连接 · 自动重试"
      : `断开 · ${Math.ceil(delay / 1000)} 秒后重连`,
  );
  if (state.reconnectAttempts === 5) {
    showToast("Host 尚未恢复，页面会继续自动重试。", 5000);
  }
  state.reconnectTimer = window.setTimeout(() => {
    state.reconnectTimer = null;
    if (state.sessionId) connectSocket();
    else recoverSession();
  }, delay);
}

function forgetSessionUrlParam() {
  try {
    const url = new URL(location.href);
    url.searchParams.delete("session");
    history.replaceState(null, "", url);
  } catch {}
}

function forgetSessionIdentity() {
  state.sessionId = null;
  try {
    localStorage.removeItem("saig.session_id");
  } catch {}
  forgetSessionUrlParam();
}

async function recoverSession() {
  if (state.sessionRecoveryBusy) return false;
  state.sessionRecoveryBusy = true;
  closeSocket();
  forgetSessionIdentity();
  setConnection("connecting", "会话已更新 · 正在重连");
  try {
    const recovered = await resolveSession();
    if (recovered) {
      await Promise.all([
        refreshProviderStatus(),
        refreshWebSearchStatus(),
      ]);
    }
    return recovered;
  } catch {
    setConnection("offline", "Host 未连接");
    scheduleReconnect();
    return false;
  } finally {
    state.sessionRecoveryBusy = false;
  }
}

function resetLocationSurface() {
  stopRealtimeLocation(false);
  state.currentPosition = null;
  state.lastSentAt = 0;
  state.lastSentPosition = null;
  el.locationTitle.textContent = "随行定位未开启";
  el.locationMode.textContent = "按需开启";
  el.locationDetail.textContent =
    "打开定位后，接待员才能结合当前位置讲解和排路线。";
  el.locationMeta.textContent = "";
  el.locationMeta.hidden = true;
  el.mapButton.disabled = true;
}

function clearConversationSurface() {
  for (const child of [...el.messages.children]) {
    if (child !== el.welcomeCard) child.remove();
  }
  state.sessionCards.clear();
  state.stream = null;
  state.pendingAction = null;
  state.actionBusy = false;
  state.generationActive = false;
  state.interruptRequested = false;
  state.lastAudit = null;
  state.currentProvider = "";
  state.noticeKeys.clear();
  state.lastEventSignature = "";
  state.lastEventAt = 0;
  el.eventLog.replaceChildren();
  el.eventLog.hidden = true;
  el.messageInput.value = "";
  autoResizeInput();
  resetLocationSurface();
  showWelcome();
  setModel("本地确定性");
  setSessionState("IDLE");
}

function applySessionView(session) {
  if (!session?.session_id) throw new Error("Host 没有返回会话编号。");
  state.sessionId = session.session_id;
  setSessionState(session.state || "IDLE");
  try {
    localStorage.setItem("saig.session_id", session.session_id);
  } catch {}
  try {
    const url = new URL(location.href);
    url.searchParams.set("session", session.session_id);
    history.replaceState(null, "", url);
  } catch {}
  handleSessionStatePayload({
    location: session.location,
    pending_action: session.pending_action,
    last_plan: session.last_plan,
    task: session.task,
    audit: session.audit,
    restored_notice: session.restored_notice,
  });
}

async function createSession() {
  closeSocket();
  const response = await fetch("/api/sessions", { method: "POST" });
  if (response.status === 401) {
    showPairPanel("Host 要求先完成一次性配对。");
    return false;
  }
  if (!response.ok) throw new Error("无法创建会话。");
  const data = await response.json();
  clearConversationSurface();
  applySessionView(data.session);
  connectSocket();
  return true;
}

function sessionActionText(zhText, enText) {
  return state.languageMode === "en" ? enText : zhText;
}

function setSessionDataFeedback(message) {
  if (el.sessionDataFeedback) el.sessionDataFeedback.textContent = message;
}

async function startNewSession() {
  if (state.sessionActionBusy) return;
  if (state.generationActive || state.pendingAction) {
    const confirmed = window.confirm(
      sessionActionText(
        "当前还有生成或待确认动作。开启新会话会结束当前上下文，但旧会话数据仍会保留。继续吗？",
        "A generation or pending action is still active. Starting a new session ends the current context but keeps the old session data. Continue?",
      ),
    );
    if (!confirmed) return;
  }
  state.sessionActionBusy = true;
  syncControls();
  closeSocket();
  try {
    const created = await createSession();
    if (!created) {
      if (state.sessionId) connectSocket();
      return;
    }
    const message = sessionActionText(
      "新会话已开始；旧会话数据仍保留。",
      "New session started; previous session data was kept.",
    );
    setSessionDataFeedback(message);
    showToast(message, 4200);
  } catch {
    if (state.sessionId) connectSocket();
    const message = sessionActionText(
      "新会话创建失败，已尝试恢复当前会话。",
      "Could not create a new session. The current session was restored.",
    );
    setSessionDataFeedback(message);
    showToast(message, 5000);
  } finally {
    state.sessionActionBusy = false;
    syncControls();
  }
}

async function clearCurrentSessionData() {
  if (state.sessionActionBusy) return;
  const sessionId = state.sessionId;
  if (!sessionId) {
    setSessionDataFeedback(
      sessionActionText("当前没有可清除的会话。", "There is no session to delete."),
    );
    return;
  }
  const confirmed = window.confirm(
    sessionActionText(
      "这会删除当前会话快照、事件账本和浏览器会话指针，并创建一个空白会话。模型 Key、语言设置和其他会话不会删除。继续吗？",
      "This deletes the current session snapshot, event ledger and browser session pointer, then creates a blank session. Model keys, language settings and other sessions are kept. Continue?",
    ),
  );
  if (!confirmed) return;
  state.sessionActionBusy = true;
  syncControls();
  closeSocket();
  let deleted = false;
  try {
    const response = await fetch(
      `/api/sessions/${encodeURIComponent(sessionId)}`,
      { method: "DELETE" },
    );
    if (response.status === 409) {
      throw new Error("SESSION_BUSY");
    }
    if (!response.ok) {
      throw new Error("SESSION_DELETE_FAILED");
    }
    deleted = true;
    clearConversationSurface();
    forgetSessionIdentity();
    const created = await createSession();
    const message = created
      ? sessionActionText(
          "当前会话数据已清除，并已创建空白会话。",
          "Current session data was deleted and a blank session was created.",
        )
      : sessionActionText(
          "当前会话数据已清除；新空白会话暂未连接。",
          "Current session data was deleted; the new blank session is not connected yet.",
        );
    setSessionDataFeedback(message);
    showToast(message, 5200);
  } catch (error) {
    const busy = String(error).includes("SESSION_BUSY");
    const message = busy
      ? sessionActionText(
          "当前仍在生成，请先停止后再清除。",
          "Generation is still active. Stop it before deleting the session.",
        )
      : sessionActionText(
          "当前会话数据没有清除；已尝试恢复会话。",
          "The current session was not deleted. The session was restored.",
        );
    setSessionDataFeedback(message);
    showToast(message, 5200);
    if (deleted) {
      clearConversationSurface();
      forgetSessionIdentity();
    } else {
      connectSocket();
    }
  } finally {
    state.sessionActionBusy = false;
    syncControls();
  }
}

async function createDemoSession({ confirmed = false } = {}) {
  if (
    !confirmed &&
    !window.confirm("评委模式会新建独立会话并清空当前对话，继续吗？")
  ) {
    return false;
  }
  closeSocket();
  const response = await fetch("/api/demo/sessions", { method: "POST" });
  if (!response.ok) {
    showToast(
      response.status === 403
        ? "评委模式只在未开启临时配对的本地演示 Host 可用。"
        : "无法创建评委演示会话。",
      4500,
    );
    return false;
  }
  const data = await response.json();
  clearConversationSurface();
  applySessionView(data.session);
  appendSystemMessage(
    `评委模式已就绪。${textValue(data.truth_notice)} 可以直接点示例任务或自由输入。`,
    false,
    {
      preserveWelcome: true,
      key: `judge:${state.sessionId}`,
    },
  );
  connectSocket();
  return true;
}

async function resolveSession() {
  if (demoMode) {
    return createDemoSession({ confirmed: true });
  }
  const candidates = [];
  try {
    const fromUrl = new URL(location.href).searchParams.get("session");
    if (fromUrl) candidates.push(fromUrl);
  } catch {}
  try {
    const saved = localStorage.getItem("saig.session_id");
    if (saved && !candidates.includes(saved)) candidates.push(saved);
  } catch {}

  for (const sessionId of candidates) {
    const response = await fetch(
      `/api/sessions/${encodeURIComponent(sessionId)}`,
    );
    if (response.status === 401) {
      showPairPanel("Host 要求先完成一次性配对。");
      return false;
    }
    if (!response.ok) continue;
    const data = await response.json();
    clearConversationSurface();
    applySessionView(data.session);
    connectSocket();
    return true;
  }
  return createSession();
}

function currentWuhanTime(now = new Date()) {
  const dateParts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Shanghai",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const timeParts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Shanghai",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  }).formatToParts(now);
  const part = (parts, type) =>
    parts.find((item) => item.type === type)?.value || "";
  const date =
    `${part(dateParts, "year")}-${part(dateParts, "month")}-` +
    `${part(dateParts, "day")}`;
  const time =
    `${part(timeParts, "hour")}:${part(timeParts, "minute")}:` +
    `${part(timeParts, "second")}`;
  const weekdayZh = new Intl.DateTimeFormat("zh-CN", {
    timeZone: "Asia/Shanghai",
    weekday: "long",
  }).format(now);
  const weekdayEn = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Shanghai",
    weekday: "long",
  }).format(now);
  return {
    epoch_ms: now.getTime(),
    iso_utc: now.toISOString(),
    timezone: "Asia/Shanghai",
    date,
    time,
    weekdayZh,
    weekdayEn,
    displayZh: `${date} ${weekdayZh} ${time}（Asia/Shanghai）`,
    displayEn: `${date} ${weekdayEn} ${time} (Asia/Shanghai)`,
  };
}

function capabilityUiText(zh, en) {
  return state.languageMode === "en" ? en : zh;
}

function setCapabilityStatus(node, text, tone) {
  if (!node) return;
  node.textContent = text;
  node.className = `capability-state is-${tone}`;
}

function renderCapabilityStatuses() {
  if (!el.capabilityCoreStatus) return;

  const connected = state.connection === "ready";
  const turnTime = state.lastTurnTime || currentWuhanTime();
  setCapabilityStatus(
    el.capabilityTimeStatus,
    state.languageMode === "en" ? turnTime.displayEn : turnTime.displayZh,
    "ready",
  );
  setCapabilityStatus(
    el.capabilityCoreStatus,
    connected
      ? capabilityUiText("已连接 · 可执行任务", "Connected · task ready")
      : state.connection === "connecting"
        ? capabilityUiText("连接中", "Connecting")
        : capabilityUiText("未连接", "Disconnected"),
    connected ? "ready" : state.connection === "connecting" ? "conditional" : "blocked",
  );

  const providerConfigured = Boolean(state.providerStatus?.configured);
  setCapabilityStatus(
    el.capabilityModelStatus,
    providerConfigured
      ? capabilityUiText("DeepSeek 已配置", "DeepSeek configured")
      : capabilityUiText("本地模式可用", "Local mode ready"),
    connected ? (providerConfigured ? "ready" : "conditional") : "blocked",
  );

  const searchEnabled = Boolean(state.webSearchStatus?.enabled);
  const searchProvider = textValue(
    state.webSearchStatus?.provider,
    el.webSearchProvider?.value || "bing",
  );
  const searchName =
    searchProvider === "bocha"
      ? "Bocha"
      : searchProvider === "tavily"
        ? "Tavily"
        : "Bing RSS";
  setCapabilityStatus(
    el.capabilitySearchStatus,
    searchEnabled
      ? `${searchName} · ${capabilityUiText("已开启", "On")}`
      : capabilityUiText("已关闭", "Off"),
    searchEnabled ? "ready" : "conditional",
  );

  setCapabilityStatus(
    el.capabilityMapStatus,
    state.currentPosition
      ? capabilityUiText("地图与动作入口可用", "Map and action entry ready")
      : capabilityUiText("等待定位", "Waiting for location"),
    state.currentPosition ? "ready" : "conditional",
  );

  setCapabilityStatus(
    el.capabilityLocationStatus,
    state.locating
      ? capabilityUiText("正在定位", "Locating")
      : state.realtimeLocation
        ? capabilityUiText("前台定位中", "Foreground live")
        : capabilityUiText("按需开启", "Enable when needed"),
    state.realtimeLocation ? "ready" : state.locating ? "conditional" : "conditional",
  );
}

function openCapabilities() {
  if (state.settingsOpen) closeSettings(false);
  state.capabilitiesOpen = true;
  el.capabilitiesBackdrop.hidden = false;
  el.capabilitiesButton.setAttribute("aria-expanded", "true");
  el.appFrame.inert = true;
  renderCapabilityStatuses();
  el.capabilitiesClose.focus();
}

function closeCapabilities(restoreFocus = true) {
  state.capabilitiesOpen = false;
  el.capabilitiesBackdrop.hidden = true;
  el.capabilitiesButton.setAttribute("aria-expanded", "false");
  el.appFrame.inert = state.settingsOpen || !el.mediaPreview.hidden;
  if (restoreFocus) el.capabilitiesButton.focus();
}

function openSettings() {
  if (state.capabilitiesOpen) closeCapabilities(false);
  state.settingsOpen = true;
  el.settingsBackdrop.hidden = false;
  el.settingsButton.setAttribute("aria-expanded", "true");
  el.appFrame.inert = true;
  el.settingsClose.focus();
  refreshProviderStatus();
  refreshWebSearchStatus();
}

function closeSettings(restoreFocus = true) {
  state.settingsOpen = false;
  el.settingsBackdrop.hidden = true;
  el.settingsButton.setAttribute("aria-expanded", "false");
  el.appFrame.inert = state.capabilitiesOpen || !el.mediaPreview.hidden;
  el.providerKeyInput.value = "";
  el.webSearchKeyInput.value = "";
  if (restoreFocus) el.settingsButton.focus();
  syncControls();
}

function isSettingsOrPreviewOpen() {
  return (
    state.capabilitiesOpen ||
    state.settingsOpen ||
    !el.mediaPreview.hidden
  );
}

el.sendButton.addEventListener("click", () => sendMessage());
el.stopButton.addEventListener("click", requestInterrupt);
el.micButton.addEventListener("click", toggleVoiceInput);
el.newSessionButton.addEventListener("click", startNewSession);
el.settingsNewSessionButton.addEventListener("click", startNewSession);
el.settingsClearSessionButton.addEventListener(
  "click",
  clearCurrentSessionData,
);
el.resumeButton.addEventListener("click", () => {
  if (!send("resume", {})) {
    showToast("继续请求没有送达 Host。");
    return;
  }
  state.interruptRequested = false;
  setSessionState("THINKING");
});
el.speechStopButton.addEventListener("click", stopSpeaking);

el.voiceReplyToggle.addEventListener("change", () => {
  state.voiceReplyEnabled = el.voiceReplyToggle.checked;
  try {
    localStorage.setItem("saig.voice_reply", String(state.voiceReplyEnabled));
  } catch {}
  if (!state.voiceReplyEnabled) stopSpeaking();
  syncControls();
});

el.languageModeSelect.addEventListener("change", () => {
  setLanguageMode(el.languageModeSelect.value);
});

el.messageInput.addEventListener("input", () => {
  autoResizeInput();
  syncControls();
});
el.messageInput.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
    event.preventDefault();
    sendMessage();
  }
});

el.realtimeToggle.addEventListener("change", () => {
  if (el.realtimeToggle.checked) startRealtimeLocation();
  else stopRealtimeLocation(true);
});
el.settingsLocateButton.addEventListener("click", requestSingleLocation);
el.settingsMockButton.addEventListener("click", useMockLocation);
el.mapButton.addEventListener("click", openCurrentMap);

el.capabilitiesButton.addEventListener("click", openCapabilities);
el.capabilitiesClose.addEventListener("click", () => closeCapabilities());
el.capabilitiesBackdrop.addEventListener("click", (event) => {
  if (event.target === el.capabilitiesBackdrop) closeCapabilities();
});

el.settingsButton.addEventListener("click", openSettings);
el.modelNoticeSettings.addEventListener("click", () => {
  openSettings();
  window.setTimeout(() => el.providerKeyInput.focus(), 80);
});
el.settingsClose.addEventListener("click", closeSettings);
el.settingsBackdrop.addEventListener("click", (event) => {
  if (event.target === el.settingsBackdrop) closeSettings();
});

el.pairInput.addEventListener("input", syncControls);
el.pairInput.addEventListener("keydown", (event) => {
  if (event.key === "Enter") pairHost();
});
el.pairButton.addEventListener("click", pairHost);
el.providerKeyInput.addEventListener("input", syncControls);
el.providerTestButton.addEventListener("click", () => providerAction("test"));
el.providerSaveButton.addEventListener("click", () =>
  providerAction("configure"),
);
el.providerClearButton.addEventListener("click", () =>
  providerAction("deterministic"),
);
el.webSearchKeyInput.addEventListener("input", syncControls);
el.webSearchProvider.addEventListener("change", syncControls);
el.webSearchTestButton.addEventListener("click", () =>
  webSearchAction("test"),
);
el.webSearchSaveButton.addEventListener("click", () =>
  webSearchAction("configure"),
);
el.webSearchDisableButton.addEventListener("click", () =>
  webSearchAction("disable"),
);

el.previewClose.addEventListener("click", closeMediaPreview);
el.mediaPreview.addEventListener("click", (event) => {
  if (event.target.dataset.closeMedia === "true") closeMediaPreview();
});

document.querySelectorAll("[data-prompt]").forEach((button) => {
  button.addEventListener("click", () => {
    if (!socketReady()) {
      showToast("Host 尚未连接，示例任务暂时不能发送。");
      return;
    }
    const prompt =
      state.languageMode === "en" && button.dataset.promptEn
        ? button.dataset.promptEn
        : button.dataset.prompt || "";
    if (button.closest("#capabilitiesDrawer")) closeCapabilities(false);
    sendMessage(prompt);
  });
});

window.addEventListener("keydown", (event) => {
  if (event.key !== "Escape") return;
  if (!el.mediaPreview.hidden) {
    closeMediaPreview();
    return;
  }
  if (state.settingsOpen) closeSettings();
  else if (state.capabilitiesOpen) closeCapabilities();
});

window.addEventListener("online", () => {
  if (state.sessionRecoveryBusy || socketReady()) return;
  if (state.sessionId) connectSocket();
  else recoverSession();
});
window.addEventListener("offline", () => {
  setConnection("offline", "网络已断开");
});
window.addEventListener("beforeunload", () => {
  state.manualClose = true;
  stopRealtimeLocation(false);
  stopSpeaking();
  if (state.reconnectTimer) window.clearTimeout(state.reconnectTimer);
  state.socket?.close();
});

function initializeVoiceReplyPreference() {
  try {
    const saved = localStorage.getItem("saig.voice_reply");
    state.voiceReplyEnabled = saved === "true";
  } catch {
    state.voiceReplyEnabled = false;
  }
  el.voiceReplyToggle.checked =
    supportsSpeechSynthesis && state.voiceReplyEnabled;
  state.voiceReplyEnabled =
    supportsSpeechSynthesis && state.voiceReplyEnabled;
}

function initializeLanguagePreference() {
  try {
    localStorage.removeItem("saig.language_mode");
  } catch {}
  state.languageMode = "zh-CN";
  el.languageModeSelect.value = state.languageMode;
  applyUiLanguage(state.languageMode);
}

async function startApplication() {
  initializeVoiceReplyPreference();
  initializeLanguagePreference();
  autoResizeInput();
  setModel("本地确定性");
  setConnection("connecting", "正在连接");
  setSessionState("IDLE");
  syncControls();
  state.entranceTimer = window.setTimeout(() => {
    el.entranceOverlay.classList.add("is-hidden");
  }, 900);
  try {
    await resolveSession();
    await refreshProviderStatus();
  } catch (error) {
    setConnection("offline", "Host 未连接");
    appendSystemMessage(error.message || "页面初始化失败。", true);
    scheduleReconnect();
  }
}

startApplication();
