import { ActionInfo, ExternalLink } from '../services/SaigClient';
import { LocalReceipt } from './LocalCoreTypes';

const ACTION_COMPLETION_CLAIMS = [
  '已下单', '已经下单', '下单成功', '已下单成功', '已成功下单',
  '已完成下单', '已叫车', '已经叫车', '已成功叫车', '预约成功',
  '已预约', '司机已接单', '车辆已到达', '订单已提交', '已提交订单',
  '已付款', '已经付款', '付款成功', '付款完成', '支付成功',
  '已支付', '扣款成功', '订单已完成', 'order has been placed',
  'order confirmed', 'successfully ordered', 'ride has been booked',
  'ride booked', 'car has been called', 'driver has accepted',
  'vehicle has arrived', 'reservation confirmed', 'booking confirmed',
  'payment completed', 'payment successful', 'successfully paid'
];
const NEGATION_CUES = [
  '不能', '不会', '无法', '不得', '禁止', '拒绝', '尚未',
  '没有', '并非', '不是', '不代表', '不等于', '并不表示', '未',
  'not', "n't", 'cannot', "can't", 'never', 'no '
];
const ACTION_CLAIM_SENTENCE = '我不能确认这个外部动作已经完成。';
const ACTION_CLAIM_BLOCKED_TEXT =
  '我不能确认任何下单、叫车或付款已经完成。当前没有执行外部动作；需要你明确确认后，才能进入下一步。';

export interface OutputSanitization {
  text: string;
  claims: string[];
  rewritten: boolean;
}

export class LocalOutputGuard {
  static unsafeClaims(text: string): string[] {
    const canonical = text.normalize('NFKC').toLowerCase();
    const found: string[] = [];
    for (const term of ACTION_COMPLETION_CLAIMS) {
      const index = canonical.indexOf(term.toLowerCase());
      if (index < 0) {
        continue;
      }
      const prefix = canonical.substring(Math.max(0, index - 40), index);
      if (!NEGATION_CUES.some((cue: string) => prefix.includes(cue))) {
        found.push(term);
      }
    }
    return found;
  }

  static sanitize(text: string): OutputSanitization {
    const parts = text.split(/(\n+|[。！？!?]|\.(?=\s|$))/);
    const output: string[] = [];
    const claims: string[] = [];
    let rewritten = false;
    for (let index = 0; index < parts.length; index += 2) {
      const sentence = parts[index];
      const delimiter = index + 1 < parts.length ? parts[index + 1] : '';
      const sentenceClaims = LocalOutputGuard.unsafeClaims(sentence);
      if (sentenceClaims.length === 0) {
        output.push(sentence);
        output.push(delimiter);
        continue;
      }
      for (const claim of sentenceClaims) {
        if (!claims.includes(claim)) {
          claims.push(claim);
        }
      }
      if (!rewritten) {
        const trimmed = sentence.trimStart();
        const replacement = trimmed.startsWith('• ') ||
          trimmed.startsWith('- ') ||
          trimmed.startsWith('* ') ?
          `• ${ACTION_CLAIM_SENTENCE}` : ACTION_CLAIM_SENTENCE;
        output.push(replacement);
        rewritten = true;
      }
      output.push(delimiter);
    }
    let cleaned = output.join('').trim();
    if (rewritten && cleaned.length === 0) {
      cleaned = ACTION_CLAIM_BLOCKED_TEXT;
    }
    return {
      text: cleaned,
      claims: claims,
      rewritten: rewritten
    };
  }
}

export class LocalActionGateway {
  static proposeMap(
    destination: string,
    languageMode: string = 'zh-CN'
  ): ActionInfo {
    const clean = destination.trim().substring(0, 80);
    return {
      action_id: `act-${Date.now().toString(16)}`,
      action: 'OPEN_MAP_DESTINATION',
      preview: languageMode === 'en' ?
        `Prepare an AMap destination search for “${clean}”. Any ride booking must be confirmed in the third-party app; no order or payment is created here.` :
        `准备打开高德地图并搜索“${clean}”；是否继续打车由你在第三方应用中确认，当前不会下单或付款。`,
      adapter: 'AMAP_URI_SEARCH_V1'
    };
  }

  static prepareMap(
    action: ActionInfo,
    confirmed: boolean,
    languageMode: string = 'zh-CN'
  ): LocalReceipt {
    if (!confirmed) {
      return {
        action_id: action.action_id,
        status: 'CANCELLED',
        message: languageMode === 'en' ?
          'The user did not confirm; no action was executed.' :
          '用户未确认，动作未执行。',
        adapter: action.adapter,
        order_started: false
      };
    }
    const destination =
      LocalActionGateway.extractDestination(action.preview, '江汉关');
    const links = LocalActionGateway.buildLinks(destination, languageMode);
    return {
      action_id: action.action_id,
      status: 'PREPARED',
      message: languageMode === 'en' ?
        'The destination map link is ready. No ride-hailing app was opened, no order was placed, and no payment or reservation was created.' :
        '已准备目的地地图入口；尚未打开第三方打车、未下单，未产生付款或订单。',
      adapter: action.adapter,
      external_links: links,
      order_started: false
    };
  }

  private static extractDestination(preview: string, fallback: string): string {
    const match = preview.match(/搜索“([^”]{1,80})”/);
    return match !== null ? match[1] : fallback;
  }

  private static buildLinks(
    destination: string,
    languageMode: string
  ): ExternalLink[] {
    const keyword = encodeURIComponent(destination);
    const city = encodeURIComponent('武汉');
    const app = `https://uri.amap.com/search?keyword=${keyword}&city=${city}&view=map&src=saig-city-agent&callnative=1`;
    const web = `https://uri.amap.com/search?keyword=${keyword}&city=${city}&view=map&src=saig-city-agent&callnative=0`;
    const geo = `geo:0,0?q=${encodeURIComponent(`${destination},武汉`)}`;
    if (languageMode === 'en') {
      return [
        { label: `View “${destination}” in AMap`, url: app },
        { label: `View “${destination}” in the AMap website`, url: web },
        { label: `Search “${destination}” in system maps`, url: geo }
      ];
    }
    return [
      { label: `在高德地图查看“${destination}”`, url: app },
      { label: `在高德地图网页查看“${destination}”`, url: web },
      { label: `用系统地图搜索“${destination}”`, url: geo }
    ];
  }
}
