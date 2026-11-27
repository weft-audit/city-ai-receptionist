import { LocationAddress } from './LocationService';

export function privacySafeLocationText(
  displayAddress: string,
  address: LocationAddress | null
): string {
  const parts: string[] = [];
  if (address !== null) {
    for (const part of [
      address.countryName,
      address.administrativeArea,
      address.subAdministrativeArea,
      address.locality
    ]) {
      const value = part.trim();
      if (value.length > 0 && !parts.includes(value)) {
        parts.push(value);
      }
    }
  }
  if (parts.length > 0) {
    return `${parts.join(' · ')} 附近`;
  }
  const fallback = displayAddress.trim();
  if (fallback.length === 0) {
    return '';
  }
  const components = fallback
    .split(/[·，,]/)
    .map((item: string) => item.trim())
    .filter((item: string) => item.length > 0);
  if (components.length > 1) {
    return `${components.slice(0, 3).join(' · ')} 附近`;
  }
  return '位置已获取，精确地址已隐藏';
}
