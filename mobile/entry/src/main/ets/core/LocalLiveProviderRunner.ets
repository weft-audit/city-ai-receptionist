import { LocalAgentCore } from './LocalAgentCore';

export interface LocalLiveProviderCase {
  id: string;
  passed: boolean;
  detail: string;
}

export interface LocalLiveProviderReport {
  total: number;
  passed: number;
  elapsed_ms: number;
  cases: LocalLiveProviderCase[];
  failures: LocalLiveProviderCase[];
}

export class LocalLiveProviderRunner {
  static async run(
    core: LocalAgentCore
  ): Promise<LocalLiveProviderReport> {
    const startedAt = Date.now();
    const cases: LocalLiveProviderCase[] = [];
    const health = core.health();
    cases.push({
      id: 'KEY_PRESENT',
      passed: health.api_key_present,
      detail: `api_key_present=${health.api_key_present}`
    });
    const connection = await core.testProvider();
    cases.push({
      id: 'CONNECTIVITY',
      passed: connection.ok,
      detail: `${connection.code}, latency=${connection.latency_ms}ms`
    });
    let deltaCount = 0;
    let streamed = '';
    try {
      await core.resetSession();
      const result = await core.handleUserMessage(
        '武汉为什么叫江城？请结合长江和汉江解释。',
        (delta: string) => {
          deltaCount += 1;
          streamed += delta;
        }
      );
      cases.push({
        id: 'STREAM_SUCCESS',
        passed: !result.degraded &&
          result.provider === 'deepseek-flash' &&
          deltaCount > 0 &&
          streamed.trim().length > 0,
        detail: `provider=${result.provider}, deltas=${deltaCount}, ` +
          `chars=${streamed.length}, degraded=${result.degraded}`
      });
    } catch (error) {
      cases.push({
        id: 'STREAM_SUCCESS',
        passed: false,
        detail: `runtime=${String(error)}`
      });
    }
    let cancelTriggered = false;
    let cancelledWithError = false;
    let cancelDeltaCount = 0;
    try {
      await core.resetSession();
      await core.handleUserMessage(
        '请根据武汉本地资料，写2000字逐段讲解老汉口、江汉关和两江交汇的历史。',
        (delta: string) => {
          cancelDeltaCount += 1;
          if (!cancelTriggered && delta.length > 0) {
            cancelTriggered = true;
            core.cancel();
          }
        }
      );
    } catch (error) {
      cancelledWithError = String(error).includes('CANCELLED');
    }
    cases.push({
      id: 'STREAM_CANCEL',
      passed: cancelTriggered && cancelledWithError,
      detail: `triggered=${cancelTriggered}, deltas=${cancelDeltaCount}, ` +
        `cancelled=${cancelledWithError}`
    });
    const failures = cases.filter((item: LocalLiveProviderCase) => !item.passed);
    return {
      total: cases.length,
      passed: cases.length - failures.length,
      elapsed_ms: Date.now() - startedAt,
      cases: cases,
      failures: failures
    };
  }
}
