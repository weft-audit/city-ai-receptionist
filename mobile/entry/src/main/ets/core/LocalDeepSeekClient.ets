import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';

const DEEPSEEK_ENDPOINT = 'https://api.deepseek.com/chat/completions';
const DEEPSEEK_MODEL = 'deepseek-flash';

export interface DeepSeekRequestMessage {
  role: string;
  content: string;
}

export interface LocalModelResult {
  text: string;
  degraded: boolean;
  error_code?: string;
}

interface DeepSeekDelta {
  content?: string;
}

interface DeepSeekChoice {
  delta?: DeepSeekDelta;
  finish_reason?: string;
}

interface DeepSeekChunk {
  choices?: DeepSeekChoice[];
}

interface DeepSeekBody {
  model: string;
  messages: DeepSeekRequestMessage[];
  stream: boolean;
  max_tokens: number;
  temperature: number;
}

export class LocalDeepSeekClient {
  private activeRequest: http.HttpRequest | null = null;
  private generation = 0;
  readonly endpoint: string = DEEPSEEK_ENDPOINT;
  readonly model: string = DEEPSEEK_MODEL;

  async compose(
    apiKey: string,
    systemPrompt: string,
    userText: string,
    fallbackText: string,
    onDelta: (delta: string) => void
  ): Promise<LocalModelResult> {
    if (apiKey.trim().length === 0) {
      return {
        text: fallbackText,
        degraded: true,
        error_code: 'API_KEY_MISSING'
      };
    }
    const generation = this.generation + 1;
    this.generation = generation;
    const request = http.createHttp();
    this.activeRequest = request;
    let received = '';
    let pending = '';
    const decoder = util.TextDecoder.create('utf-8');
    const dataHandler = (data: ArrayBuffer): void => {
      if (generation !== this.generation) {
        return;
      }
      pending += decoder.decodeWithStream(
        new Uint8Array(data),
        { stream: true }
      );
      let boundary = pending.indexOf('\n\n');
      while (boundary >= 0) {
        const packet = pending.substring(0, boundary).trim();
        pending = pending.substring(boundary + 2);
        this.consumePacket(packet, (delta: string) => {
          received += delta;
          onDelta(delta);
        });
        boundary = pending.indexOf('\n\n');
      }
    };
    request.on('dataReceive', dataHandler);
    const body: DeepSeekBody = {
      model: DEEPSEEK_MODEL,
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: userText }
      ],
      stream: true,
      max_tokens: 1200,
      temperature: 0.7
    };
    try {
      const status = await request.requestInStream(DEEPSEEK_ENDPOINT, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${apiKey.trim()}`
        },
        extraData: JSON.stringify(body),
        usingCache: false,
        connectTimeout: 12000,
        readTimeout: 90000
      });
      if (status !== 200) {
        return {
          text: fallbackText,
          degraded: true,
          error_code: `DEEPSEEK_HTTP_${status}`
        };
      }
      if (received.trim().length === 0) {
        return {
          text: fallbackText,
          degraded: true,
          error_code: 'DEEPSEEK_EMPTY'
        };
      }
      return { text: received.trim(), degraded: false };
    } catch (error) {
      if (generation !== this.generation) {
        return {
          text: '',
          degraded: true,
          error_code: 'CANCELLED'
        };
      }
      return {
        text: fallbackText,
        degraded: true,
        error_code: `DEEPSEEK_${String(error).substring(0, 80)}`
      };
    } finally {
      request.off('dataReceive', dataHandler);
      request.destroy();
      if (this.activeRequest === request) {
        this.activeRequest = null;
      }
    }
  }

  private consumePacket(
    packet: string,
    onDelta: (delta: string) => void
  ): void {
    const lines = packet.split('\n');
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed.startsWith('data:')) {
        continue;
      }
      const data = trimmed.substring(5).trim();
      if (data === '[DONE]') {
        return;
      }
      try {
        const chunk = JSON.parse(data) as DeepSeekChunk;
        const choice = chunk.choices?.length ? chunk.choices[0] : undefined;
        const delta = choice?.delta?.content;
        if (delta !== undefined && delta.length > 0) {
          onDelta(delta);
        }
      } catch (_) {
      }
    }
  }

  cancel(): void {
    this.generation += 1;
    const request = this.activeRequest;
    this.activeRequest = null;
    if (request !== null) {
      try {
        request.destroy();
      } catch (_) {
      }
    }
  }
}
