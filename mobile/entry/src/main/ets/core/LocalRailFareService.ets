import { http } from '@kit.NetworkKit';
import {
  LocalCityServiceResult,
  LocalPlaceItem
} from './LocalCoreTypes';

const RAIL_BASE_URL = 'https://kyfw.12306.cn/otn/';
const RAIL_INIT_URL =
  'https://kyfw.12306.cn/otn/leftTicket/init?linktypeid=dc';
const RAIL_STATION_URL =
  'https://kyfw.12306.cn/otn/resources/js/framework/station_name.js';
const RAIL_QUERY_PATH_CANDIDATES: string[] = [
  'leftTicket/queryG',
  'leftTicket/queryZ',
  'leftTicket/queryA',
  'leftTicket/query'
];
const USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) ' +
    'Chrome/124.0.0.0 Safari/537.36';
const MOBILE_USER_AGENT =
  'Mozilla/5.0 (Linux; Android 13; HarmonyOS) ' +
    'AppleWebKit/537.36 Mobile Safari/537.36';
const MAX_TRAINS = 8;
const STATION_TTL_MS = 24 * 60 * 60 * 1000;

interface RailStation {
  name: string;
  telecode: string;
}

export function buildRailQueryPageUrl(
  originStation: string,
  destinationStation: string,
  departureDate: string
): string {
  const origin = originStation.trim();
  const destination = destinationStation.trim();
  const travelDate = departureDate.trim();
  if (origin.length === 0 || destination.length === 0 ||
    travelDate.length === 0) {
    return RAIL_INIT_URL;
  }
  const encodedOrigin = encodeURIComponent(origin);
  const encodedDestination = encodeURIComponent(destination);
  return `${RAIL_INIT_URL}` +
    `&fs=${encodedOrigin},${encodedOrigin}` +
    `&ts=${encodedDestination},${encodedDestination}` +
    `&date=${encodeURIComponent(travelDate)}`;
}

interface RailCandidate {
  train_no: string;
  code: string;
  from_station: string;
  to_station: string;
  start_time: string;
  arrive_time: string;
  duration: string;
  arrival_day_offset: number;
  from_station_no: string;
  to_station_no: string;
  seat_types: string;
  row: string[];
}

interface RailSeat {
  name: string;
  price_cny: number;
  remaining: string;
}

interface RailQueryResponse {
  httpstatus?: number;
  data?: RailQueryData;
}

interface RailQueryData {
  result?: string[];
  map?: Record<string, string>;
}

interface RailPriceResponse {
  status?: boolean;
  data?: Record<string, Object>;
}

interface RailHttpText {
  text: string;
  cookies: string;
}

const SEAT_PRICE_KEYS: Record<string, string> = {
  'A9': '商务座',
  '9': '商务座',
  'P': '特等座',
  'M': '一等座',
  'O': '二等座',
  'A6': '高级软卧',
  'A4': '软卧',
  'F': '动卧',
  'A3': '硬卧',
  'A2': '软座',
  'A1': '硬座',
  'WZ': '无座'
};

const INVENTORY_INDEX: Record<string, number> = {
  '商务座': 32,
  '一等座': 31,
  '二等座': 30,
  '软卧': 23,
  '硬卧': 28,
  '硬座': 29,
  '无座': 26
};

const CN_NUMBERS: Record<string, number> = {
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
  '十': 10,
  '十一': 11,
  '十二': 12,
  '十三': 13,
  '十四': 14,
  '十五': 15,
  '十六': 16,
  '十七': 17,
  '十八': 18,
  '十九': 19,
  '二十': 20,
  '二十一': 21,
  '二十二': 22,
  '二十三': 23
};

function dateParts(value: string): number[] {
  const match = value.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (match === null) {
    return [];
  }
  return [parseInt(match[1]), parseInt(match[2]), parseInt(match[3])];
}

function addDays(baseDate: string, days: number): string {
  const parts = dateParts(baseDate);
  if (parts.length !== 3) {
    return baseDate;
  }
  const value = new Date(Date.UTC(parts[0], parts[1] - 1, parts[2]));
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().substring(0, 10);
}

export function resolveRailDate(
  text: string,
  baseDate: string
): string {
  const iso = text.match(/(20\d{2})[-/年](\d{1,2})[-/月](\d{1,2})日?/);
  if (iso !== null) {
    const month = parseInt(iso[2]).toString().padStart(2, '0');
    const day = parseInt(iso[3]).toString().padStart(2, '0');
    return `${iso[1]}-${month}-${day}`;
  }
  const monthDay = text.match(/(\d{1,2})月(\d{1,2})[日号]/);
  if (monthDay !== null) {
    const baseParts = dateParts(baseDate);
    if (baseParts.length === 3) {
      const candidate = `${baseParts[0]}-` +
        `${parseInt(monthDay[1]).toString().padStart(2, '0')}-` +
        `${parseInt(monthDay[2]).toString().padStart(2, '0')}`;
      return candidate < baseDate ?
        `${baseParts[0] + 1}${candidate.substring(4)}` : candidate;
    }
  }
  if (text.includes('第三天')) {
    return addDays(baseDate, 3);
  }
  if (
    text.includes('第二天') ||
    text.includes('次日') ||
    text.includes('隔天')
  ) {
    return addDays(baseDate, 2);
  }
  if (text.includes('后天')) {
    return addDays(baseDate, 2);
  }
  if (
    text.includes('明天') ||
    text.includes('明早') ||
    text.includes('明晚')
  ) {
    return addDays(baseDate, 1);
  }
  return baseDate;
}

function clockNumber(value: string): number | undefined {
  if (/^\d+$/.test(value)) {
    return parseInt(value);
  }
  return CN_NUMBERS[value];
}

export function parseRailTimeWindow(
  text: string
): string[] {
  let departureAfter = '';
  let arrivalBefore = '';
  const arrival = text.match(
    /(?:最晚|不晚于|赶在)?\s*(\d{1,2}|[一二两三四五六七八九十]+)\s*(?:点|时)(?:\s*(\d{1,2})\s*分?)?\s*(?:前|之前)?\s*(?:到|到达)/
  );
  if (arrival !== null) {
    let hour = clockNumber(arrival[1]);
    if (hour !== undefined) {
      if (hour < 12 && /下午|晚上|今晚|明晚/.test(text)) {
        hour += 12;
      }
      const minute = arrival[2] === undefined ? 0 : parseInt(arrival[2]);
      arrivalBefore = hour.toString().padStart(2, '0') + ':' +
        minute.toString().padStart(2, '0');
    }
  }
  const departureQuote = text.match(
    /(上午|早上|下午|晚上)?\s*(\d{1,2}|[一二两三四五六七八九十]+)\s*(?:点|时)\s*(?:以后|之后|后)/
  );
  if (departureQuote !== null) {
    let hour = clockNumber(departureQuote[2]);
    if (hour !== undefined) {
      if (hour < 12 && /下午|晚上/.test(departureQuote[1] ?? '')) {
        hour += 12;
      }
      departureAfter =
        hour.toString().padStart(2, '0') + ':00';
    }
  }
  if (departureAfter.length > 0) {
    return [departureAfter, arrivalBefore];
  }
  if (
    /(?:下午|午后).{0,6}(?:出发|走|去)/.test(text) ||
    (arrivalBefore.length === 0 && /下午|午后/.test(text))
  ) {
    departureAfter = '12:00';
  } else if (
    /(?:晚上|今晚|明晚).{0,6}(?:出发|走|去)/.test(text) ||
    (arrivalBefore.length === 0 && /晚上|今晚|明晚/.test(text))
  ) {
    departureAfter = '18:00';
  } else if (
    /(?:早上|明早).{0,6}(?:出发|走|去)/.test(text) ||
    (arrivalBefore.length === 0 && /早上|明早/.test(text))
  ) {
    departureAfter = '04:00';
  } else if (
    /上午.{0,6}(?:出发|走|去)/.test(text) ||
    (arrivalBefore.length === 0 && text.includes('上午'))
  ) {
    departureAfter = '06:00';
  }
  return [departureAfter, arrivalBefore];
}

export function shouldHandleRailFares(modes: string[]): boolean {
  return modes.length === 0 || modes.includes('rail');
}

export function normalizeRailJsonText(text: string): string {
  let normalized = text.trim();
  if (normalized.length > 0 && normalized.charCodeAt(0) === 0xfeff) {
    normalized = normalized.substring(1).trim();
  }
  const start = normalized.indexOf('{');
  const end = normalized.lastIndexOf('}');
  if (start >= 0 && end > start) {
    normalized = normalized.substring(start, end + 1);
  }
  return normalized;
}

function clockMinutes(value: string): number | undefined {
  const match = value.match(/^(\d{1,2}):(\d{2})$/);
  if (match === null) {
    return undefined;
  }
  return parseInt(match[1]) * 60 + parseInt(match[2]);
}

function arrivalDayOffset(startTime: string, duration: string): number {
  const start = clockMinutes(startTime);
  const durationMatch = duration.match(/^(\d{1,2}):(\d{2})$/);
  if (start === undefined || durationMatch === null) {
    return 0;
  }
  const total = start + parseInt(durationMatch[1]) * 60 + parseInt(durationMatch[2]);
  return Math.max(0, Math.floor(total / (24 * 60)));
}

function parseMoney(value: Object | undefined): number | undefined {
  if (typeof value !== 'string') {
    return undefined;
  }
  const match = value.match(/[¥￥]\s*([0-9]+(?:\.[0-9]+)?)/);
  return match === null ? undefined : Number(parseFloat(match[1]).toFixed(2));
}

function stringOf(value: Object | undefined): string {
  return typeof value === 'string' ? value : '';
}

function remainingText(value: string): string {
  if (value === '有') {
    return '有票';
  }
  if (/^\d+$/.test(value)) {
    return `${value}张`;
  }
  if (value.length === 0 || value === '--') {
    return '余票未知';
  }
  return value;
}

function stationText(stations: RailStation[], name: string): RailStation | null {
  const normalized = name.endsWith('市') ?
    name.substring(0, name.length - 1) : name;
  for (const station of stations) {
    if (station.name === normalized) {
      return station;
    }
  }
  return null;
}

export class LocalRailFareService {
  private stations: RailStation[] = [];
  private stationsLoadedAt = 0;
  private queryPath = '';
  private cookieHeader = '';
  private request: http.HttpRequest | null = null;

  async search(
    origin: string,
    destination: string,
    departureText: string,
    baseDate: string,
    preferHighSpeed: boolean = false
  ): Promise<LocalCityServiceResult> {
    const originText = origin.trim();
    const destinationText = destination.trim();
    if (originText.length === 0 || destinationText.length === 0) {
      throw new Error('RAIL_ROUTE_MISSING');
    }
    this.queryPath = '';
    this.cookieHeader = '';
    const stations = await this.loadStations();
    const originStation = stationText(stations, originText);
    const destinationStation = stationText(stations, destinationText);
    if (originStation === null || destinationStation === null) {
      throw new Error('RAIL_STATION_NOT_FOUND');
    }
    const departureDate = resolveRailDate(departureText, baseDate);
    const window = parseRailTimeWindow(departureText);
    let payload: RailQueryResponse | undefined = undefined;
    const queryPaths: string[] = [];
    const queryErrors: string[] = [];
    const addQueryPath = (value: string): void => {
      const normalized = value.trim().replace(/^\/+/, '');
      if (normalized.length > 0 && !queryPaths.includes(normalized)) {
        queryPaths.push(normalized);
      }
    };
    try {
      addQueryPath(await this.loadQueryPath());
    } catch (error) {
      queryErrors.push(`dynamic:${String(error)}`);
    }
    for (const candidatePath of RAIL_QUERY_PATH_CANDIDATES) {
      addQueryPath(candidatePath);
    }
    for (const queryPath of queryPaths) {
      const queryUrl = `${RAIL_BASE_URL}${queryPath}` +
        `?leftTicketDTO.train_date=${encodeURIComponent(departureDate)}` +
        `&leftTicketDTO.from_station=${encodeURIComponent(originStation.telecode)}` +
        `&leftTicketDTO.to_station=${encodeURIComponent(destinationStation.telecode)}` +
        '&purpose_codes=ADULT';
      let responseText = '';
      try {
        responseText = await this.getText(queryUrl);
        const normalized = normalizeRailJsonText(responseText);
        const candidate = JSON.parse(normalized) as RailQueryResponse;
        if (
          candidate.data !== undefined &&
          candidate.data.result !== undefined &&
          candidate.data.map !== undefined
        ) {
          payload = candidate;
          this.queryPath = queryPath;
          console.info(`SAIG_RAIL_QUERY_PATH_OK path=${queryPath}`);
          break;
        }
        queryErrors.push(
          `${queryPath}:status=${candidate.httpstatus ?? 'unknown'} ` +
          `prefix=${normalized.substring(0, 80)}`
        );
      } catch (error) {
        queryErrors.push(
          `${queryPath}:${String(error)} prefix=` +
          normalizeRailJsonText(responseText).substring(0, 80)
        );
      }
    }
    if (payload === undefined || payload.data === undefined ||
      payload.data.result === undefined || payload.data.map === undefined) {
      throw new Error(
        queryErrors.length > 0 ?
          queryErrors.join(' || ') : 'RAIL_QUERY_INVALID'
      );
    }
    const candidates: RailCandidate[] = [];
    for (const rowText of payload.data.result) {
      const candidate = this.parseCandidate(rowText, payload.data.map);
      if (candidate === null ||
        !this.matchesWindow(candidate, window[0], window[1])) {
        continue;
      }
      candidates.push(candidate);
    }
    console.info(
      `SAIG_RAIL_QUERY rows=${payload.data.result.length} ` +
        `candidates=${candidates.length} date=${departureDate}`
    );
    candidates.sort((left: RailCandidate, right: RailCandidate): number => {
      if (preferHighSpeed) {
        const classRank = (code: string): number => {
          if (/^G/i.test(code)) {
            return 0;
          }
          if (/^[DC]/i.test(code)) {
            return 1;
          }
          return 2;
        };
        const leftRank = classRank(left.code);
        const rightRank = classRank(right.code);
        if (leftRank !== rightRank) {
          return leftRank - rightRank;
        }
      }
      const leftMinute = clockMinutes(left.start_time) ?? 1440;
      const rightMinute = clockMinutes(right.start_time) ?? 1440;
      if (leftMinute !== rightMinute) {
        return leftMinute - rightMinute;
      }
      return left.code.localeCompare(right.code);
    });
    if (candidates.length === 0) {
      throw new Error('RAIL_NO_TRAINS');
    }
    const items: LocalPlaceItem[] = [];
    const limit = Math.min(candidates.length, MAX_TRAINS);
    for (let index = 0; index < limit; index += 1) {
      const candidate = candidates[index];
      const seats = await this.queryPrices(candidate, departureDate);
      if (seats.length === 0) {
        continue;
      }
      let lowest = seats[0].price_cny;
      let best = seats[0];
      for (const seat of seats) {
        const unavailable = seat.remaining === '--' || seat.remaining === '无';
        const bestUnavailable = best.remaining === '--' || best.remaining === '无';
        if (
          lowest > seat.price_cny ||
          (bestUnavailable && !unavailable)
        ) {
          lowest = seat.price_cny;
          best = seat;
        }
      }
      const remaining = best.remaining.length === 0 ?
        '余票状态未知' : best.remaining;
      const name = `${candidate.code} ${candidate.start_time}→` +
        `${candidate.arrive_time} ${candidate.from_station}→` +
        `${candidate.to_station} ${best.name} ¥${lowest} ` +
        `${remainingText(best.remaining)}`;
      items.push({
        name: name,
        category: '高铁/火车',
        district: candidate.from_station,
        area: candidate.to_station,
        summary: `${best.name} ¥${best.price_cny}，${remaining}`,
        highlights: [
          `历时 ${candidate.duration}`,
          `查询时余票 ${remaining}`,
          '官方页面报价，支付时可能变化'
        ],
        map_url: this.queryPageUrl(
          originStation,
          destinationStation,
          departureDate
        )
      });
    }
    if (items.length === 0) {
      console.error(`SAIG_RAIL_NO_PRICES candidates=${candidates.length}`);
      throw new Error('RAIL_NO_PRICES');
    }
    const observedAt = new Date().toISOString();
    return {
      kind: 'rail_fares',
      query: `${originText}→${destinationText} ${departureDate}`,
      source: this.queryPageUrl(
        originStation,
        destinationStation,
        departureDate
      ),
      source_label: '中国铁路12306列车时刻与票价查询页',
      observed_at: observedAt,
      items: items,
      truth_boundary:
        '票价和余票是本次查询时 12306 页面返回的动态结果，' +
          '不保证支付时仍有票；不登录、不抢票、不代购、不付款。'
    };
  }

  private async loadStations(): Promise<RailStation[]> {
    if (
      this.stations.length > 0 &&
      Date.now() - this.stationsLoadedAt <= STATION_TTL_MS
    ) {
      return this.stations;
    }
    const text = await this.getText(RAIL_STATION_URL);
    const match = text.match(/var station_names\s*=\s*'([\s\S]*)'/);
    if (match === null) {
      throw new Error('RAIL_STATION_CATALOG_INVALID');
    }
    const stations: RailStation[] = [];
    for (const entry of match[1].split('@')) {
      const parts = entry.split('|');
      if (parts.length >= 3 && parts[1].length > 0 && parts[2].length > 0) {
        stations.push({
          name: parts[1].trim(),
          telecode: parts[2].trim()
        });
      }
    }
    if (stations.length === 0) {
      throw new Error('RAIL_STATION_CATALOG_EMPTY');
    }
    this.stations = stations;
    this.stationsLoadedAt = Date.now();
    return stations;
  }

  private async loadQueryPath(): Promise<string> {
    if (this.queryPath.length > 0) {
      return this.queryPath;
    }
    const html = await this.getText(RAIL_INIT_URL);
    const match = html.match(/CLeftTicketUrl\s*=\s*['"]([^'"]+)['"]/);
    if (match === null) {
      throw new Error('RAIL_QUERY_PATH_MISSING');
    }
    this.queryPath = match[1].replace(/^\//, '');
    return this.queryPath;
  }

  private parseCandidate(
    rawRow: string,
    stationMap: Record<string, string>
  ): RailCandidate | null {
    const parts = rawRow.split('|');
    if (parts.length < 54) {
      return null;
    }
    const canBuy = parts[11].trim();
    if (canBuy !== 'Y' && canBuy !== 'y' && canBuy.length > 0) {
      return null;
    }
    const fromCode = parts[6].trim();
    const toCode = parts[7].trim();
    if (parts[3].length === 0 || parts[8].length === 0 || parts[9].length === 0) {
      return null;
    }
    return {
      train_no: parts[2],
      code: parts[3],
      from_station: stationMap[fromCode] ?? fromCode,
      to_station: stationMap[toCode] ?? toCode,
      start_time: parts[8],
      arrive_time: parts[9],
      duration: parts[10],
      arrival_day_offset: arrivalDayOffset(parts[8], parts[10]),
      from_station_no: parts[16],
      to_station_no: parts[17],
      seat_types: parts[35],
      row: parts
    };
  }

  private matchesWindow(
    candidate: RailCandidate,
    departureAfter: string,
    arrivalBefore: string
  ): boolean {
    const start = clockMinutes(candidate.start_time);
    const arrive = clockMinutes(candidate.arrive_time);
    const after = clockMinutes(departureAfter);
    const before = clockMinutes(arrivalBefore);
    if (
      arrivalBefore.length > 0 &&
      arrive !== undefined &&
      before !== undefined &&
      (candidate.arrival_day_offset > 0 || arrive > before)
    ) {
      return false;
    }
    if (
      departureAfter.length > 0 &&
      start !== undefined &&
      after !== undefined &&
      start < after
    ) {
      return false;
    }
    return true;
  }

  private async queryPrices(
    candidate: RailCandidate,
    departureDate: string
  ): Promise<RailSeat[]> {
    const url = `${RAIL_BASE_URL}leftTicket/queryTicketPrice` +
      `?train_no=${encodeURIComponent(candidate.train_no)}` +
      `&from_station_no=${encodeURIComponent(candidate.from_station_no)}` +
      `&to_station_no=${encodeURIComponent(candidate.to_station_no)}` +
      `&seat_types=${encodeURIComponent(candidate.seat_types)}` +
      `&train_date=${encodeURIComponent(departureDate)}`;
    let text = '';
    try {
      text = await this.getText(url);
      const payload = JSON.parse(
        normalizeRailJsonText(text)
      ) as RailPriceResponse;
      if (payload.status !== true || payload.data === undefined) {
        return [];
      }
      const seats: RailSeat[] = [];
      for (const key of Object.keys(SEAT_PRICE_KEYS)) {
        const price = parseMoney(payload.data[key]);
        if (price === undefined) {
          continue;
        }
        const name = SEAT_PRICE_KEYS[key];
        const index = INVENTORY_INDEX[name];
        const remaining = index !== undefined && index < candidate.row.length ?
          candidate.row[index] : '--';
        seats.push({
          name: name,
          price_cny: price,
          remaining: remaining.length === 0 ? '--' : remaining
        });
      }
      const extra = payload.data['OT'];
      if (Array.isArray(extra)) {
        for (const rawItem of extra as Object[]) {
          if (typeof rawItem !== 'string' || !rawItem.includes(':')) {
            continue;
          }
          const splitAt = rawItem.lastIndexOf(':');
          const label = rawItem.substring(0, splitAt).trim();
          const price = parseMoney(rawItem.substring(splitAt + 1).trim());
          if (label.length > 0 && price !== undefined) {
            seats.push({
              name: label,
              price_cny: price,
              remaining: '--'
            });
          }
        }
      }
      seats.sort((left: RailSeat, right: RailSeat): number => {
        const leftUnavailable =
          left.remaining === '--' || left.remaining === '无';
        const rightUnavailable =
          right.remaining === '--' || right.remaining === '无';
        if (leftUnavailable !== rightUnavailable) {
          return leftUnavailable ? 1 : -1;
        }
        return left.price_cny - right.price_cny;
      });
      return seats;
    } catch (error) {
      console.error(
        `SAIG_RAIL_PRICE_JSON_ERROR ${String(error)} prefix=` +
        normalizeRailJsonText(text).substring(0, 160)
      );
      return [];
    }
  }

  private queryPageUrl(
    origin: RailStation,
    destination: RailStation,
    departureDate: string
  ): string {
    return buildRailQueryPageUrl(
      origin.name,
      destination.name,
      departureDate
    );
  }

  private async getText(
    url: string,
    useMobileUserAgent: boolean = false
  ): Promise<string> {
    if (this.request === null) {
      const request = http.createHttp();
      request.enableAutoCookie(true);
      this.request = request;
    }
    const headers: Record<string, string> = {
      'User-Agent': useMobileUserAgent ? MOBILE_USER_AGENT : USER_AGENT,
      'Referer': RAIL_INIT_URL,
      'Accept': 'application/json,text/plain,text/html,*/*',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.7',
      'Cache-Control': 'no-cache',
      'X-Requested-With': 'XMLHttpRequest'
    };
    const response = await this.request.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 8000,
      readTimeout: 12000,
      usingCache: false
    });
    if (response.responseCode !== 200 ||
      typeof response.result !== 'string') {
      console.error(
        `SAIG_RAIL_HTTP code=${response.responseCode} url=${url.substring(0, 180)}`
      );
      throw new Error(`RAIL_HTTP_${response.responseCode}`);
    }
    if (response.cookies.length > 0) {
      this.mergeCookies(response.cookies);
      console.info(
        `SAIG_RAIL_COOKIE_UPDATE bytes=${response.cookies.length}`
      );
    }
    return response.result;
  }

  private mergeCookies(rawCookies: string): void {
    const jar = new Map<string, string>();
    const add = (text: string): void => {
      for (const part of text.split(';')) {
        const trimmed = part.trim();
        const splitAt = trimmed.indexOf('=');
        if (splitAt <= 0) {
          continue;
        }
        const name = trimmed.substring(0, splitAt).trim();
        const value = trimmed.substring(splitAt + 1).trim();
        if (name.length > 0) {
          jar.set(name, value);
        }
      }
    };
    add(this.cookieHeader);
    add(rawCookies);
    const values: string[] = [];
    jar.forEach((value: string, name: string) => {
      values.push(`${name}=${value}`);
    });
    this.cookieHeader = values.join('; ');
  }
}
