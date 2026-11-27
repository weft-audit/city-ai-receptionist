import { Want } from '@kit.AbilityKit';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { http } from '@kit.NetworkKit';
import { describe, it, expect } from '@ohos/hypium';

export default function abilityTest() {
  describe('ActsAbilityTest', () => {
    it('entry_ability_launches_and_becomes_top', 0, async () => {
      const argumentsInfo = abilityDelegatorRegistry.getArguments();
      const delegator = abilityDelegatorRegistry.getAbilityDelegator();
      const want: Want = {
        bundleName: argumentsInfo.bundleName,
        moduleName: 'entry',
        abilityName: 'EntryAbility'
      };
      const monitor: abilityDelegatorRegistry.AbilityMonitor = {
        abilityName: 'EntryAbility',
        moduleName: 'entry'
      };
      await delegator.addAbilityMonitor(monitor);
      try {
        const creation = delegator.waitAbilityMonitor(monitor, 15000);
        await delegator.startAbility(want);
        const launchedAbility = await creation;
        expect(launchedAbility.context.abilityInfo.name)
          .assertEqual('EntryAbility');
        expect(launchedAbility.context.abilityInfo.bundleName)
          .assertEqual(argumentsInfo.bundleName);
      } finally {
        await delegator.removeAbilityMonitor(monitor);
      }
    });

    it('public_amap_poi_endpoint_returns_reception_candidates', 0,
      async () => {
        const keyword = encodeURIComponent('武汉 武昌站 酒店');
        const endpoint =
          'https://ditu.amap.com/service/poiInfoPlan' +
            `?keywords=${keyword}&city=100000&dir=from` +
            '&pagesize=9&pagenum=1&addr_poi_merge=false';
        const request = http.createHttp();
        try {
          const response = await request.request(endpoint, {
            method: http.RequestMethod.GET,
            header: {
              'Accept': 'application/json',
              'Referer': 'https://ditu.amap.com/ssr/search',
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ' +
                'AppleWebKit/537.36 (KHTML, like Gecko) ' +
                'Chrome/124.0.0.0 Safari/537.36'
            },
            expectDataType: http.HttpDataType.STRING,
            connectTimeout: 8000,
            readTimeout: 12000,
            usingCache: false
          });
          expect(response.responseCode).assertEqual(200);
          expect(typeof response.result).assertEqual('string');
          const body = response.result as string;
          expect(body.includes('"poi_list"')).assertTrue();
          expect(body.includes('酒店')).assertTrue();
        } finally {
          request.destroy();
        }
      });

    it('city_scoped_amap_poi_query_returns_wuhan_candidates', 0,
      async () => {
        const keyword = encodeURIComponent('武昌站 酒店');
        const city = encodeURIComponent('武汉');
        const endpoint =
          'https://ditu.amap.com/service/poiInfoPlan' +
            `?keywords=${keyword}&city=${city}&dir=from` +
            '&pagesize=9&pagenum=1&addr_poi_merge=false';
        const request = http.createHttp();
        try {
          const response = await request.request(endpoint, {
            method: http.RequestMethod.GET,
            header: {
              'Accept': 'application/json',
              'Referer': 'https://ditu.amap.com/ssr/search',
              'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) ' +
                'AppleWebKit/537.36 (KHTML, like Gecko) ' +
                'Chrome/124.0.0.0 Safari/537.36'
            },
            expectDataType: http.HttpDataType.STRING,
            connectTimeout: 8000,
            readTimeout: 12000,
            usingCache: false
          });
          expect(response.responseCode).assertEqual(200);
          expect(typeof response.result).assertEqual('string');
          const body = response.result as string;
          expect(body.includes('"poi_list"')).assertTrue();
          expect(body.includes('酒店')).assertTrue();
        } finally {
          request.destroy();
        }
      });
  });
}
