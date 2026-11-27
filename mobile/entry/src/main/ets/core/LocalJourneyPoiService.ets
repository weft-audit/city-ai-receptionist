import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AMapPrivacyAgreeStatus,
  AMapPrivacyInfoStatus,
  AMapPrivacyShowStatus
} from '@amap/amap_lbs_common';
import {
  GeocodeAddress,
  GeocodeQuery,
  GeocodeSearch,
  LatLonPoint,
  PoiItem,
  PoiQuery,
  PoiResult,
  PoiSearch,
  PoiSearchBound,
  ServiceSettings
} from '@amap/amap_lbs_search';
import ArrayList from '@ohos.util.ArrayList';
import {
  JourneyInfo,
  JourneyPlaceInfo
} from '../services/SaigClient';
import { AmapKeyStore } from './AmapKeyStore';
import {
  LocalCityServiceResult,
  LocalPlaceItem
} from './LocalCoreTypes';

const HOTEL_RADIUS_M = 3000;
const HOTEL_FALLBACK_RADIUS_M = 6000;
const FOOD_RADIUS_M = 1500;
const FOOD_FALLBACK_RADIUS_M = 3000;
const SEARCH_LIMIT = 3;
const SEARCH_TIMEOUT_MS = 9000;
const HOTEL_KEYWORDS: string[] = ['酒店', '宾馆', '住宿', '旅馆'];
const FOOD_KEYWORDS: string[] = ['餐厅', '美食', '小吃'];
const JOURNEY_LOG_DOMAIN = 0x0000;
const JOURNEY_LOG_TAG = 'SAIG_JOURNEY';
const AMAP_PUBLIC_POI_ENDPOINT =
  'https://ditu.amap.com/service/poiInfoPlan';
const AMAP_PUBLIC_USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ' +
    'AppleWebKit/537.36 (KHTML, like Gecko) ' +
    'Chrome/124.0.0.0 Safari/537.36';

interface AmapPublicPoiLocation {
  lng?: number;
  lat?: number;
}

interface AmapPublicPoiItem {
  id?: string;
  name?: string;
  address?: string;
  typecode?: string;
  location?: AmapPublicPoiLocation;
}

interface AmapPublicPoiData {
  poi_list?: AmapPublicPoiItem[];
}

interface AmapPublicPoiResponse {
  data?: AmapPublicPoiData;
}

export function buildAmapPoiSearchUrl(
  keyword: string,
  city: string
): string {
  return 'https://uri.amap.com/search' +
    `?keyword=${encodeURIComponent(keyword.trim())}` +
    `&city=${encodeURIComponent(city.trim())}` +
    '&view=map&src=saig-city-agent&callnative=1';
}

export function journeyDestinationFromHotelQuery(text: string): string {
  const match = text.match(
    /(武汉|北京|上海|广州|深圳|成都|重庆|杭州|南京|西安|苏州|长沙|郑州|天津|青岛|厦门|昆明|合肥|济南|福州|南昌|太原|石家庄|沈阳|大连|长春|哈尔滨)(?:站|机场|东站|西站|南站|北站)?/
  );
  return match === null ? '' : match[1];
}

export function journeyHotelIndexFromText(text: string): number {
  if (/第三|第3|3号|三家/.test(text)) {
    return 2;
  }
  if (/第二|第2|2号|两家/.test(text)) {
    return 1;
  }
  if (/第一|第1|1号|这家|最近|第一家/.test(text)) {
    return 0;
  }
  return 0;
}

export function isJourneyHotelFoodFollowup(text: string): boolean {
  return (
    /酒店|宾馆|住宿/.test(text) &&
    /附近|周边/.test(text) &&
    /吃|美食|餐厅|餐饮|特色/.test(text)
  ) ||
    /换.{0,8}酒店|第[一二三123]家酒店/.test(text) ||
    (
      /第[一二三123]家/.test(text) &&
      /吃|美食|餐厅|餐饮|附近/.test(text)
    );
}

export class LocalJourneyPoiService {
  private readonly context: common.UIAbilityContext;
  private ready: boolean = false;
  private statusReason: string = 'AMAP_NOT_READY';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async attachPreferences(store: preferences.Preferences): Promise<void> {
    const privacyAgreed =
      `${await store.get('amap_privacy_agreed', 'false')}` === 'true';
    if (!privacyAgreed) {
      this.statusReason = 'AMAP_PRIVACY_REQUIRED';
      return;
    }
    const key = await AmapKeyStore.loadOrMigrate(store);
    if (key.length === 0) {
      this.statusReason = 'AMAP_KEY_MISSING';
      return;
    }
    try {
      ServiceSettings.updatePrivacyShow(
        AMapPrivacyShowStatus.DidShow,
        AMapPrivacyInfoStatus.DidContain,
        this.context
      );
      ServiceSettings.updatePrivacyAgree(
        AMapPrivacyAgreeStatus.DidAgree,
        this.context
      );
      const settings = ServiceSettings.getInstance();
      settings.setApiKey(key);
      settings.setLanguage(ServiceSettings.CHINESE);
      settings.setProtocol(ServiceSettings.HTTPS);
      settings.setConnectionTimeOut(6000);
      settings.setSoTimeOut(8000);
      this.ready = true;
      this.statusReason = '';
    } catch (_) {
      this.ready = false;
      this.statusReason = 'AMAP_INITIALIZATION_FAILED';
    }
  }

  async buildChain(
    rail: LocalCityServiceResult,
    destination: string,
    departureDate: string
  ): Promise<LocalCityServiceResult> {
    const railItems = rail.items ?? [];
    const selectedRail = railItems.length > 0 ? railItems[0] : null;
    if (selectedRail === null) {
      rail.kind = 'journey_chain';
      rail.journey = this.emptyJourney(
        destination,
        departureDate,
        '',
        'RAIL_RESULT_MISSING'
      );
      return rail;
    }
    const searchCity = this.cityForDestination(destination);
    const arrivalHub = this.ensureStationName(selectedRail.area);
    const hotels = await this.searchHotels(arrivalHub, searchCity);
    const selectedHotel = hotels.length > 0 ? hotels[0] : null;
    const foods = selectedHotel === null ?
      [] :
      await this.searchFoodsNearHotel(
        selectedHotel,
        searchCity,
        arrivalHub
      );
    const transportCode =
      selectedRail.name.trim().split(/\s+/).length > 0 ?
        selectedRail.name.trim().split(/\s+/)[0] : '';
    const journey: JourneyInfo = {
      status: hotels.length > 0 && foods.length > 0 ? 'READY' :
        (hotels.length > 0 ? 'PARTIAL' : 'NO_POI'),
      origin: selectedRail.district,
      destination: destination,
      departure_date: departureDate,
      transport_code: transportCode,
      transport_summary: selectedRail.name,
      arrival_hub: arrivalHub,
      hotel_radius_m: HOTEL_RADIUS_M,
      food_radius_m: FOOD_RADIUS_M,
      hotels: hotels,
      selected_hotel_index: hotels.length > 0 ? 0 : -1,
      foods: foods,
      rail_query_url: rail.source ?? '',
      hotel_search_url: buildAmapPoiSearchUrl(
        `${arrivalHub} 酒店`,
        searchCity
      ),
      food_search_url: buildAmapPoiSearchUrl(
        selectedHotel === null ?
          `${arrivalHub} 特色美食` :
          `${selectedHotel.name} 餐厅`,
        searchCity
      ),
      failure_reason: this.statusReason,
      truth_boundary:
        '高铁票价和余票是查询时 12306 动态结果；酒店与餐饮是高德地点候选，' +
          '不保证房价、有房、营业、排队或预约状态；本轮不预订、不付款。'
    };
    rail.kind = 'journey_chain';
    rail.journey = journey;
    rail.truth_boundary = journey.truth_boundary;
    return rail;
  }

  async buildDestinationChain(
    origin: string,
    destination: string,
    departureDate: string
  ): Promise<LocalCityServiceResult> {
    const searchCity = this.cityForDestination(destination);
    const arrivalHub = this.ensureStationName(destination);
    const hotels = await this.searchHotels(arrivalHub, searchCity);
    const selectedHotel = hotels.length > 0 ? hotels[0] : null;
    const foods = selectedHotel === null ?
      [] :
      await this.searchFoodsNearHotel(
        selectedHotel,
        searchCity,
        arrivalHub
      );
    const hotelSearchUrl = buildAmapPoiSearchUrl(
      `${arrivalHub} 酒店`,
      searchCity
    );
    const foodSearchUrl = buildAmapPoiSearchUrl(
      selectedHotel === null ?
        `${arrivalHub} 特色美食` :
        `${selectedHotel.name} 餐厅`,
      searchCity
    );
    const journey: JourneyInfo = {
      status: hotels.length > 0 && foods.length > 0 ? 'READY' :
        (hotels.length > 0 ? 'PARTIAL' : 'NO_POI'),
      origin: origin,
      destination: destination,
      departure_date: departureDate,
      transport_code: '',
      transport_summary: '',
      arrival_hub: arrivalHub,
      hotel_radius_m: HOTEL_RADIUS_M,
      food_radius_m: FOOD_RADIUS_M,
      hotels: hotels,
      selected_hotel_index: hotels.length > 0 ? 0 : -1,
      foods: foods,
      rail_query_url: '',
      hotel_search_url: hotelSearchUrl,
      food_search_url: foodSearchUrl,
      failure_reason: this.statusReason,
      truth_boundary:
        '交通实时报价暂未取得；酒店和餐饮是高德公开地点候选，' +
          '不保证房价、有房、营业、排队或预约状态，本轮不预订、不付款。'
    };
    return {
      kind: 'journey_chain',
      query: `${origin}→${destination} 酒店 美食`,
      source: hotelSearchUrl,
      source_label: '高德地图公开地点候选',
      observed_at: new Date().toISOString(),
      journey: journey,
      truth_boundary: journey.truth_boundary
    };
  }

  async selectHotelFoods(
    journey: JourneyInfo,
    index: number
  ): Promise<JourneyInfo> {
    if (journey.hotels.length === 0) {
      return journey;
    }
    const selectedIndex = Math.max(
      0,
      Math.min(index, journey.hotels.length - 1)
    );
    const selectedHotel = journey.hotels[selectedIndex];
    const searchCity = this.cityForDestination(journey.destination);
    const foods = await this.searchFoodsNearHotel(
      selectedHotel,
      searchCity,
      journey.arrival_hub
    );
    return {
      status: foods.length > 0 ? 'READY' : 'PARTIAL',
      origin: journey.origin,
      destination: journey.destination,
      departure_date: journey.departure_date,
      transport_code: journey.transport_code,
      transport_summary: journey.transport_summary,
      arrival_hub: journey.arrival_hub,
      hotel_radius_m: journey.hotel_radius_m,
      food_radius_m: journey.food_radius_m,
      hotels: journey.hotels.slice(),
      selected_hotel_index: selectedIndex,
      foods: foods,
      rail_query_url: journey.rail_query_url,
      hotel_search_url: journey.hotel_search_url,
      food_search_url: buildAmapPoiSearchUrl(
        `${selectedHotel.name} 餐厅`,
        searchCity
      ),
      failure_reason: foods.length > 0 ? '' : this.statusReason,
      truth_boundary: journey.truth_boundary
    };
  }

  private async searchHotels(
    arrivalHub: string,
    city: string
  ): Promise<JourneyPlaceInfo[]> {
    this.statusReason = '';
    if (!this.ready) {
      this.statusReason = 'AMAP_NOT_READY';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'hotel search skipped: AMap service not ready'
      );
      return [];
    }
    let places: JourneyPlaceInfo[] = [];
    const center = await this.geocodeCenter(arrivalHub, city);
    if (center !== undefined) {
      places = await this.searchKeywordPlan(
        center,
        city,
        HOTEL_KEYWORDS,
        HOTEL_RADIUS_M,
        SEARCH_LIMIT * 3
      );
      let hotels = this.filterHotels(places);
      if (hotels.length === 0) {
        places = await this.searchKeywordPlan(
          center,
          city,
          HOTEL_KEYWORDS,
          HOTEL_FALLBACK_RADIUS_M,
          SEARCH_LIMIT * 3
        );
        hotels = this.filterHotels(places);
      }
      if (hotels.length > 0) {
        this.statusReason = '';
        hilog.info(
          JOURNEY_LOG_DOMAIN,
          JOURNEY_LOG_TAG,
          'hotels ok center=%{public}s count=%{public}d',
          arrivalHub,
          hotels.length
        );
        return hotels.slice(0, SEARCH_LIMIT);
      }
    }
    places = await this.searchCityKeywordPlan(
      arrivalHub,
      city,
      HOTEL_KEYWORDS,
      SEARCH_LIMIT * 5
    );
    const filtered = this.filterHotels(places);
    if (filtered.length === 0) {
      this.statusReason = 'AMAP_PUBLIC_PENDING';
      const publicPlaces = await this.searchPublicPoiPlan(
        arrivalHub,
        city,
        HOTEL_KEYWORDS,
        SEARCH_LIMIT * 3,
        false,
        center,
        HOTEL_FALLBACK_RADIUS_M
      );
      const publicHotels = this.filterHotels(publicPlaces);
      if (publicHotels.length > 0) {
        this.statusReason = '';
        hilog.info(
          JOURNEY_LOG_DOMAIN,
          JOURNEY_LOG_TAG,
          'hotels public fallback center=%{public}s count=%{public}d',
          arrivalHub,
          publicHotels.length
        );
        return publicHotels.slice(0, SEARCH_LIMIT);
      }
      if (this.statusReason === 'AMAP_PUBLIC_PENDING') {
        this.statusReason = 'AMAP_PUBLIC_EMPTY';
      }
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'hotels empty center=%{public}s status=%{public}s',
        arrivalHub,
        this.statusReason
      );
      return [];
    }
    this.statusReason = '';
    hilog.info(
      JOURNEY_LOG_DOMAIN,
      JOURNEY_LOG_TAG,
      'hotels city fallback center=%{public}s count=%{public}d',
      arrivalHub,
      filtered.length
    );
    return filtered.slice(0, SEARCH_LIMIT);
  }

  private async searchFoodsNearHotel(
    hotel: JourneyPlaceInfo,
    city: string,
    arrivalHub: string
  ): Promise<JourneyPlaceInfo[]> {
    const point = new LatLonPoint(hotel.latitude, hotel.longitude);
    this.statusReason = '';
    if (!this.ready) {
      this.statusReason = 'AMAP_NOT_READY';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'food search skipped: AMap service not ready'
      );
      return [];
    }
    let foods = await this.searchKeywordPlan(
      point,
      city,
      FOOD_KEYWORDS,
      FOOD_RADIUS_M,
      SEARCH_LIMIT * 2,
      true
    );
    if (foods.length === 0) {
      foods = await this.searchKeywordPlan(
        point,
        city,
        FOOD_KEYWORDS,
        FOOD_FALLBACK_RADIUS_M,
        SEARCH_LIMIT * 2,
        true
      );
    }
    if (foods.length === 0) {
      foods = await this.searchCityKeywordPlan(
        hotel.name,
        city,
        FOOD_KEYWORDS,
        SEARCH_LIMIT * 3,
        true
      );
    }
    if (foods.length === 0) {
      foods = await this.searchPublicPoiPlan(
        `${arrivalHub} 附近`,
        city,
        FOOD_KEYWORDS,
        SEARCH_LIMIT * 4,
        true,
        point,
        FOOD_FALLBACK_RADIUS_M
      );
    }
    const filtered = this.filterFoods(foods);
    if (filtered.length === 0) {
      this.statusReason = 'AMAP_NO_FOODS';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'foods empty hotel=%{public}s status=%{public}s',
        hotel.name,
        this.statusReason
      );
      return [];
    }
    this.statusReason = '';
    hilog.info(
      JOURNEY_LOG_DOMAIN,
      JOURNEY_LOG_TAG,
      'foods ok hotel=%{public}s count=%{public}d',
      hotel.name,
      filtered.length
    );
    return filtered.slice(0, SEARCH_LIMIT);
  }

  private async geocodeCenter(
    centerName: string,
    city: string
  ): Promise<LatLonPoint | undefined> {
    if (!this.ready) {
      return undefined;
    }
    try {
      const geocodeSearch = new GeocodeSearch(this.context);
      const query = new GeocodeQuery(centerName, city);
      const pending = geocodeSearch.getFromLocationName(query);
      if (pending === undefined) {
        this.statusReason = 'AMAP_GEOCODE_FAILED';
        return undefined;
      }
      const addresses = await this.withTimeout<ArrayList<GeocodeAddress>>(
        pending,
        SEARCH_TIMEOUT_MS
      );
      if (addresses === undefined || addresses.length === 0) {
        this.statusReason = 'AMAP_GEOCODE_FAILED';
        return undefined;
      }
      const first = addresses[0];
      const point = first.getLatLonPoint();
      if (point === undefined) {
        this.statusReason = 'AMAP_GEOCODE_FAILED';
        return undefined;
      }
      return point;
    } catch (error) {
      this.statusReason = 'AMAP_GEOCODE_FAILED';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'geocode failed center=%{public}s error=%{public}s',
        centerName,
        String(error)
      );
      return undefined;
    }
  }

  private async searchKeywordPlan(
    point: LatLonPoint,
    city: string,
    keywords: string[],
    radius: number,
    limit: number,
    foodOnly: boolean = false
  ): Promise<JourneyPlaceInfo[]> {
    const places: JourneyPlaceInfo[] = [];
    for (const keyword of keywords) {
      const found = await this.searchNearbyPoint(
        point,
        city,
        keyword,
        radius,
        limit,
        foodOnly
      );
      this.appendUnique(places, found);
      if (places.length >= limit) {
        break;
      }
    }
    return places;
  }

  private async searchCityKeywordPlan(
    centerName: string,
    city: string,
    keywords: string[],
    limit: number,
    foodOnly: boolean = false
  ): Promise<JourneyPlaceInfo[]> {
    const places: JourneyPlaceInfo[] = [];
    for (const keyword of keywords) {
      const found = await this.searchByCityKeyword(
        centerName,
        city,
        keyword,
        limit
      );
      this.appendUnique(
        places,
        foodOnly ? this.filterFoods(found) : found
      );
      if (places.length >= limit) {
        break;
      }
    }
    return places;
  }

  private appendUnique(
    target: JourneyPlaceInfo[],
    incoming: JourneyPlaceInfo[]
  ): void {
    for (const item of incoming) {
      let exists = false;
      for (const current of target) {
        if (current.id === item.id) {
          exists = true;
          break;
        }
      }
      if (!exists) {
        target.push(item);
      }
    }
  }

  private filterHotels(places: JourneyPlaceInfo[]): JourneyPlaceInfo[] {
    return places.filter((item: JourneyPlaceInfo): boolean => {
      const label = `${item.category} ${item.name}`;
      return /酒店|宾馆|住宿|旅馆|民宿|公寓|客栈/.test(label) &&
        !/停车场|停车|出入口|售票|餐饮|美食|公交|地铁/.test(label);
    });
  }

  private filterFoods(places: JourneyPlaceInfo[]): JourneyPlaceInfo[] {
    return places.filter((item: JourneyPlaceInfo): boolean =>
      /餐饮|美食|餐厅|小吃|咖啡|甜品|面馆|饭店|酒楼|烧烤|火锅/.test(
        `${item.category} ${item.name}`
      ) &&
        !/酒店|宾馆|住宿|停车场|售票/.test(
          `${item.category} ${item.name}`
        )
    );
  }

  private async searchPublicPoiPlan(
    centerName: string,
    city: string,
    keywords: string[],
    limit: number,
    foodOnly: boolean,
    anchor: LatLonPoint | undefined,
    radius: number
  ): Promise<JourneyPlaceInfo[]> {
    const places: JourneyPlaceInfo[] = [];
    for (const keyword of keywords) {
      const cityPrefix = city.trim().length > 0 ? `${city.trim()} ` : '';
      let found = await this.searchPublicPoi(
        `${centerName} ${keyword}`,
        city,
        city,
        limit,
        foodOnly,
        anchor,
        radius
      );
      if (found.length === 0) {
        found = await this.searchPublicPoi(
          `${cityPrefix}${centerName} ${keyword}`,
          '100000',
          city,
          limit,
          foodOnly,
          anchor,
          radius
        );
      }
      this.appendUnique(places, found);
      if (places.length >= limit) {
        break;
      }
    }
    return places;
  }

  private async searchPublicPoi(
    keyword: string,
    searchCity: string,
    resultCity: string,
    limit: number,
    foodOnly: boolean,
    anchor: LatLonPoint | undefined,
    radius: number
  ): Promise<JourneyPlaceInfo[]> {
    const request = http.createHttp();
    try {
      const endpoint =
        `${AMAP_PUBLIC_POI_ENDPOINT}` +
          `?keywords=${encodeURIComponent(keyword)}` +
          `&city=${encodeURIComponent(searchCity)}` +
          '&dir=from' +
          `&pagesize=${limit}` +
          '&pagenum=1' +
          '&addr_poi_merge=false';
      const response = await request.request(endpoint, {
        method: http.RequestMethod.GET,
        header: {
          'Accept': 'application/json',
          'Referer': 'https://ditu.amap.com/ssr/search',
          'User-Agent': AMAP_PUBLIC_USER_AGENT
        },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 12000,
        usingCache: false
      });
      if (response.responseCode !== 200 ||
        typeof response.result !== 'string') {
        this.statusReason = `AMAP_PUBLIC_HTTP_${response.responseCode}`;
        return [];
      }
      const payload = JSON.parse(response.result) as AmapPublicPoiResponse;
      const poiList = payload.data?.poi_list ?? [];
      const places: JourneyPlaceInfo[] = [];
      for (const poi of poiList) {
        const name = (poi.name ?? '').trim();
        const latitude = poi.location?.lat;
        const longitude = poi.location?.lng;
        if (
          name.length === 0 ||
          latitude === undefined ||
          longitude === undefined
        ) {
          continue;
        }
        const typeCode = (poi.typecode ?? '').trim();
        const category = foodOnly ? '餐饮服务' : '住宿服务';
        const typeMatches = foodOnly ?
          typeCode.startsWith('05') :
          typeCode.startsWith('100');
        const nameMatches = foodOnly ?
          /餐厅|美食|小吃|饭店|酒楼|火锅|烧烤|面馆|咖啡|甜品/.test(
            name
          ) :
          /酒店|宾馆|旅馆|民宿|公寓|客栈|住宿/.test(name);
        if (!typeMatches && !nameMatches) {
          continue;
        }
        const distance = anchor === undefined ?
          -1 :
          this.distanceMeters(
            anchor,
            latitude,
            longitude
          );
        if (distance >= 0 && radius > 0 && distance > radius) {
          continue;
        }
        places.push({
          id: (poi.id ?? '').trim().length > 0 ?
            poi.id as string :
            `${latitude},${longitude}`,
          name: name,
          address: (poi.address ?? '').trim(),
          category: category,
          distance_m: distance,
          latitude: latitude,
          longitude: longitude,
          map_url: buildAmapPoiSearchUrl(name, resultCity)
        });
      }
      places.sort((left: JourneyPlaceInfo, right: JourneyPlaceInfo):
        number => {
        if (left.distance_m < 0) {
          return 1;
        }
        if (right.distance_m < 0) {
          return -1;
        }
        return left.distance_m - right.distance_m;
      });
      hilog.info(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'public poi query keyword=%{public}s count=%{public}d ' +
          'accepted=%{public}d',
        keyword,
        poiList.length,
        places.length
      );
      return places;
    } catch (error) {
      this.statusReason = 'AMAP_PUBLIC_POI_FAILED';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'public poi failed keyword=%{public}s error=%{public}s',
        keyword,
        String(error)
      );
      return [];
    } finally {
      request.destroy();
    }
  }

  private distanceMeters(
    anchor: LatLonPoint,
    latitude: number,
    longitude: number
  ): number {
    const earthRadius = 6371000;
    const toRadians = (value: number): number => value * Math.PI / 180;
    const lat1 = toRadians(anchor.getLatitude());
    const lat2 = toRadians(latitude);
    const deltaLat = lat2 - lat1;
    const deltaLon = toRadians(longitude - anchor.getLongitude());
    const a = Math.sin(deltaLat / 2) * Math.sin(deltaLat / 2) +
      Math.cos(lat1) * Math.cos(lat2) *
        Math.sin(deltaLon / 2) * Math.sin(deltaLon / 2);
    const clamped = Math.max(0, Math.min(1, a));
    return Math.round(
      earthRadius * 2 * Math.atan2(Math.sqrt(clamped), Math.sqrt(1 - clamped))
    );
  }

  private async searchByCityKeyword(
    centerName: string,
    city: string,
    keyword: string,
    limit: number
  ): Promise<JourneyPlaceInfo[]> {
    if (!this.ready) {
      return [];
    }
    try {
      const query = new PoiQuery(
        `${centerName} ${keyword}`,
        '',
        city.length > 0 ? city : '全国'
      );
      query.setPageSize(limit);
      query.setExtensions(PoiSearch.EXTENSIONS_ALL);
      const search = new PoiSearch(this.context, query);
      const result = await this.withTimeout<PoiResult>(
        search.searchPOI(),
        SEARCH_TIMEOUT_MS
      );
      return this.toJourneyPlaces(result, city, limit);
    } catch (error) {
      this.statusReason = 'AMAP_POI_FAILED';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'poi city failed center=%{public}s keyword=%{public}s error=%{public}s',
        centerName,
        keyword,
        String(error)
      );
      return [];
    }
  }

  private async searchNearbyPoint(
    point: LatLonPoint,
    city: string,
    keyword: string,
    radius: number,
    limit: number,
    foodOnly: boolean
  ): Promise<JourneyPlaceInfo[]> {
    if (!this.ready) {
      return [];
    }
    try {
      const query = new PoiQuery(
        keyword,
        '',
        city.length > 0 ? city : '全国'
      );
      query.setLocation(point);
      query.setDistanceSort(true);
      query.setPageSize(limit);
      query.setExtensions(PoiSearch.EXTENSIONS_ALL);
      const search = new PoiSearch(this.context, query);
      search.setBound(
        PoiSearchBound.createCircleSearchBound(point, radius, true)
      );
      const result = await this.withTimeout<PoiResult>(
        search.searchPOI(),
        SEARCH_TIMEOUT_MS
      );
      const places = this.toJourneyPlaces(result, city, limit * 2);
      if (!foodOnly) {
        return places.slice(0, limit);
      }
      const filtered = places.filter((item: JourneyPlaceInfo): boolean =>
        /餐饮|美食|餐厅|小吃|咖啡/.test(
          `${item.category} ${item.name}`
        )
      );
      return (filtered.length > 0 ? filtered : places).slice(0, limit);
    } catch (error) {
      this.statusReason = 'AMAP_POI_FAILED';
      hilog.error(
        JOURNEY_LOG_DOMAIN,
        JOURNEY_LOG_TAG,
        'poi nearby failed city=%{public}s keyword=%{public}s ' +
          'error=%{public}s',
        city,
        keyword,
        String(error)
      );
      return [];
    }
  }

  private toJourneyPlaces(
    result: PoiResult | undefined,
    city: string,
    limit: number
  ): JourneyPlaceInfo[] {
    if (result === undefined) {
      return [];
    }
    const places: JourneyPlaceInfo[] = [];
    const pois = result.getPois();
    pois.forEach((poi: PoiItem): void => {
      if (places.length >= limit) {
        return;
      }
      const point = poi.getLatLonPoint();
      const name = (poi.getTitle() ?? '').trim();
      if (point === undefined || name.length === 0) {
        return;
      }
      const latitude = point.getLatitude();
      const longitude = point.getLongitude();
      places.push({
        id: poi.getPoiId() ?? `${latitude},${longitude}`,
        name: name,
        address: (poi.getSnippet() ?? '').trim(),
        category: (poi.getTypeDes() ?? '').trim(),
        distance_m: poi.getDistance(),
        latitude: latitude,
        longitude: longitude,
        map_url: buildAmapPoiSearchUrl(name, city)
      });
    });
    return places;
  }

  private emptyJourney(
    destination: string,
    departureDate: string,
    arrivalHub: string,
    failureReason: string
  ): JourneyInfo {
    return {
      status: 'NO_POI',
      origin: '',
      destination: destination,
      departure_date: departureDate,
      transport_code: '',
      transport_summary: '',
      arrival_hub: arrivalHub,
      hotel_radius_m: HOTEL_RADIUS_M,
      food_radius_m: FOOD_RADIUS_M,
      hotels: [],
      selected_hotel_index: -1,
      foods: [],
      rail_query_url: '',
      hotel_search_url: buildAmapPoiSearchUrl(
        `${arrivalHub} 酒店`,
        destination
      ),
      food_search_url: buildAmapPoiSearchUrl(
        `${arrivalHub} 特色美食`,
        destination
      ),
      failure_reason: failureReason,
      truth_boundary:
        '当前没有取得酒店和餐饮地点候选；只能打开高德官方查询页继续核验。'
    };
  }

  private ensureStationName(value: string): string {
    const station = value.trim();
    if (
      station.endsWith('站') ||
      station.includes('机场') ||
      station.includes('航站楼') ||
      /智民里|数命社区|社区|老街|东湖|光谷|黄鹤楼|江滩|路口|广场/.test(station)
    ) {
      return station;
    }
    return `${station}站`;
  }

  private cityForDestination(value: string): string {
    const destination = value.trim();
    if (/武汉|江岸|智民里|光谷|汉口|武昌|汉阳/.test(destination)) {
      return '武汉';
    }
    if (/北京|廊坊|大兴/.test(destination)) {
      return '北京';
    }
    if (/上海|虹桥|浦东/.test(destination)) {
      return '上海';
    }
    return destination;
  }

  private async withTimeout<T>(
    pending: Promise<T | undefined>,
    timeoutMs: number
  ): Promise<T | undefined> {
    return Promise.race<T | undefined>([
      pending,
      new Promise<T | undefined>((resolve): void => {
        setTimeout(() => {
          resolve(undefined);
        }, timeoutMs);
      })
    ]);
  }
}
