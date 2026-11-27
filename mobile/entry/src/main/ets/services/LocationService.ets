import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { geoLocationManager } from '@kit.LocationKit';
import { mapCommon, site } from '@kit.MapKit';
import { RoadAddress, RoadAddressProvider } from './RoadAddress';

export interface LocationAddress {
  countryName: string;
  administrativeArea: string;
  subAdministrativeArea: string;
  locality: string;
  subLocality: string;
  roadName: string;
  subRoadName: string;
  premises: string;
  placeName: string;
}

export interface NativeLocation {
  latitude: number;
  longitude: number;
  accuracy: number;
  capturedAt: string;
  geocoderAvailable: boolean;
  addressSource: string;
  displayAddress: string;
  addressError: string;
  mapKitError: string;
  address: LocationAddress | null;
}

export interface ResolvedAddress {
  geocoderAvailable: boolean;
  addressSource: string;
  displayAddress: string;
  addressError: string;
  mapKitError: string;
  address: LocationAddress | null;
}

export class LocationService {
  static async ensurePermission(context: common.UIAbilityContext): Promise<void> {
    const permissions: Array<Permissions> = [
      'ohos.permission.APPROXIMATELY_LOCATION',
      'ohos.permission.LOCATION'
    ];
    const atManager = abilityAccessCtrl.createAtManager();
    const permissionResult = await atManager.requestPermissionsFromUser(context, permissions);
    const denied = permissionResult.authResults.some((result: number) => result !== 0);
    if (denied) {
      throw new Error('定位权限未授予');
    }
  }

  static async getCurrent(
    context: common.UIAbilityContext,
    roadAddressProvider: RoadAddressProvider | null = null
  ): Promise<NativeLocation> {
    if (!geoLocationManager.isLocationEnabled()) {
      throw new Error('手机定位服务未开启');
    }

    await LocationService.ensurePermission(context);

    const request: geoLocationManager.CurrentLocationRequest = {
      priority: geoLocationManager.LocationRequestPriority.ACCURACY,
      scenario: geoLocationManager.LocationRequestScenario.DAILY_LIFE_SERVICE,
      maxAccuracy: 100,
      timeoutMs: 15000
    };
    const location = await geoLocationManager.getCurrentLocation(request);
    const timeStamp = location.timeStamp ?? Date.now();
    const resolved = await LocationService.resolveAddress(
      context,
      location.latitude,
      location.longitude,
      roadAddressProvider
    );
    return {
      latitude: location.latitude,
      longitude: location.longitude,
      accuracy: location.accuracy,
      capturedAt: new Date(timeStamp).toISOString(),
      geocoderAvailable: resolved.geocoderAvailable,
      addressSource: resolved.addressSource,
      displayAddress: resolved.displayAddress,
      addressError: resolved.addressError,
      mapKitError: resolved.mapKitError,
      address: resolved.address
    };
  }

  static async resolveAddress(
    context: common.UIAbilityContext,
    latitude: number,
    longitude: number,
    roadAddressProvider: RoadAddressProvider | null = null
  ): Promise<ResolvedAddress> {
    let geocoderAvailable = false;
    let addressSource = '';
    let displayAddress = '';
    let addressError = '';
    let mapKitError = '';
    let address: LocationAddress | null = null;
    let addressScore = -1;

    try {
      const mapKitAddress = await LocationService.reverseGeocodeWithMapKit(
        context,
        latitude,
        longitude
      );
      if (mapKitAddress !== null) {
        const formattedAddress = LocationService.formatAddress(mapKitAddress);
        if (formattedAddress.length > 0) {
          address = mapKitAddress;
          displayAddress = formattedAddress;
          addressSource = 'Huawei MapKit';
          geocoderAvailable = true;
          addressScore = LocationService.locationAddressSpecificity(mapKitAddress);
        }
      }
    } catch (error) {
      const mapKitBusinessError = error as BusinessError;
      mapKitError = `${mapKitBusinessError.code}: ${mapKitBusinessError.message}`;
      console.info(`SAIG_MAPKIT_FALLBACK ${mapKitError}`);
    }

    try {
      const systemGeocoderAvailable = geoLocationManager.isGeocoderAvailable();
      if (systemGeocoderAvailable) {
        geocoderAvailable = true;
      }
      if (
        systemGeocoderAvailable &&
        (address === null || !LocationService.hasNamedRoad(address))
      ) {
        const reverseRequest: geoLocationManager.ReverseGeoCodeRequest = {
          latitude: latitude,
          longitude: longitude,
          locale: 'zh-CN',
          maxItems: 5
        };
        const addresses = await geoLocationManager.getAddressesFromLocation(reverseRequest);
        if (addresses.length === 0) {
          if (displayAddress.length === 0) {
            addressError = '系统地址解析没有返回结果';
          }
        } else {
          const selected = LocationService.selectMostSpecificAddress(addresses);
          const candidate = LocationService.toLocationAddress(selected);
          const candidateAddress = LocationService.formatAddress(candidate);
          const candidateScore = LocationService.addressSpecificity(selected);
          if (candidateAddress.length > 0 && candidateScore >= addressScore) {
            address = candidate;
            displayAddress = candidateAddress;
            addressSource = 'HarmonyOS Geocoder';
            addressScore = candidateScore;
            addressError = '';
          } else if (displayAddress.length === 0) {
            addressError = '系统只返回了空地址字段';
          }
        }
      } else if (displayAddress.length === 0 && !systemGeocoderAvailable) {
        addressError = '系统地址解析服务不可用';
      }
    } catch (error) {
      if (displayAddress.length === 0) {
        addressError = `系统地址解析失败：${String(error)}`;
      }
      console.info(`SAIG_SYSTEM_GEOCODER_FALLBACK ${String(error)}`);
    }

    if (
      roadAddressProvider !== null &&
      (address === null || !LocationService.hasNamedRoad(address))
    ) {
      try {
        const roadAddress = await roadAddressProvider.reverseGeocode(
          latitude,
          longitude
        );
        if (
          roadAddress !== null &&
          roadAddress.roadName.trim().length > 0
        ) {
          address = LocationService.mergeRoadAddress(address, roadAddress);
          const mergedAddress = LocationService.formatAddress(address);
          if (mergedAddress.length > 0) {
            displayAddress = mergedAddress;
            addressSource = LocationService.mergeAddressSource(
              addressSource,
              roadAddress.source
            );
            addressError = '';
          }
        }
      } catch (error) {
        console.info(`SAIG_ROAD_GEOCODER_FALLBACK ${String(error)}`);
      }
    }

    if (displayAddress.length === 0 && addressError.length === 0) {
      addressError = '没有可显示地址';
    }

    return {
      geocoderAvailable: geocoderAvailable,
      addressSource: addressSource,
      displayAddress: displayAddress,
      addressError: addressError,
      mapKitError: mapKitError,
      address: address
    };
  }

  private static async reverseGeocodeWithMapKit(
    context: common.UIAbilityContext,
    latitude: number,
    longitude: number
  ): Promise<LocationAddress | null> {
    const point: mapCommon.LatLng = {
      latitude: latitude,
      longitude: longitude
    };
    const request: site.ReverseGeocodeParams = {
      location: point,
      radius: 200,
      language: 'zh-CN',
      isExtension: true,
      isNearbyAoi: true,
      sortRule: site.SortRule.DISTANCE
    };
    const result = await site.reverseGeocode(context, request);
    const components = result.addressComponent;
    const roadName = components.streetNumber?.streetName ??
      (result.roads && result.roads.length > 0 ? result.roads[0].name : '');
    const crosspoint = result.intersections && result.intersections.length > 0
      ? result.intersections[0].name
      : '';
    let premises = components.neighborhoods && components.neighborhoods.length > 0
      ? components.neighborhoods[0]
      : '';
    if (!premises && result.aois && result.aois.length > 0) {
      premises = result.aois[0].name ?? '';
    }
    const address: LocationAddress = {
      countryName: components.countryName ?? '',
      administrativeArea: components.adminLevel1 ?? '',
      subAdministrativeArea: components.adminLevel2 ?? components.city?.cityName ?? '',
      locality: components.adminLevel3 ?? components.locality ?? '',
      subLocality: components.adminLevel4 ?? components.adminLevel5 ?? components.subLocality1 ?? '',
      roadName: roadName ?? '',
      subRoadName: crosspoint ?? '',
      premises: premises ?? '',
      placeName: result.addressDescription ?? ''
    };
    return address;
  }

  private static toLocationAddress(source: geoLocationManager.GeoAddress): LocationAddress {
    return {
      countryName: source.countryName ?? '',
      administrativeArea: source.administrativeArea ?? '',
      subAdministrativeArea: source.subAdministrativeArea ?? '',
      locality: source.locality ?? '',
      subLocality: source.subLocality ?? '',
      roadName: source.roadName ?? '',
      subRoadName: source.subRoadName ?? '',
      premises: source.premises ?? '',
      placeName: source.placeName ?? ''
    };
  }

  private static hasNamedRoad(address: LocationAddress): boolean {
    return address.roadName.trim().length > 0;
  }

  private static mergeRoadAddress(
    base: LocationAddress | null,
    road: RoadAddress
  ): LocationAddress {
    const baseCountry = base?.countryName ?? '';
    const baseProvince = base?.administrativeArea ?? '';
    const baseCity = base?.subAdministrativeArea ?? '';
    const baseCounty = base?.locality ?? '';
    const baseTownship = base?.subLocality ?? '';
    const basePremises = base?.premises ?? '';
    const basePlaceName = base?.placeName ?? '';
    const neighborhood = road.neighborhood.trim();
    let roadLabel = road.roadName.trim();
    if (roadLabel.length > 0 && !roadLabel.endsWith('附近')) {
      roadLabel = `${roadLabel}附近`;
    }
    return {
      countryName: LocationService.selectAddressPart(baseCountry, road.country),
      administrativeArea: LocationService.selectAddressPart(baseProvince, road.province),
      subAdministrativeArea: LocationService.selectAddressPart(baseCity, road.city),
      locality: LocationService.selectAddressPart(baseCounty, road.county),
      subLocality: LocationService.selectAddressPart(baseTownship, road.township),
      roadName: roadLabel,
      subRoadName: base?.subRoadName ?? '',
      premises: neighborhood.length > 0 ? neighborhood : basePremises,
      placeName: neighborhood.length > 0 ? '' : basePlaceName
    };
  }

  private static selectAddressPart(primary: string, fallback: string): string {
    const primaryValue = primary.trim();
    if (primaryValue.length > 0) {
      return primaryValue;
    }
    return fallback.trim();
  }

  private static mergeAddressSource(primary: string, fallback: string): string {
    const primaryValue = primary.trim();
    const fallbackValue = fallback.trim();
    if (primaryValue.length === 0) {
      return fallbackValue;
    }
    if (fallbackValue.length === 0 || primaryValue.includes(fallbackValue)) {
      return primaryValue;
    }
    return `${primaryValue} + ${fallbackValue}`;
  }

  private static locationAddressSpecificity(source: LocationAddress): number {
    let score = 0;
    if (source.countryName) {
      score += 1;
    }
    if (source.administrativeArea) {
      score += 1;
    }
    if (source.subAdministrativeArea) {
      score += 1;
    }
    if (source.locality) {
      score += 1;
    }
    if (source.subLocality) {
      score += 1;
    }
    if (source.roadName) {
      score += 3;
    }
    if (source.subRoadName) {
      score += 1;
    }
    if (source.premises) {
      score += 3;
    }
    if (source.placeName) {
      score += 1;
    }
    return score;
  }

  private static selectMostSpecificAddress(
    addresses: Array<geoLocationManager.GeoAddress>
  ): geoLocationManager.GeoAddress {
    let selected = addresses[0];
    let selectedScore = LocationService.addressSpecificity(selected);
    for (let index = 1; index < addresses.length; index += 1) {
      const candidateScore = LocationService.addressSpecificity(addresses[index]);
      if (candidateScore > selectedScore) {
        selected = addresses[index];
        selectedScore = candidateScore;
      }
    }
    return selected;
  }

  private static addressSpecificity(source: geoLocationManager.GeoAddress): number {
    let score = 0;
    if (source.countryName) {
      score += 1;
    }
    if (source.administrativeArea) {
      score += 1;
    }
    if (source.subAdministrativeArea) {
      score += 1;
    }
    if (source.locality) {
      score += 1;
    }
    if (source.subLocality) {
      score += 1;
    }
    if (source.roadName) {
      score += 3;
    }
    if (source.subRoadName) {
      score += 1;
    }
    if (source.premises) {
      score += 3;
    }
    if (source.placeName) {
      score += 1;
    }
    return score;
  }

  private static formatAddress(address: LocationAddress): string {
    const parts: Array<string> = [];
    LocationService.appendAddressPart(parts, address.countryName);
    LocationService.appendAddressPart(parts, address.administrativeArea);
    LocationService.appendAddressPart(parts, address.subAdministrativeArea);
    LocationService.appendAddressPart(parts, address.locality);
    LocationService.appendAddressPart(parts, address.subLocality);
    LocationService.appendAddressPart(parts, address.premises);
    LocationService.appendAddressPart(parts, address.roadName);
    LocationService.appendAddressPart(parts, address.subRoadName);
    LocationService.appendAddressPart(
      parts,
      LocationService.normalizePlaceName(address)
    );
    return parts.join(' · ');
  }

  private static normalizePlaceName(address: LocationAddress): string {
    let placeName = address.placeName.trim();
    const administrativeParts: Array<string> = [
      address.countryName.trim(),
      address.administrativeArea.trim(),
      address.subAdministrativeArea.trim(),
      address.locality.trim(),
      address.subLocality.trim()
    ];
    for (let index = 0; index < administrativeParts.length; index += 1) {
      const part = administrativeParts[index];
      if (part.length > 0 && placeName.startsWith(part)) {
        placeName = placeName.substring(part.length).trim();
      }
    }
    const detailParts: Array<string> = [
      address.roadName.trim(),
      address.subRoadName.trim(),
      address.premises.trim()
    ];
    for (let index = 0; index < detailParts.length; index += 1) {
      const part = detailParts[index];
      if (part.length > 0 && placeName.startsWith(part)) {
        placeName = placeName.substring(part.length).trim();
      }
    }
    return placeName;
  }

  private static appendAddressPart(parts: Array<string>, rawValue: string): void {
    const value = rawValue.trim();
    if (value.length === 0) {
      return;
    }
    for (let index = 0; index < parts.length; index += 1) {
      if (parts[index] === value) {
        return;
      }
    }
    parts.push(value);
  }
}
