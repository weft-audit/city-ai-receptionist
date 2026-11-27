import { http, webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { RoadAddress, RoadAddressProvider } from './RoadAddress';

export interface SessionView {
  session_id: string;
  state: string;
}

export interface SessionEnvelope {
  session: SessionView;
}

export interface DemoSessionEnvelope extends SessionEnvelope {
  demo_mode: boolean;
  examples: string[];
  truth_notice: string;
}

export interface PairEnvelope {
  paired: boolean;
  expires_in: number;
  access_token: string;
}

export interface GenerationInfo {
  generation_id?: string;
  provider?: string;
  degraded?: boolean;
}

export interface RouteStop {
  name: string;
  duration_minutes: number;
  note: string;
}

export interface RoutePlan {
  route_id?: string;
  title: string;
  estimated_total_minutes: number;
  available_minutes?: number;
  origin?: string;
  stops: RouteStop[];
  truth_boundary: string;
  source_file?: string;
  source_pages?: number[];
  change_summary?: string[];
  adaptation?: string[];
}

export interface ActionInfo {
  action: string;
  preview: string;
  adapter: string;
  action_id: string;
}

export interface ExternalLink {
  label: string;
  url: string;
}

export interface KnowledgeMedia {
  kind?: string;
  asset_id?: string;
  thumbnail_url?: string;
  preview_url?: string;
  page_url?: string;
  caption: string;
  source: string;
  source_domain?: string;
  origin?: string;
}

export interface ActionReceipt {
  status: string;
  message: string;
  adapter?: string;
  external_links?: ExternalLink[];
  order_started?: boolean;
}

export interface WeatherInfo {
  kind: string;
  city: string;
  day_label: string;
  condition: string;
  temperature_c: number;
  feels_like_c: number;
  humidity_percent: number;
  precipitation_mm: number;
  wind_kmh: number;
  high_c: number;
  low_c: number;
  precipitation_probability: number;
  observed_at: string;
  source: string;
  truth_boundary: string;
}

export interface PlaceInfo {
  name: string;
  category: string;
  district: string;
  area: string;
  summary: string;
  highlights: string[];
  map_url: string;
}

export interface CityServiceResult {
  kind: string;
  city?: string;
  day_label?: string;
  condition?: string;
  temperature_c?: number;
  feels_like_c?: number;
  humidity_percent?: number;
  precipitation_mm?: number;
  wind_kmh?: number;
  high_c?: number;
  low_c?: number;
  precipitation_probability?: number;
  observed_at?: string;
  source?: string;
  scope?: string;
  items?: PlaceInfo[];
  truth_boundary?: string;
  care_text?: string;
  care_speech?: string;
  care_trigger?: string;
}

export interface ConversationHistoryItem {
  role: string;
  text: string;
  created_at?: string;
}

export interface TaskState {
  task_id: string;
  revision: number;
  order_type: string;
  goal: string;
  status: string;
  constraints: Record<string, Object>;
  missing_info: string[];
  allowed_actions: string[];
  forbidden_actions: string[];
  change_summary: string[];
  delivery?: DeliveryInfo;
}

export interface DeliverySource {
  title?: string;
  file?: string;
  pages?: number[];
  url?: string;
  kind?: string;
  site_name?: string;
  published_at?: string;
  accessed_at?: string;
}

export interface DeliveryActionInfo {
  action_id?: string;
  action?: string;
  status?: string;
  preview?: string;
  order_started?: boolean;
}

export interface JourneyPlaceInfo {
  id: string;
  name: string;
  address: string;
  category: string;
  distance_m: number;
  latitude: number;
  longitude: number;
  map_url: string;
}

export interface JourneyInfo {
  status: string;
  origin: string;
  destination: string;
  departure_date: string;
  transport_code: string;
  transport_summary: string;
  arrival_hub: string;
  hotel_radius_m: number;
  food_radius_m: number;
  hotels: JourneyPlaceInfo[];
  selected_hotel_index: number;
  foods: JourneyPlaceInfo[];
  rail_query_url: string;
  hotel_search_url: string;
  food_search_url: string;
  failure_reason: string;
  truth_boundary: string;
}

export interface DeliveryInfo {
  delivery_id: string;
  task_id: string;
  revision: number;
  order_type: string;
  title: string;
  summary: string;
  steps: string[];
  constraints: Record<string, Object>;
  sources: DeliverySource[];
  media_count: number;
  status: string;
  truth_boundary: string;
  updated_at: string;
  action?: DeliveryActionInfo;
  journey?: JourneyInfo;
}

export interface AffectSignal {
  emoji: string;
  label: string;
  tone: string;
  representation: string;
}

export interface ProcessStep {
  kind: string;
  label: string;
  detail: string;
  status: string;
}

export interface ExecutionProcess {
  summary: string[];
  steps: ProcessStep[];
  truth_boundary: string;
}

export interface ServerPayload {
  text?: string;
  display_text?: string;
  speech_text?: string;
  delta?: string;
  generation_id?: string;
  provider?: string;
  code?: string;
  message?: string;
  generation?: GenerationInfo;
  plan?: RoutePlan;
  action?: ActionInfo;
  receipt?: ActionReceipt;
  pending_action?: ActionInfo;
  last_plan?: RoutePlan;
  service?: CityServiceResult;
  media?: KnowledgeMedia[];
  conversation_history?: ConversationHistoryItem[];
  care_text?: string;
  care_trigger?: string;
  restored_notice?: string;
  bilingual_enabled?: boolean;
  language_mode?: string;
  task?: TaskState;
  delivery?: DeliveryInfo;
  process?: ExecutionProcess;
  affect?: AffectSignal;
}

export interface ServerEvent {
  type: string;
  state?: string;
  occurred_at?: string;
  payload?: ServerPayload;
}

export interface SaigClientCallbacks {
  onStatus: (text: string) => void;
  onConnectionChange: (connected: boolean) => void;
  onEvent: (event: ServerEvent) => void;
  onError: (text: string) => void;
}

export interface ContextLocation {
  latitude: number;
  longitude: number;
  accuracy_m: number;
  captured_at: string;
  source: string;
  is_mock: boolean;
  display_address: string;
  address_source: string;
  address_level: string;
}

interface HttpResult {
  status: number;
  body: string;
}

interface RoadAddressEnvelope {
  country?: string;
  province?: string;
  city?: string;
  county?: string;
  township?: string;
  neighborhood?: string;
  road_name?: string;
  road_distance_m?: number | null;
  display_address?: string;
  source?: string;
  truth_boundary?: string;
}

interface ClientEventPayload {
  text?: string;
  reason?: string;
  location?: ContextLocation;
  action_id?: string;
  language_mode?: string;
}

interface ClientEventEnvelope {
  type: string;
  session_id: string;
  seq: number;
  occurred_at: string;
  payload: ClientEventPayload;
}

export class SaigClient implements RoadAddressProvider {
  private socket: webSocket.WebSocket | null = null;
  private sessionId: string = '';
  private baseUrl: string = '';
  private sequence: number = 0;
  private callbacks: SaigClientCallbacks;
  private accessToken: string = '';
  private languageMode: string = 'zh-CN';
  private manualDisconnect: boolean = false;
  private reconnectAttempts: number = 0;
  private reconnectScheduled: boolean = false;
  private reconnectTimer: number = -1;

  constructor(callbacks: SaigClientCallbacks) {
    this.callbacks = callbacks;
  }

  async connect(
    baseUrl: string,
    pairingCode: string,
    preferredSessionId: string = ''
  ): Promise<string> {
    await this.disconnect();
    this.manualDisconnect = false;
    this.baseUrl = baseUrl.trim().replace(/\/+$/, '');
    if (!this.baseUrl.startsWith('http://') && !this.baseUrl.startsWith('https://')) {
      throw new Error('Host 地址必须以 http:// 或 https:// 开头');
    }

    let token = '';
    let resumed = false;
    if (preferredSessionId.trim().length > 0 && pairingCode.trim().length === 0) {
      const existing = await this.getJson(
        `/api/sessions/${encodeURIComponent(preferredSessionId.trim())}`,
        ''
      );
      if (existing.status === 200) {
        this.sessionId = preferredSessionId.trim();
        resumed = true;
      }
    }

    let sessionResult: HttpResult;
    if (resumed) {
      sessionResult = { status: 200, body: '' };
    } else {
      sessionResult = await this.postJson('/api/sessions', '{}', '');
    }
    if (sessionResult.status === 401) {
      if (pairingCode.trim().length < 12) {
        throw new Error('Host 需要配对，请输入至少 12 位配对码');
      }
      const pairBody = JSON.stringify({ code: pairingCode.trim() });
      const pairResult = await this.postJson('/api/pair', pairBody, '');
      if (pairResult.status !== 200) {
        throw new Error(`配对失败（HTTP ${pairResult.status}）`);
      }
      const pair = JSON.parse(pairResult.body) as PairEnvelope;
      token = pair.access_token;
      sessionResult = await this.postJson('/api/sessions', '{}', token);
    }
    if (sessionResult.status !== 200) {
      throw new Error(`创建会话失败（HTTP ${sessionResult.status}）`);
    }

    if (!resumed) {
      const sessionEnvelope = JSON.parse(sessionResult.body) as SessionEnvelope;
      this.sessionId = sessionEnvelope.session.session_id;
    }
    this.accessToken = token;
    this.sequence = 0;
    await this.openSocket(token);
    this.callbacks.onStatus('Host 已连接');
    return this.sessionId;
  }

  async createNewSession(): Promise<string> {
    if (this.baseUrl.length === 0) {
      throw new Error('Host 地址为空');
    }
    const token = this.accessToken;
    const previousSessionId = this.sessionId;
    await this.closeSocketForSessionChange();
    let sessionResult: HttpResult;
    try {
      sessionResult = await this.postJson('/api/sessions', '{}', token);
    } catch (error) {
      await this.reopenExistingSession(previousSessionId, token);
      throw new Error(
        error instanceof Error ? error.message : String(error)
      );
    }
    if (sessionResult.status === 401) {
      await this.reopenExistingSession(previousSessionId, token);
      throw new Error('Host 授权已失效，请重新连接并配对');
    }
    if (sessionResult.status !== 200) {
      await this.reopenExistingSession(previousSessionId, token);
      throw new Error(`创建会话失败（HTTP ${sessionResult.status}）`);
    }
    const envelope = JSON.parse(sessionResult.body) as SessionEnvelope;
    this.sessionId = envelope.session.session_id;
    this.sequence = 0;
    this.accessToken = token;
    this.manualDisconnect = false;
    await this.openSocket(token);
    this.callbacks.onStatus('新会话已开始');
    return this.sessionId;
  }

  async deleteCurrentSession(): Promise<void> {
    if (this.baseUrl.length === 0 || this.sessionId.length === 0) {
      throw new Error('当前没有可清除的 Host 会话');
    }
    const sessionId = this.sessionId;
    const token = this.accessToken;
    await this.closeSocketForSessionChange();
    let response: HttpResult;
    try {
      response = await this.deleteJson(
        `/api/sessions/${encodeURIComponent(sessionId)}`,
        token
      );
    } catch (error) {
      await this.reopenExistingSession(sessionId, token);
      throw new Error(
        error instanceof Error ? error.message : String(error)
      );
    }
    if (response.status === 404) {
      this.clearSessionIdentity();
      this.callbacks.onStatus('当前会话已不存在');
      return;
    }
    if (response.status === 409) {
      this.sessionId = sessionId;
      this.accessToken = token;
      this.manualDisconnect = false;
      await this.openSocket(token);
      throw new Error('当前仍在生成，请先停止后再清除');
    }
    if (response.status !== 200 && response.status !== 204) {
      this.sessionId = sessionId;
      this.accessToken = token;
      this.manualDisconnect = false;
      await this.openSocket(token);
      throw new Error(`清除会话失败（HTTP ${response.status}）`);
    }
    this.clearSessionIdentity();
    this.callbacks.onStatus('当前会话数据已清除');
  }

  async connectDemo(baseUrl: string): Promise<string> {
    await this.disconnect();
    this.manualDisconnect = false;
    this.baseUrl = baseUrl.trim().replace(/\/+$/, '');
    if (!this.baseUrl.startsWith('http://') && !this.baseUrl.startsWith('https://')) {
      throw new Error('Host 地址必须以 http:// 或 https:// 开头');
    }
    const response = await this.postJson('/api/demo/sessions', '{}', '');
    if (response.status !== 200) {
      throw new Error(
        response.status === 403
          ? '评委模式只在未开启临时配对的本机演示 Host 可用'
          : `评委模式创建失败（HTTP ${response.status}）`
      );
    }
    const envelope = JSON.parse(response.body) as DemoSessionEnvelope;
    this.sessionId = envelope.session.session_id;
    this.accessToken = '';
    this.sequence = 0;
    await this.openSocket('');
    this.callbacks.onStatus('评委模式已就绪');
    return this.sessionId;
  }

  async sendUserMessage(text: string): Promise<boolean> {
    const payload: ClientEventPayload = {
      text: text,
      language_mode: this.languageMode
    };
    return this.sendEvent('user_message', payload);
  }

  setLanguageMode(languageMode: string): void {
    this.languageMode = languageMode === 'en' ? 'en' : 'zh-CN';
  }

  async interrupt(): Promise<boolean> {
    const payload: ClientEventPayload = { reason: 'user_stop' };
    return this.sendEvent('interrupt', payload);
  }

  async resumeConversation(): Promise<boolean> {
    return this.sendEvent('resume', {});
  }

  async sendContextLocation(location: ContextLocation): Promise<boolean> {
    const payload: ClientEventPayload = { location: location };
    return this.sendEvent('context_update', payload);
  }

  async confirmAction(actionId: string): Promise<boolean> {
    const payload: ClientEventPayload = { action_id: actionId };
    return this.sendEvent('action_confirm', payload);
  }

  async cancelAction(actionId: string): Promise<boolean> {
    const payload: ClientEventPayload = { action_id: actionId };
    return this.sendEvent('action_cancel', payload);
  }

  async reverseGeocode(
    latitude: number,
    longitude: number
  ): Promise<RoadAddress | null> {
    if (this.baseUrl.length === 0) {
      return null;
    }
    const query =
      `?lat=${encodeURIComponent(latitude.toFixed(6))}` +
      `&lon=${encodeURIComponent(longitude.toFixed(6))}`;
    const response = await this.getJson(
      `/api/reverse-geocode${query}`,
      this.accessToken
    );
    if (response.status !== 200) {
      return null;
    }
    const payload = JSON.parse(response.body) as RoadAddressEnvelope;
    const roadName = payload.road_name ?? '';
    if (roadName.trim().length === 0) {
      return null;
    }
    return {
      country: payload.country ?? '',
      province: payload.province ?? '',
      city: payload.city ?? '',
      county: payload.county ?? '',
      township: payload.township ?? '',
      neighborhood: payload.neighborhood ?? '',
      roadName: roadName,
      roadDistanceM: payload.road_distance_m ?? null,
      displayAddress: payload.display_address ?? '',
      source: payload.source ?? 'Host road geocoder',
      truthBoundary: payload.truth_boundary ?? ''
    };
  }

  async disconnect(): Promise<void> {
    this.manualDisconnect = true;
    this.cancelReconnect();
    if (this.socket === null) {
      this.sessionId = '';
      this.sequence = 0;
      this.accessToken = '';
      this.callbacks.onConnectionChange(false);
      this.callbacks.onStatus('未连接');
      return;
    }
    try {
      await this.socket.close({ code: 1000, reason: 'client_disconnect' });
    } catch (_) {
    }
    this.socket = null;
    this.sessionId = '';
    this.sequence = 0;
    this.accessToken = '';
    this.reconnectAttempts = 0;
    this.callbacks.onConnectionChange(false);
    this.callbacks.onStatus('未连接');
  }

  private async closeSocketForSessionChange(): Promise<void> {
    this.manualDisconnect = true;
    this.cancelReconnect();
    if (this.socket !== null) {
      try {
        await this.socket.close({ code: 1000, reason: 'session_change' });
      } catch (_) {
      }
    }
    this.socket = null;
    this.sequence = 0;
    this.callbacks.onConnectionChange(false);
  }

  private async reopenExistingSession(
    sessionId: string,
    token: string
  ): Promise<void> {
    if (sessionId.length === 0) {
      return;
    }
    this.sessionId = sessionId;
    this.accessToken = token;
    this.manualDisconnect = false;
    try {
      await this.openSocket(token);
    } catch (_) {
    }
  }

  private clearSessionIdentity(): void {
    this.socket = null;
    this.sessionId = '';
    this.sequence = 0;
    this.accessToken = '';
    this.manualDisconnect = true;
    this.cancelReconnect();
    this.callbacks.onConnectionChange(false);
  }

  private async postJson(path: string, body: string, token: string): Promise<HttpResult> {
    const request = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Content-Type': 'application/json'
      };
      if (token.length > 0) {
        headers['Authorization'] = `Bearer ${token}`;
      }
      const response = await request.request(`${this.baseUrl}${path}`, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: body,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000,
        readTimeout: 20000
      });
      const responseBody =
        typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
      return {
        status: response.responseCode,
        body: responseBody
      };
    } finally {
      request.destroy();
    }
  }

  private async getJson(path: string, token: string): Promise<HttpResult> {
    const request = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json'
      };
      if (token.length > 0) {
        headers['Authorization'] = `Bearer ${token}`;
      }
      const response = await request.request(
        `${this.baseUrl}${path}`,
        {
          method: http.RequestMethod.GET,
          header: headers,
          connectTimeout: 10000,
          readTimeout: 10000
        }
      );
      const responseBody = typeof response.result === 'string'
        ? response.result
        : '';
      return {
        status: response.responseCode,
        body: responseBody
      };
    } finally {
      request.destroy();
    }
  }

  private async deleteJson(path: string, token: string): Promise<HttpResult> {
    const request = http.createHttp();
    try {
      const headers: Record<string, string> = {
        'Accept': 'application/json'
      };
      if (token.length > 0) {
        headers['Authorization'] = `Bearer ${token}`;
      }
      const response = await request.request(
        `${this.baseUrl}${path}`,
        {
          method: http.RequestMethod.DELETE,
          header: headers,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 10000,
          readTimeout: 10000
        }
      );
      const responseBody = typeof response.result === 'string'
        ? response.result
        : '';
      return {
        status: response.responseCode,
        body: responseBody
      };
    } finally {
      request.destroy();
    }
  }

  private openSocket(token: string, isReconnect: boolean = false): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      let wsBase = this.baseUrl;
      if (wsBase.startsWith('https://')) {
        wsBase = `wss://${wsBase.substring(8)}`;
      } else {
        wsBase = `ws://${wsBase.substring(7)}`;
      }
      const socket = webSocket.createWebSocket();
      this.socket = socket;
      let opened = false;

      socket.on('open', (_err: BusinessError, _value: Object) => {
        opened = true;
        this.reconnectAttempts = 0;
        this.reconnectScheduled = false;
        this.callbacks.onConnectionChange(true);
        this.callbacks.onStatus(isReconnect ? 'Host 连接已恢复' : 'Host 已连接');
        resolve();
      });
      socket.on('message', (_err: BusinessError, value: string | ArrayBuffer) => {
        try {
          const raw = typeof value === 'string' ? value : this.decodeArrayBuffer(value);
          this.callbacks.onEvent(JSON.parse(raw) as ServerEvent);
        } catch (error) {
          this.callbacks.onError(`消息解析失败：${String(error)}`);
        }
      });
      socket.on('close', (err: BusinessError, result: webSocket.CloseResult) => {
        this.socket = null;
        this.callbacks.onConnectionChange(false);
        if (
          !this.manualDisconnect &&
          (result.code === 4401 || result.code === 4404)
        ) {
          this.cancelReconnect();
          this.sessionId = '';
          this.accessToken = '';
          this.callbacks.onStatus('会话已失效，请重新连接');
          reject(new Error(`连接关闭：${err?.message ?? result.reason}`));
          return;
        }
        if (!opened) {
          reject(new Error(`连接关闭：${err?.message ?? result.reason}`));
          return;
        }
        if (this.manualDisconnect) {
          this.callbacks.onStatus('未连接');
          return;
        }
        if (result.code !== 1000) {
          this.callbacks.onStatus(`连接已关闭（${result.code}）`);
        }
        this.scheduleReconnect();
      });
      socket.on('error', (error: BusinessError) => {
        this.socket = null;
        this.callbacks.onConnectionChange(false);
        this.callbacks.onError(`WebSocket 错误：${error.message}`);
        if (!opened) {
          reject(new Error(error.message));
        } else {
          this.scheduleReconnect();
        }
      });

      const options: webSocket.WebSocketRequestOptions = {};
      if (token.length > 0) {
        const headers: Record<string, string> = {
          'Authorization': `Bearer ${token}`
        };
        options.header = headers;
      }
      socket.connect(`${wsBase}/ws/${encodeURIComponent(this.sessionId)}`, options).catch((error: Error) => {
        this.socket = null;
        this.callbacks.onConnectionChange(false);
        reject(new Error(String(error)));
      });
    });
  }

  private scheduleReconnect(): void {
    if (
      this.manualDisconnect ||
      this.sessionId.length === 0 ||
      this.reconnectScheduled ||
      this.reconnectAttempts >= 5
    ) {
      if (this.reconnectAttempts >= 5 && !this.manualDisconnect) {
        this.callbacks.onStatus('重连失败，请重新连接');
      }
      return;
    }
    const delays: Array<number> = [1000, 2000, 4000, 8000, 15000];
    const delay = delays[this.reconnectAttempts];
    this.reconnectAttempts += 1;
    this.reconnectScheduled = true;
    this.callbacks.onStatus(`连接已断开，正在重连（${this.reconnectAttempts}/5）`);
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      this.reconnectScheduled = false;
      this.attemptReconnect();
    }, delay);
  }

  private attemptReconnect(): void {
    if (
      this.manualDisconnect ||
      this.sessionId.length === 0 ||
      this.socket !== null
    ) {
      return;
    }
    this.openSocket(this.accessToken, true).catch((_error: Error) => {
      this.scheduleReconnect();
    });
  }

  private cancelReconnect(): void {
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    this.reconnectScheduled = false;
    this.reconnectAttempts = 0;
  }

  private async sendEvent(type: string, payload: ClientEventPayload): Promise<boolean> {
    if (this.socket === null || this.sessionId.length === 0) {
      return false;
    }
    this.sequence += 1;
    const envelope: ClientEventEnvelope = {
      type: type,
      session_id: this.sessionId,
      seq: this.sequence,
      occurred_at: new Date().toISOString(),
      payload: payload
    };
    return this.socket.send(JSON.stringify(envelope));
  }

  private decodeArrayBuffer(value: ArrayBuffer): string {
    const bytes = new Uint8Array(value);
    let text = '';
    for (let index = 0; index < bytes.length; index += 1) {
      text += String.fromCharCode(bytes[index]);
    }
    return decodeURIComponent(escape(text));
  }
}
