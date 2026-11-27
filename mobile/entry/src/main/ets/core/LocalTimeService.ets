import { LocalTimeContext } from './LocalCoreTypes';

function padTwo(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

export function captureLocalTimeContext(
  now: Date = new Date()
): LocalTimeContext {
  const shanghai = new Date(now.getTime() + 8 * 60 * 60 * 1000);
  const year = shanghai.getUTCFullYear();
  const month = shanghai.getUTCMonth() + 1;
  const day = shanghai.getUTCDate();
  const hour = shanghai.getUTCHours();
  const minute = shanghai.getUTCMinutes();
  const second = shanghai.getUTCSeconds();
  const weekdaysZh = [
    '星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'
  ];
  const weekdaysEn = [
    'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'
  ];
  const monthsEn = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];
  const weekdayZh = weekdaysZh[shanghai.getUTCDay()];
  const weekdayEn = weekdaysEn[shanghai.getUTCDay()];
  const localDate = `${year}-${padTwo(month)}-${padTwo(day)}`;
  const localTime = `${padTwo(hour)}:${padTwo(minute)}:${padTwo(second)}`;
  return {
    epoch_ms: now.getTime(),
    iso_utc: now.toISOString(),
    timezone: 'Asia/Shanghai',
    local_date: localDate,
    local_time: localTime,
    weekday_zh: weekdayZh,
    weekday_en: weekdayEn,
    display_zh:
      `${year}年${month}月${day}日 ${weekdayZh} ${localTime}（Asia/Shanghai）`,
    display_en:
      `${monthsEn[month - 1]} ${day}, ${year}, ${weekdayEn}, ` +
      `${localTime} (Asia/Shanghai)`,
    speech_zh:
      `现在是${year}年${month}月${day}日${weekdayZh}` +
      `${hour}点${minute}分${second}秒。`,
    speech_en:
      `It is ${localTime} on ${weekdayEn}, ` +
      `${monthsEn[month - 1]} ${day}, ${year}, Wuhan time.`
  };
}

export function localTimeAnswer(
  context: LocalTimeContext,
  languageMode: string
): string {
  return languageMode === 'en' ?
    `It is ${context.display_en}. This value comes from the device clock.` :
    `现在是 ${context.display_zh}。时间来自当前设备时钟。`;
}

export function formatConversationMessageTime(
  isoUtc: string,
  now: Date = new Date()
): string {
  const captured = new Date(isoUtc);
  if (Number.isNaN(captured.getTime())) {
    return '';
  }
  const messageTime = captureLocalTimeContext(captured);
  const today = captureLocalTimeContext(now);
  const clock = messageTime.local_time.slice(0, 5);
  if (messageTime.local_date === today.local_date) {
    return clock;
  }
  return `${messageTime.local_date.slice(5)} ${clock}`;
}
