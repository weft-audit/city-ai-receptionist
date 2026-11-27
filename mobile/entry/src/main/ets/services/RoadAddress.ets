export interface RoadAddress {
  country: string;
  province: string;
  city: string;
  county: string;
  township: string;
  neighborhood: string;
  roadName: string;
  roadDistanceM: number | null;
  displayAddress: string;
  source: string;
  truthBoundary: string;
}

export interface RoadAddressProvider {
  reverseGeocode(latitude: number, longitude: number): Promise<RoadAddress | null>;
}
