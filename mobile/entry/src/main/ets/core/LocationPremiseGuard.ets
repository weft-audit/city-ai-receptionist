export interface LocationPremiseAssessment {
  status: string;
  statedCity: string;
  currentCity: string;
  currentRegion: string;
  confirmation: string;
}

const KNOWN_CITIES: string[] = [
  '武汉', '上海', '北京', '天津', '重庆', '广州', '深圳', '杭州',
  '南京', '苏州', '成都', '西安', '郑州', '长沙', '合肥', '济南',
  '青岛', '大连', '沈阳', '长春', '哈尔滨', '石家庄', '廊坊',
  '太原', '呼和浩特', '南昌', '福州', '厦门', '南宁', '海口',
  '贵阳', '昆明', '拉萨', '兰州', '西宁', '银川', '乌鲁木齐',
  '香港', '澳门', '台北'
];

function normalizeCity(value: string): string {
  let city = value.trim();
  city = city.replace(/(?:特别行政区|自治州|地区|市)$/g, '');
  for (const known of KNOWN_CITIES) {
    if (city.includes(known)) {
      return known;
    }
  }
  return city;
}

export function extractLocationCity(address: string): string {
  const explicitCity = address.match(/([\u4e00-\u9fa5]{2,8})市/);
  if (explicitCity !== null) {
    return normalizeCity(explicitCity[1]);
  }
  for (const known of KNOWN_CITIES) {
    if (address.includes(known)) {
      return known;
    }
  }
  return '';
}

function currentRegionLabel(address: string, currentCity: string): string {
  const provinceMatch =
    address.match(/([\u4e00-\u9fa5]{2,8})(?:省|自治区|特别行政区)/);
  if (provinceMatch !== null && currentCity.length > 0) {
    return `${provinceMatch[1]}${currentCity}`;
  }
  return currentCity;
}

export function extractStatedOriginCity(text: string): string {
  const patterns: RegExp[] = [
    /(?:我|本人)(?:现在|目前)?(?:人在|在)([^，。；、,\s]{1,16}?)(?:市)?(?:出发|走|过去|到|来|参加|开会|出差|旅游|玩|附近|，|。|$)/,
    /(?:我|本人)?从([^，。；、,\s]{1,16}?)(?:市)?(?:出发|走|过去|到|来|参加|开会|出差|旅游|玩|附近|，|。|$)/,
    /(?:现在|目前)(?:在|从)([^，。；、,\s]{1,16}?)(?:市)?(?:出发|走|过去|到|来|参加|开会|出差|旅游|玩|附近|，|。|$)/,
    /以([^，。；、,\s]{1,16}?)(?:为|作为)(?:起点|出发地)/
  ];
  for (const pattern of patterns) {
    const match = text.match(pattern);
    if (match === null) {
      continue;
    }
    const city = normalizeCity(match[1]);
    if (KNOWN_CITIES.includes(city)) {
      return city;
    }
  }
  return '';
}

export function extractStatedDestinationCity(text: string): string {
  const matches = Array.from(
    text.matchAll(/(?:到|去|飞往|前往)([^，。；、,\s]{1,16}?)(?:市)?(?:开会|出差|参加|旅游|玩|，|。|$)/g)
  );
  for (const match of matches) {
    const city = normalizeCity(match[1]);
    if (KNOWN_CITIES.includes(city)) {
      return city;
    }
  }
  return '';
}

export function assessLocationPremise(
  text: string,
  displayAddress: string,
  confirmedCity: string = '',
  languageMode: string = 'zh-CN'
): LocationPremiseAssessment {
  const statedCity = extractStatedOriginCity(text);
  const currentCity = extractLocationCity(displayAddress);
  const currentRegion = currentRegionLabel(displayAddress, currentCity);
  const hubDeparture =
    /(?:从|由)?[^，。；]{0,16}(?:机场|航站楼|高铁站|火车站)(?:出发)?/.test(
      text
    );
  const conflict =
    statedCity.length > 0 &&
    currentCity.length > 0 &&
    statedCity !== currentCity &&
    !hubDeparture &&
    confirmedCity !== statedCity;
  const confirmation = conflict ?
    (languageMode === 'en' ?
      `You said ${statedCity}, but the current device location is ` +
        `${currentRegion || currentCity}. I will continue under the temporary ` +
        `assumption that ${statedCity} is the departure city. Please confirm: ` +
        `is this a test or scenario?\n\n` :
      `你说从${statedCity}出发，但当前设备定位显示${currentRegion || currentCity}。` +
        `我先按“${statedCity}出发”作为临时假设继续处理。` +
        `请确认一下：这是测试或情景演练吗？\n\n`) :
    '';
  return {
    status: conflict ? 'CONFLICT' : 'ALIGNED',
    statedCity: statedCity,
    currentCity: currentCity,
    currentRegion: currentRegion,
    confirmation: confirmation
  };
}

export function isLocationAssumptionConfirmation(
  text: string,
  pendingCity: string
): boolean {
  if (pendingCity.length === 0) {
    return false;
  }
  const normalized = text.trim();
  if (/^(?:是|对|是的|确认|可以|继续)[。！!]?$/.test(normalized)) {
    return true;
  }
  if (/(?:这是|是|按).{0,6}(?:测试|情景|演练|假设)/.test(normalized)) {
    return true;
  }
  return /测试|情景|演练|假设|按你理解|按这个|继续按/.test(normalized) &&
    normalized.includes(pendingCity);
}
