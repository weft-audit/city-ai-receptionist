import {
  ActionInfo,
  AffectSignal,
  ContextLocation,
  DeliveryInfo,
  ExecutionProcess,
  ExternalLink,
  JourneyInfo,
  KnowledgeMedia,
  RoutePlan,
  TaskState
} from '../services/SaigClient';
import { AuditSummary } from '../audit/AuditContracts';

export interface SourceInfo {
  file: string;
  pages: number[];
}

export interface MediaRef {
  asset_id: string;
  caption: string;
  source: string;
  external_query?: string;
}

export interface ContentCard {
  id: string;
  title: string;
  text: string;
  tags: string[];
  keywords: string[];
  aliases?: string[];
  content_type?: string;
  media_refs?: MediaRef[];
  source: SourceInfo;
}

export interface ContentBundle {
  schema_version: string;
  cards: ContentCard[];
}

export interface RouteSeed {
  id: string;
  order: number;
  title: string;
  pdf_pages: number[];
  stops?: string[];
  stops_by_season?: Record<string, string[]>;
  best_for: string[];
}

export interface RouteSeedsBundle {
  schema_version: string;
  route_seeds: RouteSeed[];
}

export interface DemoRouteStop {
  name: string;
  duration_minutes: number;
  priority: number;
  note: string;
}

export interface DemoRouteVariant {
  max_minutes: number;
  stops: DemoRouteStop[];
}

export interface DemoRouteBundle {
  route_id: string;
  title: string;
  origin: string;
  source_pages: number[];
  variants: DemoRouteVariant[];
}

export interface MerchantEntry {
  name: string;
  category: string;
  tags: string[];
  district: string;
  area: string;
  summary: string;
  highlights: string[];
  map_keyword: string;
}

export interface MerchantBundle {
  city: string;
  source: string;
  entries: MerchantEntry[];
}

export interface LocalDataBundle {
  content: ContentBundle;
  routes: RouteSeedsBundle;
  demo_route: DemoRouteBundle;
  merchants: MerchantBundle;
}

export interface ContentHit {
  card: ContentCard;
  score: number;
  native_score?: number;
  coverage?: number;
  authority?: number;
  confidence?: number;
  semantic_score?: number;
  status?: string;
  channels?: string[];
}

export interface LocalConstraints {
  duration_minutes?: number;
  budget_cny_per_person?: number;
  party_size?: number;
  area?: string;
  start_area?: string;
  travel_origin?: string;
  travel_destination?: string;
  travel_time?: string;
  travel_modes?: string[];
  prefer_high_speed?: boolean;
  travel_origin_source?: string;
  travel_destination_source?: string;
  travel_time_source?: string;
  using_live_location: boolean;
  preferences: string[];
  has_elderly?: boolean;
  has_child?: boolean;
  low_walking?: boolean;
  avoid_cross_river?: boolean;
  avoid_queue?: boolean;
  weather_sensitive?: boolean;
}

export interface LocalPlaceItem {
  name: string;
  category: string;
  district: string;
  area: string;
  summary: string;
  highlights: string[];
  map_url: string;
}

export interface LocalCityServiceResult {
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
  source_label?: string;
  scope?: string;
  query?: string;
  items?: LocalPlaceItem[];
  truth_boundary?: string;
  care_text?: string;
  care_speech?: string;
  care_trigger?: string;
  journey?: JourneyInfo;
}

export interface LocalTimeContext {
  epoch_ms: number;
  iso_utc: string;
  timezone: string;
  local_date: string;
  local_time: string;
  weekday_zh: string;
  weekday_en: string;
  display_zh: string;
  display_en: string;
  speech_zh: string;
  speech_en: string;
}

export interface LocalTurnResult {
  intent: string;
  text: string;
  speech_text: string;
  task: TaskState;
  delivery: DeliveryInfo;
  process: ExecutionProcess;
  affect: AffectSignal;
  citations: ContentHit[];
  media: KnowledgeMedia[];
  plan?: RoutePlan;
  action?: ActionInfo;
  receipt?: LocalReceipt;
  service?: LocalCityServiceResult;
  journey?: JourneyInfo;
  web_search?: WebSearchTrace;
  time_context?: LocalTimeContext;
  provider: string;
  degraded: boolean;
  error_code?: string;
  audit: AuditSummary;
}

export interface LocalReceipt {
  status: string;
  message: string;
  adapter?: string;
  external_links?: ExternalLink[];
  order_started?: boolean;
  action_id?: string;
  permission_id?: string;
  audit_status?: string;
}

export interface LocalSettings {
  api_key_present: boolean;
  provider: string;
  model: string;
  endpoint: string;
}

export interface LocalCoreHealth {
  status: string;
  mode: string;
  cards: number;
  routes: number;
  merchants: number;
  api_key_present: boolean;
  provider: string;
  model: string;
  web_search_enabled: boolean;
  web_search_key_present: boolean;
  web_search_provider: string;
  web_search_status: string;
}

export interface LocalProviderTestResult {
  ok: boolean;
  code: string;
  message: string;
  latency_ms: number;
}

export interface WebSearchSource {
  title: string;
  url: string;
  site_name: string;
  snippet: string;
  summary?: string;
  published_at?: string;
  accessed_at: string;
  page_excerpt?: string;
}

export interface WebSearchTrace {
  status: string;
  reason_code: string;
  query: string;
  provider: string;
  sources: WebSearchSource[];
  pages_read: number;
  elapsed_ms: number;
  truth_boundary: string;
}

export interface WebSearchTestResult {
  ok: boolean;
  code: string;
  message: string;
  latency_ms: number;
  result_count: number;
  first_title: string;
  first_url: string;
}

export interface WebSearchSettings {
  enabled: boolean;
  provider: string;
  key_present: boolean;
  status: string;
}

export interface LocalLocationContext {
  context?: ContextLocation;
  display_address?: string;
  address_source?: string;
  address_level?: string;
  captured_at?: string;
  freshness?: string;
}
