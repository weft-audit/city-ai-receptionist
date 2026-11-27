import { common } from '@kit.AbilityKit';
import { geoLocationManager } from '@kit.LocationKit';
import {
  AMapLocation,
  AMapLocationErrorInfo,
  AMapLocationManagerImpl,
  AMapLocationOption,
  AMapLocationReGeocodeLanguage,
  AMapLocationType,
  IAMapLocationListener
} from '@amap/amap_lbs_location';
import {
  AMapPrivacyAgreeStatus,
  AMapPrivacyInfoStatus,
  AMapPrivacyShowStatus
} from '@amap/amap_lbs_common';
import {
  LocationAddress,
  LocationService,
  NativeLocation,
  ResolvedAddress
} from './LocationService';
import { RoadAddressProvider } from './RoadAddress';

export interface LiveLocationCallbacks {
  onLocation: (location: NativeLocation) => void;
  onStatus: (text: string) => void;
  onError: (text: string) => void;
}

const ADDRESS_REFRESH_INTERVAL_MS = 30000;
const ADDRESS_REFRESH_DISTANCE_M = 50;
const AMAP_FALLBACK_TIMEOUT_MS = 9000;

export class LiveLocationService {
  private active: boolean = false;
  private callbacks: LiveLocationCallbacks | null = null;
  private context: common.UIAbilityContext | null = null;
  private listener: ((location: geoLocationManager.Location) => void) | null = null;
  private lastLocation: geoLocationManager.Location | null = null;
  private resolvedAddress: ResolvedAddress | null = null;
  private roadAddressProvider: RoadAddressProvider | null = null;
  private lastAddressAt: number = 0;
  private lastAddressLatitude: number = 0;
  private lastAddressLongitude: number = 0;
  private refreshingAddress: boolean = false;
  private startSequence: number = 0;
  private amapManager: AMapLocationManagerImpl | null = null;
  private amapListener: IAMapLocationListener | null = null;
  private amapFallbackTimer: number = -1;
  private amapReceivedLocation: boolean = false;

  async start(
    context: common.UIAbilityContext,
    callbacks: LiveLocationCallbacks,
    roadAddressProvider: RoadAddressProvider | null = null,
    amapApiKey: string = ''
  ): Promise<boolean> {
    this.stop();
    const sequence = this.startSequence + 1;
    this.startSequence = sequence;
    if (!geoLocationManager.isLocationEnabled()) {
      throw new Error('手机定位服务未开启');
    }
    await LocationService.ensurePermission(context);
    if (this.startSequence !== sequence) {
      return false;
    }
    this.context = context;
    this.callbacks = callbacks;
    this.roadAddressProvider = roadAddressProvider;
    this.active = true;
    if (amapApiKey.trim().length > 0 && this.startAmap(context, amapApiKey.trim())) {
      callbacks.onStatus('随行定位已开启 · 优先使用高德定位');
      this.amapFallbackTimer = setTimeout(() => {
        if (this.active && !this.amapReceivedLocation) {
          this.startSystemFallback('高德定位暂未返回，已切换系统定位');
        }
      }, AMAP_FALLBACK_TIMEOUT_MS);
      return true;
    }
    this.startSystemFallback('系统定位已开启');
    return true;
  }

  private startAmap(context: common.UIAbilityContext, apiKey: string): boolean {
    try {
      AMapLocationManagerImpl.setContinuousTaskEnabled(false);
      AMapLocationManagerImpl.setApiKey(apiKey);
      AMapLocationManagerImpl.updatePrivacyShow(
        AMapPrivacyShowStatus.DidShow,
        AMapPrivacyInfoStatus.DidContain,
        context
      );
      AMapLocationManagerImpl.updatePrivacyAgree(
        AMapPrivacyAgreeStatus.DidAgree,
        context
      );
      const manager = new AMapLocationManagerImpl(context);
      const listener: IAMapLocationListener = {
        onLocationChanged: (location: AMapLocation): void => {
          this.handleAmapLocation(location);
        },
        onLocationError: (error: AMapLocationErrorInfo): void => {
          if (!this.active) {
            return;
          }
          console.info(
            `SAIG_AMAP_LOCATION_FALLBACK ${error.errorCode}: ${error.errorMsg}`
          );
          this.startSystemFallback('高德定位不可用，已切换系统定位');
        }
      };
      const option: AMapLocationOption = {
        priority: geoLocationManager.LocationRequestPriority.FIRST_FIX,
        scenario: geoLocationManager.LocationRequestScenario.UNSET,
        timeInterval: 3,
        distanceInterval: 0,
        maxAccuracy: 100,
        allowsBackgroundLocationUpdates: false,
        locatingWithReGeocode: true,
        reGeocodeLanguage: AMapLocationReGeocodeLanguage.Chinese,
        isOffset: false
      };
      manager.setLocationListener(AMapLocationType.Updating, listener);
      manager.setLocationOption(AMapLocationType.Updating, option);
      manager.startUpdatingLocation();
      this.amapManager = manager;
      this.amapListener = listener;
      return true;
    } catch (error) {
      console.info(`SAIG_AMAP_LOCATION_INIT_FALLBACK ${String(error)}`);
      this.stopAmap();
      return false;
    }
  }

  private handleAmapLocation(location: AMapLocation): void {
    if (!this.active || this.callbacks === null) {
      return;
    }
    if ((location.errorCode ?? 0) !== 0) {
      this.startSystemFallback('高德定位出错，已切换系统定位');
      return;
    }
    this.amapReceivedLocation = true;
    if (this.amapFallbackTimer >= 0) {
      clearTimeout(this.amapFallbackTimer);
      this.amapFallbackTimer = -1;
    }
    const displayAddress = this.formatAmapAddress(location);
    this.callbacks.onStatus('高德定位中');
    this.callbacks.onLocation({
      latitude: location.latitude,
      longitude: location.longitude,
      accuracy: location.accuracy,
      capturedAt: new Date(location.timeStamp || Date.now()).toISOString(),
      geocoderAvailable: displayAddress.length > 0,
      addressSource: '高德定位',
      displayAddress: displayAddress,
      addressError: displayAddress.length > 0 ? '' : '高德地址解析中',
      mapKitError: '',
      address: this.toAmapAddress(location)
    });
  }

  private formatAmapAddress(location: AMapLocation): string {
    const directAddress = `${location.address ?? ''}`.trim();
    if (directAddress.length > 0) {
      return directAddress;
    }
    const parts: string[] = [];
    this.appendAddressPart(parts, location.country);
    this.appendAddressPart(parts, location.province);
    this.appendAddressPart(parts, location.city);
    this.appendAddressPart(parts, location.district);
    this.appendAddressPart(parts, location.street ?? location.road);
    this.appendAddressPart(parts, location.number);
    this.appendAddressPart(parts, location.poiName ?? location.aoiName);
    return parts.join(' · ');
  }

  private appendAddressPart(parts: string[], value: string | undefined): void {
    const text = `${value ?? ''}`.trim();
    if (text.length === 0 || parts.indexOf(text) >= 0) {
      return;
    }
    if (parts.length > 0 && parts[parts.length - 1].indexOf(text) >= 0) {
      return;
    }
    parts.push(text);
  }

  private toAmapAddress(location: AMapLocation): LocationAddress | null {
    const address: LocationAddress = {
      countryName: `${location.country ?? ''}`,
      administrativeArea: `${location.province ?? ''}`,
      subAdministrativeArea: `${location.city ?? ''}`,
      locality: `${location.district ?? ''}`,
      subLocality: '',
      roadName: `${location.street ?? location.road ?? ''}`,
      subRoadName: '',
      premises: `${location.buildingName ?? ''}`,
      placeName: `${location.poiName ?? location.aoiName ?? location.description ?? ''}`
    };
    if (
      address.countryName.length === 0 &&
      address.administrativeArea.length === 0 &&
      address.subAdministrativeArea.length === 0 &&
      address.locality.length === 0 &&
      address.roadName.length === 0 &&
      address.premises.length === 0 &&
      address.placeName.length === 0
    ) {
      return null;
    }
    return address;
  }

  private startSystemFallback(statusText: string): void {
    if (!this.active) {
      return;
    }
    this.stopAmap();
    if (this.listener !== null || this.callbacks === null) {
      return;
    }
    this.amapReceivedLocation = false;
    const listener = (location: geoLocationManager.Location): void => {
      this.processLocation(location);
    };
    const request: geoLocationManager.ContinuousLocationRequest = {
      interval: 3,
      locationScenario: geoLocationManager.PowerConsumptionScenario.LOW_POWER_CONSUMPTION,
      needPoi: false
    };
    this.listener = listener;
    geoLocationManager.on('locationChange', request, listener);
    this.callbacks.onStatus(statusText);
  }

  stop(): void {
    this.startSequence += 1;
    this.stopAmap();
    if (this.listener !== null) {
      geoLocationManager.off('locationChange', this.listener);
    }
    this.active = false;
    this.listener = null;
    this.context = null;
    this.callbacks = null;
    this.lastLocation = null;
    this.resolvedAddress = null;
    this.roadAddressProvider = null;
    this.lastAddressAt = 0;
    this.lastAddressLatitude = 0;
    this.lastAddressLongitude = 0;
    this.refreshingAddress = false;
  }

  private stopAmap(): void {
    if (this.amapFallbackTimer >= 0) {
      clearTimeout(this.amapFallbackTimer);
      this.amapFallbackTimer = -1;
    }
    if (this.amapManager !== null) {
      try {
        if (this.amapListener !== null) {
          this.amapManager.unRegisterLocationListener(AMapLocationType.Updating);
        }
        this.amapManager.stopUpdatingLocation();
        this.amapManager.onDestroy();
      } catch (_) {
      }
    }
    this.amapManager = null;
    this.amapListener = null;
    this.amapReceivedLocation = false;
  }

  isActive(): boolean {
    return this.active;
  }

  private processLocation(location: geoLocationManager.Location): void {
    if (!this.active || this.callbacks === null) {
      return;
    }
    this.lastLocation = location;
    this.emitLocation(location);
    const now = Date.now();
    const moved = this.resolvedAddress === null ||
      this.distanceMeters(
        this.lastAddressLatitude,
        this.lastAddressLongitude,
        location.latitude,
        location.longitude
      ) >= ADDRESS_REFRESH_DISTANCE_M;
    const streetStillMissing =
      this.resolvedAddress !== null &&
      (this.resolvedAddress.address?.roadName?.trim().length ?? 0) === 0;
    const retryMissingStreet =
      streetStillMissing &&
      now - this.lastAddressAt >= ADDRESS_REFRESH_INTERVAL_MS;
    if (
      this.resolvedAddress === null ||
      moved ||
      retryMissingStreet
    ) {
      this.refreshAddress(location.latitude, location.longitude);
    }
  }

  private async refreshAddress(latitude: number, longitude: number): Promise<void> {
    if (this.refreshingAddress || this.context === null || !this.active) {
      return;
    }
    this.refreshingAddress = true;
    this.callbacks?.onStatus('正在更新当前位置地址…');
    try {
      const resolved = await LocationService.resolveAddress(
        this.context,
        latitude,
        longitude,
        this.roadAddressProvider
      );
      if (!this.active) {
        return;
      }
      this.resolvedAddress = resolved;
      this.lastAddressAt = Date.now();
      this.lastAddressLatitude = latitude;
      this.lastAddressLongitude = longitude;
      this.callbacks?.onStatus(
        resolved.displayAddress.length > 0
          ? '实时定位中'
          : '实时定位中，地址暂未解析'
      );
      if (this.lastLocation !== null) {
        this.emitLocation(this.lastLocation);
      }
    } catch (error) {
      if (this.active) {
        this.callbacks?.onError(`地址更新失败：${String(error)}`);
        this.callbacks?.onStatus('实时定位中，地址更新失败');
      }
    } finally {
      this.refreshingAddress = false;
    }
  }

  private emitLocation(location: geoLocationManager.Location): void {
    if (this.callbacks === null) {
      return;
    }
    const timeStamp = location.timeStamp ?? Date.now();
    const address = this.resolvedAddress;
    this.callbacks.onLocation({
      latitude: location.latitude,
      longitude: location.longitude,
      accuracy: location.accuracy,
      capturedAt: new Date(timeStamp).toISOString(),
      geocoderAvailable: address?.geocoderAvailable ?? false,
      addressSource: address?.addressSource ?? '',
      displayAddress: address?.displayAddress ?? '',
      addressError: address?.addressError ?? '地址正在解析',
      mapKitError: address?.mapKitError ?? '',
      address: address?.address ?? null
    });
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
}
