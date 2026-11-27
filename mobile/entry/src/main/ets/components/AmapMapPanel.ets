import { common, OpenLinkOptions } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { geoLocationManager } from '@kit.LocationKit';
import {
  AMapPrivacyAgreeStatus,
  AMapPrivacyInfoStatus,
  AMapPrivacyShowStatus
} from '@amap/amap_lbs_common';
import {
  AMap,
  CameraUpdateFactory,
  CoordinateConverter,
  CoordType,
  LatLng,
  LocationSource,
  MapsInitializer,
  MapView,
  MapViewComponent,
  MapViewManager,
  MarkerOptions,
  MyLocationStyle,
  OnLocationChangedListener
} from '@amap/amap_lbs_map3d';
import {
  GeocodeSearch,
  FromAndTo,
  LatLonPoint,
  PoiQuery,
  PoiResult,
  PoiSearch,
  PoiSearchBound,
  ReGeocodeAddress,
  ReGeocodeQuery,
  RouteSearch,
  WalkRouteQuery,
  ServiceSettings
} from '@amap/amap_lbs_search';
import ArrayList from '@ohos.util.ArrayList';
import { AmapKeyStore } from '../core/AmapKeyStore';

const AMAP_PRIVACY_URL = 'https://lbs.amap.com/pages/privacy/';
const POI_REFRESH_INTERVAL_MS = 30000;
const POI_REFRESH_DISTANCE_M = 50;

class AmapPlaceItem {
  id: string;
  name: string;
  address: string;
  type: string;
  distanceM: number;
  latitude: number;
  longitude: number;

  constructor(
    id: string,
    name: string,
    address: string,
    type: string,
    distanceM: number,
    latitude: number,
    longitude: number
  ) {
    this.id = id;
    this.name = name;
    this.address = address;
    this.type = type;
    this.distanceM = distanceM;
    this.latitude = latitude;
    this.longitude = longitude;
  }
}

@Component
export struct AmapMapPanel {
  onClose: () => void = () => {
  };
  onNeedLocation: () => void = () => {
  };
  @Prop @Watch('onLocationPropsChanged') latitude: number = 0;
  @Prop @Watch('onLocationPropsChanged') longitude: number = 0;
  @Prop @Watch('onInitialAddressChanged') initialAddress: string = '';
  @Prop accuracy: number = 0;
  @State settingsLoaded: boolean = false;
  @State apiKey: string = '';
  @State keyInput: string = '';
  @State privacyAgreed: boolean = false;
  @State mapVisible: boolean = false;
  @State mapReady: boolean = false;
  @State statusText: string = '正在读取地图配置…';
  @State currentAddress: string = '等待高德地图定位';
  @State poiItems: AmapPlaceItem[] = [];
  @State searchKeyword: string = '美食';
  @State selectedPlaceName: string = '';
  @State routeSummary: string = '';
  private preferencesStore: preferences.Preferences | null = null;
  private mapView: MapView | null = null;
  private map: AMap | null = null;
  private mapLocationListener: OnLocationChangedListener | null = null;
  private latestLocation: geoLocationManager.Location | null = null;
  private latestLatLng: LatLng | null = null;
  private firstFix: boolean = true;
  private refreshing: boolean = false;
  private refreshAttempt: number = 0;
  private lastRefreshAt: number = 0;
  private lastRefreshLatitude: number = 0;
  private lastRefreshLongitude: number = 0;
  private currentCity: string = '';
  private mapCreatedCallback: (mapView?: MapView, mapViewName?: string) => void =
    (mapView?: MapView, _mapViewName?: string): void => {
      if (mapView === undefined || this.mapView !== null) {
        return;
      }
      this.mapView = mapView;
      mapView.onCreate();
      mapView.getMapAsync((map: AMap): void => {
        this.map = map;
        this.configureMap();
      });
    };

  aboutToAppear(): void {
    this.loadSavedSettings();
  }

  aboutToDisappear(): void {
    this.refreshAttempt += 1;
    this.refreshing = false;
    MapViewManager.getInstance().unregisterMapViewCreatedCallback(this.mapCreatedCallback);
    if (this.mapView !== null) {
      this.mapView.onPause();
      this.mapView.onDestroy();
      this.mapView = null;
    }
    this.map = null;
    this.mapLocationListener = null;
  }

  private async loadSavedSettings(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.preferencesStore = await preferences.getPreferences(context, 'saig_app');
      const savedKey =
        await AmapKeyStore.loadOrMigrate(this.preferencesStore);
      const savedAgreement =
        `${await this.preferencesStore.get('amap_privacy_agreed', 'false')}` === 'true';
      this.apiKey = savedKey;
      this.keyInput = savedKey;
      this.privacyAgreed = savedAgreement;
      this.settingsLoaded = true;
      if (savedKey.length > 0 && savedAgreement) {
        this.activateMap(savedKey);
      } else if (savedKey.length > 0) {
        this.statusText = '请先确认高德 SDK 隐私说明';
      } else {
        this.statusText = '请先配置绑定当前应用的高德 HarmonyOS Key';
      }
    } catch (error) {
      this.settingsLoaded = true;
      this.statusText = `读取地图配置失败：${String(error)}`;
    }
  }

  private async saveAndActivate(): Promise<void> {
    const key = this.keyInput.trim();
    if (key.length < 10) {
      this.statusText = '高德 Key 格式不完整';
      return;
    }
    if (!this.privacyAgreed) {
      this.statusText = '需要先确认高德 SDK 隐私说明';
      return;
    }
    try {
      if (this.preferencesStore === null) {
        throw new Error('本地配置尚未准备好');
      }
      await this.preferencesStore.put('amap_privacy_agreed', 'true');
      await this.preferencesStore.flush();
      const persistedKey = await AmapKeyStore.saveAndRemoveLegacy(
        this.preferencesStore,
        key
      );
      this.apiKey = persistedKey;
      this.activateMap(persistedKey);
    } catch (error) {
      this.statusText = `保存地图配置失败：${String(error)}`;
    }
  }

  private async acceptExistingKey(): Promise<void> {
    if (this.apiKey.length === 0) {
      return;
    }
    if (!this.privacyAgreed) {
      this.statusText = '请先打开隐私确认开关';
      return;
    }
    try {
      if (this.preferencesStore !== null) {
        await this.preferencesStore.put('amap_privacy_agreed', 'true');
        await this.preferencesStore.flush();
      }
      this.activateMap(this.apiKey);
    } catch (error) {
      this.statusText = `保存隐私状态失败：${String(error)}`;
    }
  }

  private activateMap(key: string): void {
    if (this.mapVisible) {
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      MapsInitializer.updatePrivacyShow(
        AMapPrivacyShowStatus.DidShow,
        AMapPrivacyInfoStatus.DidContain,
        context
      );
      MapsInitializer.updatePrivacyAgree(
        AMapPrivacyAgreeStatus.DidAgree,
        context
      );
      ServiceSettings.updatePrivacyShow(
        AMapPrivacyShowStatus.DidShow,
        AMapPrivacyInfoStatus.DidContain,
        context
      );
      ServiceSettings.updatePrivacyAgree(
        AMapPrivacyAgreeStatus.DidAgree,
        context
      );
      MapsInitializer.initialize(context);
      MapsInitializer.setApiKey(key);
      MapsInitializer.setMapLanguage('zh_cn');
      ServiceSettings.getInstance().setApiKey(key);
      ServiceSettings.getInstance().setLanguage(ServiceSettings.CHINESE);
      ServiceSettings.getInstance().setProtocol(ServiceSettings.HTTPS);
      MapViewManager.getInstance()
        .registerMapViewCreatedCallback(this.mapCreatedCallback);
      this.mapVisible = true;
      this.statusText = '高德地图正在初始化…';
      this.onNeedLocation();
      this.onInitialAddressChanged();
      this.onLocationPropsChanged();
    } catch (error) {
      this.mapVisible = false;
      this.statusText = `高德地图初始化失败：${String(error)}`;
    }
  }

  private configureMap(): void {
    const map = this.map;
    if (map === null) {
      return;
    }
    const style = new MyLocationStyle();
    style.myLocationType(MyLocationStyle.LOCATION_TYPE_FOLLOW);
    style.showMyLocation(true);
    style.interval(3000);
    map.setMyLocationStyle(style);
    const locationSource: LocationSource = {
      activate: (listener: OnLocationChangedListener): void => {
        this.mapLocationListener = listener;
        if (this.latestLocation !== null) {
          listener.onLocationChanged(this.latestLocation);
        }
      },
      deactivate: (): void => {
        this.mapLocationListener = null;
      }
    };
    map.setLocationSource(locationSource);
    map.setMyLocationEnabled(true);
    map.setOnMapLoadedListener((_map: AMap): void => {
      this.mapReady = true;
      this.statusText = '高德地图已加载';
    });
    if (this.latestLatLng !== null) {
      map.moveCamera(
        CameraUpdateFactory.newLatLngZoom(this.latestLatLng, 17)
      );
      if (this.lastRefreshAt === 0 || this.poiItems.length === 0) {
        this.refreshAmapContext(this.latestLatLng);
      }
    }
  }

  private onLocationPropsChanged(): void {
    if (
      !this.mapVisible ||
      (this.latitude === 0 && this.longitude === 0)
    ) {
      return;
    }
    const location: geoLocationManager.Location = {
      latitude: this.latitude,
      longitude: this.longitude,
      altitude: 0,
      accuracy: this.accuracy > 0 ? this.accuracy : 50,
      speed: 0,
      timeStamp: Date.now(),
      direction: 0,
      timeSinceBoot: 0
    };
    this.handleLocation(location);
  }

  private handleLocation(location: geoLocationManager.Location): void {
    if (!this.mapVisible) {
      return;
    }
    const converter = new CoordinateConverter(getContext(this) as common.UIAbilityContext);
    const converted = converter
      .from(CoordType.GPS)
      .coord(new LatLng(location.latitude, location.longitude))
      .convert();
    if (converted === undefined) {
      this.statusText = 'GPS 坐标转换为高德坐标失败';
      return;
    }
    location.latitude = converted.latitude;
    location.longitude = converted.longitude;
    this.latestLocation = location;
    this.latestLatLng = converted;
    this.mapLocationListener?.onLocationChanged(location);
    if (this.map !== null && this.firstFix) {
      this.firstFix = false;
      this.map.moveCamera(
        CameraUpdateFactory.newLatLngZoom(converted, 17)
      );
    }
    const now = Date.now();
    const moved = this.lastRefreshAt === 0 ||
      this.distanceMeters(
        this.lastRefreshLatitude,
        this.lastRefreshLongitude,
        converted.latitude,
        converted.longitude
      ) >= POI_REFRESH_DISTANCE_M;
    if (
      !this.refreshing &&
      (moved || now - this.lastRefreshAt >= POI_REFRESH_INTERVAL_MS)
    ) {
      this.refreshAmapContext(converted);
    }
  }

  private async refreshAmapContext(point: LatLng): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.lastRefreshAt = Date.now();
    this.lastRefreshLatitude = point.latitude;
    this.lastRefreshLongitude = point.longitude;
    const attempt = this.beginRefreshAttempt('正在查询高德附近地点…');
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const geocodeSearch = new GeocodeSearch(context);
      const query = new ReGeocodeQuery(
        new LatLonPoint(
          point.latitude,
          point.longitude
        ),
        1500,
        GeocodeSearch.AMAP
      );
      query.setExtensions(GeocodeSearch.EXTENSIONS_ALL);
      const pending = geocodeSearch.getFromLocation(query);
      if (pending !== undefined) {
        const address = await this.withGeocodeTimeout(pending);
        if (attempt !== this.refreshAttempt) {
          return;
        }
        if (address !== undefined) {
          this.applyAmapAddress(address);
        }
      }
      await this.searchNearby(this.searchKeyword, point, attempt);
    } catch (error) {
      if (attempt === this.refreshAttempt) {
        this.statusText = `高德地点查询失败：${String(error)}`;
      }
    } finally {
      if (attempt === this.refreshAttempt) {
        this.refreshing = false;
      }
    }
  }

  private beginRefreshAttempt(statusText: string): number {
    const attempt = ++this.refreshAttempt;
    this.refreshing = true;
    this.statusText = statusText;
    setTimeout(() => {
      if (
        attempt !== this.refreshAttempt ||
        !this.statusText.startsWith('正在')
      ) {
        return;
      }
      this.refreshAttempt += 1;
      this.refreshing = false;
      this.statusText = '附近查询超时，地图和定位仍可使用';
    }, 14000);
    return attempt;
  }

  private applyAmapAddress(address: ReGeocodeAddress | undefined): void {
    if (address === undefined) {
      this.currentAddress = '高德暂未返回可读地址';
      return;
    }
    const countryCode = (address.getCountryCode() ?? '').trim().toUpperCase();
    const country = (address.getCountry() ?? '').trim();
    if (
      this.initialAddress.includes('中国') &&
      (
        (countryCode.length > 0 && countryCode !== 'CN') ||
        (country.length > 0 && country !== '中国')
      )
    ) {
      this.currentAddress = this.initialAddress;
      return;
    }
    const structuredParts: Array<string> = [];
    const candidates: Array<string | undefined> = [
      address.getCountry(),
      address.getProvince(),
      address.getCity(),
      address.getDistrict(),
      address.getTownship(),
      address.getNeighborhood()
    ];
    for (let index = 0; index < candidates.length; index += 1) {
      const value = (candidates[index] ?? '').trim();
      if (value.length > 0 && !structuredParts.includes(value)) {
        structuredParts.push(value);
      }
    }
    this.currentCity =
      (address.getCity() ?? '').trim() ||
      (address.getDistrict() ?? '').trim() ||
      (address.getProvince() ?? '').trim();
    this.currentAddress = structuredParts.length > 0
      ? structuredParts.join(' · ')
      : (address.getFormatAddress() ?? '').trim();
  }

  private onInitialAddressChanged(): void {
    const address = this.initialAddress.trim();
    const looksLikeAddress =
      address.includes('中国') ||
      address.includes('省') ||
      address.includes('市');
    if (address.length === 0 || !looksLikeAddress) {
      return;
    }
    if (
      this.currentAddress.length === 0 ||
      this.currentAddress.includes('等待') ||
      this.currentAddress.includes('正在')
    ) {
      this.currentAddress = address;
    }
    if (this.currentCity.length === 0) {
      const parts = address.split(' · ');
      for (let index = 0; index < parts.length; index += 1) {
        if (parts[index].endsWith('市')) {
          this.currentCity = parts[index];
          break;
        }
      }
    }
  }

  private async withGeocodeTimeout(
    pending: Promise<ReGeocodeAddress | undefined>
  ): Promise<ReGeocodeAddress | undefined> {
    return Promise.race<ReGeocodeAddress | undefined>([
      pending,
      new Promise<ReGeocodeAddress | undefined>((resolve): void => {
        setTimeout(() => {
          resolve(undefined);
        }, 5000);
      })
    ]);
  }

  private async searchNearby(
    keyword: string,
    point: LatLng,
    attempt: number
  ): Promise<void> {
    const map = this.map;
    if (map === null) {
      if (attempt === this.refreshAttempt) {
        this.statusText = '地图正在初始化，附近查询稍后重试';
      }
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const query = new PoiQuery(
      keyword,
      '',
      this.currentCity.length > 0 ? this.currentCity : '全国'
    );
    query.setLocation(
      new LatLonPoint(
        point.latitude,
        point.longitude
      )
    );
    query.setDistanceSort(true);
    query.setPageSize(10);
    query.setExtensions(PoiSearch.EXTENSIONS_ALL);
    const search = new PoiSearch(context, query);
    search.setBound(
      PoiSearchBound.createCircleSearchBound(
        new LatLonPoint(
          point.latitude,
          point.longitude
        ),
        1500,
        true
      )
    );
    const result = await this.withPoiTimeout(search.searchPOI());
    if (attempt !== this.refreshAttempt) {
      return;
    }
    this.applyPoiResult(result);
  }

  private async withPoiTimeout(
    pending: Promise<PoiResult | undefined>
  ): Promise<PoiResult | undefined> {
    return Promise.race<PoiResult | undefined>([
      pending,
      new Promise<PoiResult | undefined>((resolve): void => {
        setTimeout(() => {
          resolve(undefined);
        }, 8000);
      })
    ]);
  }

  private applyPoiResult(result: PoiResult | undefined): void {
    const map = this.map;
    if (map === null || result === undefined) {
      this.poiItems = [];
      this.statusText = '附近暂未找到高德地点';
      return;
    }
    const pois = result.getPois();
    const nextItems: AmapPlaceItem[] = [];
    const markerOptions = new ArrayList<MarkerOptions>();
    let sequence = 0;
    pois.forEach((poi): void => {
      const point = poi.getLatLonPoint();
      if (point === undefined) {
        return;
      }
      const item = new AmapPlaceItem(
        poi.getPoiId() ?? `${sequence}`,
        poi.getTitle() ?? '未命名地点',
        poi.getSnippet() ?? '',
        poi.getTypeDes() ?? '',
        poi.getDistance(),
        point.getLatitude(),
        point.getLongitude()
      );
      nextItems.push(item);
      const marker = new MarkerOptions();
      marker
        .setPosition(new LatLng(item.latitude, item.longitude))
        .setTitle(item.name)
        .setSnippet(item.address);
      markerOptions.add(marker);
      sequence += 1;
    });
    this.poiItems = nextItems;
    map.clear(true);
    if (markerOptions.length > 0) {
      map.addMarkers(markerOptions, false);
    }
    this.statusText = `高德已找到 ${nextItems.length} 个附近地点`;
  }

  private async changeKeyword(keyword: string): Promise<void> {
    this.searchKeyword = keyword;
    this.selectedPlaceName = '';
    this.routeSummary = '';
    if (this.latestLatLng === null) {
      this.statusText = '等待当前定位后再搜索';
      return;
    }
    const attempt = this.beginRefreshAttempt(`正在搜索附近${keyword}…`);
    try {
      await this.searchNearby(keyword, this.latestLatLng, attempt);
    } catch (error) {
      if (attempt === this.refreshAttempt) {
        this.statusText = `高德搜索失败：${String(error)}`;
      }
    } finally {
      if (attempt === this.refreshAttempt) {
        this.refreshing = false;
      }
    }
  }

  private recenter(): void {
    if (this.map === null || this.latestLatLng === null) {
      this.statusText = '当前还没有可用的高德定位';
      return;
    }
    this.map.moveCamera(
      CameraUpdateFactory.newLatLngZoom(this.latestLatLng, 17)
    );
  }

  private async openNavigation(item: AmapPlaceItem): Promise<void> {
    if (this.latestLatLng === null) {
      this.statusText = '缺少当前定位，不能发起路线';
      return;
    }
    const from =
      `${this.latestLatLng.longitude.toFixed(6)},` +
      `${this.latestLatLng.latitude.toFixed(6)},当前位置`;
    const to =
      `${item.longitude.toFixed(6)},` +
      `${item.latitude.toFixed(6)},${encodeURIComponent(item.name)}`;
    const url =
      `https://uri.amap.com/navigation?from=${encodeURIComponent(from)}` +
      `&to=${encodeURIComponent(to)}&mode=walk&callnative=1&src=saigcityagent`;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const options: OpenLinkOptions = { appLinkingOnly: false };
      await context.openLink(url, options);
    } catch (error) {
      this.statusText = `打开高德导航失败：${String(error)}`;
    }
  }

  private async calculateRoute(item: AmapPlaceItem): Promise<void> {
    if (this.latestLatLng === null) {
      this.statusText = '缺少当前定位，不能计算路线';
      return;
    }
    this.statusText = '正在计算高德步行路线…';
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const routeSearch = new RouteSearch(context);
      const fromAndTo = new FromAndTo(
        new LatLonPoint(this.latestLatLng.latitude, this.latestLatLng.longitude),
        new LatLonPoint(item.latitude, item.longitude)
      );
      const query = new WalkRouteQuery(fromAndTo);
      query.setExtensions(RouteSearch.EXTENSIONS_ALL);
      const result = await routeSearch.calculateWalkRoute(query);
      const paths = result.getPaths();
      if (paths.length === 0) {
        this.selectedPlaceName = item.name;
        this.routeSummary = '高德暂未返回步行路线';
        return;
      }
      const path = paths[0];
      const minutes = Math.max(1, Math.round(path.getDuration() / 60));
      this.selectedPlaceName = item.name;
      this.routeSummary =
        `步行约 ${minutes} 分钟 · ${Math.round(path.getDistance())} 米`;
      this.statusText = '高德路线已计算';
    } catch (error) {
      this.selectedPlaceName = item.name;
      this.routeSummary = '高德路线计算失败';
      this.statusText = `高德路线失败：${String(error)}`;
    }
  }

  private async openPrivacyPolicy(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const options: OpenLinkOptions = { appLinkingOnly: false };
      await context.openLink(AMAP_PRIVACY_URL, options);
    } catch (error) {
      this.statusText = `打开隐私政策失败：${String(error)}`;
    }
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
    return earthRadius * 2 * Math.atan2(
      Math.sqrt(haversine),
      Math.sqrt(1 - haversine)
    );
  }

  @Builder
  private setupView(): void {
    Column({ space: 14 }) {
      Row() {
        Column({ space: 3 }) {
          Text('连接高德地图')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor('#15263A')
          Text('地图、蓝点、周边地点和路线使用同一套高德数据')
            .fontSize(12)
            .fontColor('#5F7084')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button('关闭')
          .height(44)
          .fontSize(12)
          .fontColor('#53667B')
          .backgroundColor('#EEF3F7')
          .borderRadius(14)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')

      TextInput({
        text: this.keyInput,
        placeholder: '粘贴绑定当前 AppID 的高德 HarmonyOS Key'
      })
        .type(InputType.Password)
        .width('100%')
        .height(50)
        .fontSize(13)
        .backgroundColor('#F4F7FA')
        .onChange((value: string) => {
          this.keyInput = value;
        })

      Row({ space: 10 }) {
        Toggle({ type: ToggleType.Switch, isOn: this.privacyAgreed })
          .selectedColor('#1F66B5')
          .onChange((value: boolean) => {
            this.privacyAgreed = value;
          })
        Text('我已知悉高德 SDK 会按隐私政策处理位置、搜索词和必要设备信息')
          .fontSize(11)
          .lineHeight(17)
          .fontColor('#53667B')
          .layoutWeight(1)
      }
      .width('100%')

      Button('查看高德隐私政策')
        .height(44)
        .fontSize(12)
        .fontColor('#1F66B5')
        .backgroundColor('#EAF4FF')
        .borderRadius(14)
        .onClick(() => {
          this.openPrivacyPolicy();
        })

      Button('保存 Key 并加载地图')
        .width('100%')
        .height(48)
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .backgroundColor('#1F66B5')
        .onClick(() => {
          this.saveAndActivate();
        })

      Text(this.statusText)
        .fontSize(11)
        .lineHeight(17)
        .fontColor('#617285')
    }
    .width('100%')
    .padding(22)
    .backgroundColor('#F8F8F5')
    .borderRadius(24)
  }

  @Builder
  private consentView(): void {
    Column({ space: 14 }) {
      Text('启用高德定位服务')
        .fontSize(23)
        .fontWeight(FontWeight.Bold)
        .fontColor('#15263A')
      Text('地图会使用你的前台位置。关闭地图或离开页面后，监听立即停止。')
        .fontSize(13)
        .lineHeight(21)
        .fontColor('#53667B')
      Text('高德 SDK 会按自身隐私政策处理经纬度、搜索词、应用信息和必要设备参数。')
        .fontSize(11)
        .lineHeight(18)
        .fontColor('#5F7084')
      Row({ space: 10 }) {
        Toggle({ type: ToggleType.Switch, isOn: this.privacyAgreed })
          .selectedColor('#1F66B5')
          .onChange((value: boolean) => {
            this.privacyAgreed = value;
          })
        Text('我已阅读并同意高德 SDK 隐私说明')
          .fontSize(12)
          .fontColor('#40546B')
          .layoutWeight(1)
      }
      .width('100%')
      Row({ space: 10 }) {
        Button('查看隐私政策')
          .layoutWeight(1)
          .height(44)
          .fontSize(12)
          .fontColor('#1F66B5')
          .backgroundColor('#EAF4FF')
          .onClick(() => {
            this.openPrivacyPolicy();
          })
        Button('同意并启用')
          .layoutWeight(1)
          .height(44)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .backgroundColor('#1F66B5')
          .onClick(() => {
            this.acceptExistingKey();
          })
      }
      .width('100%')
      Text(this.statusText)
        .fontSize(11)
        .fontColor('#617285')
      Button('关闭')
        .height(44)
        .fontSize(12)
        .fontColor('#66768A')
        .backgroundColor('#EEF3F7')
        .borderRadius(14)
        .onClick(() => {
          this.onClose();
        })
    }
    .width('100%')
    .padding(22)
    .backgroundColor('#F8F8F5')
    .borderRadius(24)
  }

  @Builder
  private mapToolbar(): void {
    Row({ space: 8 }) {
      Button('关闭')
        .height(44)
        .fontSize(12)
        .fontColor('#41566D')
        .backgroundColor('#F4F7FA')
        .onClick(() => {
          this.onClose();
        })
      Column({ space: 2 }) {
        Text('高德地图')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#15263A')
        Text(this.currentAddress)
          .fontSize(10)
          .fontColor('#5F7084')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button('回到定位')
        .height(44)
        .fontSize(11)
        .fontColor('#1F66B5')
        .backgroundColor('#EAF4FF')
        .onClick(() => {
          this.recenter();
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor('#F7FFFFFF')
    .borderRadius(18)
  }

  @Builder
  private poiPanel(): void {
    Column({ space: 8 }) {
      Row({ space: 7 }) {
        this.keywordButton('美食');
        this.keywordButton('咖啡');
        this.keywordButton('景点');
        this.keywordButton('商场');
      }
      .width('100%')
      if (this.poiItems.length > 0) {
        if (this.routeSummary.length > 0) {
          Column({ space: 4 }) {
            Text(this.selectedPlaceName)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor('#15263A')
            Text(this.routeSummary)
              .fontSize(11)
              .fontColor('#1F66B5')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(10)
          .backgroundColor('#EAF4FF')
          .borderRadius(14)
        }
        Scroll() {
          Column({ space: 7 }) {
            ForEach(this.poiItems, (item: AmapPlaceItem) => {
              Row({ space: 9 }) {
                Column({ space: 2 }) {
                  Text(item.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#24384E')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(
                    `${item.address} · ${item.type}` +
                    `${item.distanceM >= 0 ? ` · ${Math.round(item.distanceM)}米` : ''}`
                  )
                    .fontSize(11)
                    .fontColor('#5F7084')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Button('去这里')
                  .height(44)
                  .fontSize(11)
                  .fontColor('#1F66B5')
                  .backgroundColor('#EAF4FF')
                  .borderRadius(12)
                  .onClick(() => {
                    this.calculateRoute(item);
                  })
                Button('导航')
                  .height(44)
                  .fontSize(11)
                  .fontColor('#FFFFFF')
                  .backgroundColor('#1F66B5')
                  .borderRadius(12)
                  .onClick(() => {
                    this.openNavigation(item);
                  })
              }
              .width('100%')
              .padding(10)
              .backgroundColor('#FFFFFF')
              .borderRadius(14)
              .border({ width: 1, color: '#E6EEF7' })
            }, (item: AmapPlaceItem) => item.id)
          }
          .width('100%')
        }
        .width('100%')
        .constraintSize({ maxHeight: 250 })
        .scrollBar(BarState.Off)
      } else {
        Text(this.statusText)
          .width('100%')
          .fontSize(11)
          .fontColor('#7A8A9E')
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor('#F7FFFFFF')
    .borderRadius(20)
  }

  @Builder
  private keywordButton(keyword: string): void {
    Button(keyword)
      .height(40)
      .fontSize(12)
      .fontColor(this.searchKeyword === keyword ? '#FFFFFF' : '#53667B')
      .backgroundColor(
        this.searchKeyword === keyword ? '#1F66B5' : '#EEF3F7'
      )
      .onClick(() => {
        this.changeKeyword(keyword);
      })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        if (!this.settingsLoaded) {
          Column({ space: 10 }) {
            Text('正在读取高德地图配置…')
              .fontSize(15)
              .fontColor('#53667B')
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .height('100%')
        } else if (this.apiKey.length === 0) {
          this.setupView()
        } else if (!this.privacyAgreed) {
          this.consentView()
        } else if (this.mapVisible) {
          MapViewComponent()
            .width('100%')
            .height('100%')
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 14, right: 14, top: 16, bottom: 16 })
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#F8F8F5')

      if (this.mapVisible) {
        Column({ space: 8 }) {
          this.mapToolbar()
          Blank()
          this.poiPanel()
        }
        .width('100%')
        .height('100%')
        .padding({ left: 14, right: 14, top: 16, bottom: 16 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F8F8F5')
    .zIndex(70)
  }
}
