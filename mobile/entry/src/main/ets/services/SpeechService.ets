import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const ASR_DOMAIN = 0x0000;
const ASR_TAG = 'SAIG_ASR';
const TTS_DOMAIN = 0x0000;
const TTS_TAG = 'SAIG_TTS';
const TTS_SPEED = 1.12;
const TTS_PITCH = 1.04;
const TTS_VOLUME = 1.0;

export interface SpeechCallbacks {
  onListeningChange: (listening: boolean) => void;
  onPartialText: (text: string) => void;
  onFinalText: (text: string) => void;
  onSpeakingChange: (speaking: boolean) => void;
  onStatus: (text: string) => void;
  onError: (text: string) => void;
  onAudioInterrupted: () => void;
}

export function compactSpeechText(
  value: string,
  limit: number = 60,
  languageMode: string = 'zh-CN'
): string {
  const plain = value
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/\*\*|__|~~|`/g, '')
    .replace(/[*_#>]/g, '')
    .replace(/^\s*[-+]\s+/gm, '')
    .replace(/^\s*\|.*\|\s*$/gm, '')
    .replace(/＊/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  const cleaned = plain;
  if (cleaned.length <= limit) {
    return cleaned;
  }
  const cut = cleaned.substring(0, limit);
  const punctuation = languageMode === 'en' ?
    Math.max(
      cut.lastIndexOf('.'),
      cut.lastIndexOf('!'),
      cut.lastIndexOf('?'),
      cut.lastIndexOf(','),
      cut.lastIndexOf(';')
    ) :
    Math.max(
      cut.lastIndexOf('。'),
      cut.lastIndexOf('！'),
      cut.lastIndexOf('？'),
      cut.lastIndexOf('，'),
      cut.lastIndexOf('；')
    );
  if (punctuation >= 12) {
    return cut.substring(0, punctuation + 1);
  }
  return languageMode === 'en' ?
    `${cut.replace(/[,\s]+$/, '')}.` :
    `${cut.replace(/[，、；：\s]+$/, '')}。`;
}

export class SpeechService {
  private callbacks: SpeechCallbacks;
  private recognitionEngine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private audioCapturer: audio.AudioCapturer | null = null;
  private audioReadListener: ((data: ArrayBuffer) => void) | null = null;
  private ttsEngine: textToSpeech.TextToSpeechEngine | null = null;
  private audioSession: audio.AudioSessionManager | null = null;
  private audioSessionActive: boolean = false;
  private languageMode: string = 'zh-CN';
  private listening: boolean = false;
  private startPending: boolean = false;
  private speaking: boolean = false;
  private recognitionStarted: boolean = false;
  private finishRequested: boolean = false;
  private recognitionSessionId: string = '';
  private finalText: string = '';
  private pendingAudio: Uint8Array = new Uint8Array(0);
  private audioCaptureStarting: boolean = false;
  private ttsRequestCounter: number = 0;
  private activeTtsRequestId: string = '';
  private startSequence: number = 0;
  private remotePlayer: media.AVPlayer | null = null;
  private remotePlaybackToken: number = 0;
  private englishVoicePerson: number = 8;

  constructor(callbacks: SpeechCallbacks) {
    this.callbacks = callbacks;
  }

  async startListening(context: common.UIAbilityContext): Promise<void> {
    if (this.listening || this.startPending) {
      return;
    }
    if (this.languageMode === 'en') {
      this.callbacks.onError(
        'English voice input is not available with this device speech engine. Type in English instead.'
      );
      return;
    }
    const sequence = this.startSequence + 1;
    this.startSequence = sequence;
    this.startPending = true;
    this.finishRequested = false;
    this.finalText = '';
    this.recognitionSessionId = `saig-voice-${Date.now()}`;
    try {
      await this.ensureMicrophonePermission(context);
      if (this.startSequence !== sequence) {
        return;
      }
      this.stopSpeaking(false);
      await this.releaseAudioFocus();
      if (this.startSequence !== sequence) {
        return;
      }
      await this.ensureRecognitionEngine();
      if (this.startSequence !== sequence) {
        return;
      }
      if (this.recognitionEngine === null) {
        throw new Error('语音识别引擎未初始化');
      }
      this.recognitionStarted = false;
      this.setListening(true);
      this.callbacks.onStatus('正在准备麦克风…');
      hilog.info(
        ASR_DOMAIN,
        ASR_TAG,
        'startListening session=%{public}s audio=16000/1/16 offline=1',
        this.recognitionSessionId
      );
      this.recognitionEngine.startListening({
        sessionId: this.recognitionSessionId,
        audioInfo: {
          audioType: 'pcm',
          sampleRate: 16000,
          soundChannel: 1,
          sampleBit: 16,
          extraParams: {
            online: 1
          }
        },
        extraParams: {
          online: 1
        }
      });
    } catch (error) {
      hilog.error(
        ASR_DOMAIN,
        ASR_TAG,
        'startListening failed: %{public}s',
        this.describeError(error)
      );
      this.startPending = false;
      this.resetRecognition();
      this.callbacks.onError(`语音输入启动失败：${this.describeError(error)}`);
      await this.releaseAudioFocus();
    }
  }

  finishListening(): void {
    if (
      (!this.listening && !this.startPending) ||
      this.recognitionSessionId.length === 0
    ) {
      return;
    }
    this.finishRequested = true;
    this.callbacks.onStatus('正在结束录音并识别…');
    if (!this.recognitionStarted || this.recognitionEngine === null) {
      return;
    }
    const engine = this.recognitionEngine;
    const sessionId = this.recognitionSessionId;
    this.stopAudioCapture().then(() => {
      try {
        hilog.info(
          ASR_DOMAIN,
          ASR_TAG,
          'finish session=%{public}s',
          sessionId
        );
        if (
          engine === this.recognitionEngine &&
          sessionId === this.recognitionSessionId
        ) {
          engine.finish(sessionId);
        }
      } catch (error) {
        this.callbacks.onError(`结束录音失败：${this.describeError(error)}`);
        this.cancelListening();
      }
    });
  }

  cancelListening(reason: string = ''): void {
    hilog.info(
      ASR_DOMAIN,
      ASR_TAG,
      'cancelListening session=%{public}s reason=%{public}s',
      this.recognitionSessionId,
      reason.length > 0 ? reason : 'unspecified'
    );
    this.startSequence += 1;
    this.startPending = false;
    if (this.recognitionEngine !== null && this.recognitionSessionId.length > 0) {
      try {
        this.recognitionEngine.cancel(this.recognitionSessionId);
      } catch (_) {
      }
    }
    this.stopAudioCapture().catch((_error: Error) => {
    });
    this.resetRecognition();
    this.releaseAudioFocus().catch((_error: Error) => {
    });
  }

  async speak(text: string): Promise<void> {
    const content = compactSpeechText(
      text,
      this.languageMode === 'en' ? 120 : 72,
      this.languageMode
    );
    if (content.length === 0) {
      return;
    }
    try {
      await this.ensureAudioFocus();
      await this.ensureTtsEngine();
      if (this.ttsEngine === null) {
        throw new Error('语音播报引擎未初始化');
      }
      if (this.speaking || this.ttsEngine.isBusy()) {
        this.activeTtsRequestId = '';
        this.ttsEngine.stop();
      }
      this.ttsRequestCounter += 1;
      const requestId = `saig-tts-${this.ttsRequestCounter}`;
      this.activeTtsRequestId = requestId;
      this.speaking = true;
      this.callbacks.onSpeakingChange(true);
      this.callbacks.onStatus('正在播报回答');
      this.ttsEngine.speak(content, {
        requestId: requestId,
        extraParams: {
          'style': 'interaction-broadcast',
          'locate': 'CN',
          'speed': TTS_SPEED,
          'pitch': TTS_PITCH,
          'volume': TTS_VOLUME
        }
      });
    } catch (error) {
      this.speaking = false;
      this.callbacks.onSpeakingChange(false);
      this.callbacks.onError(
        this.languageMode === 'en' ?
          `English voice playback failed: ${this.describeError(error)}` :
          `语音播报失败：${this.describeError(error)}`
      );
      await this.releaseAudioFocus();
    }
  }

  setLanguageMode(languageMode: string): void {
    const nextMode = languageMode === 'en' ? 'en' : 'zh-CN';
    if (this.languageMode === nextMode) {
      return;
    }
    this.stopSpeaking();
    this.cancelListening();
    if (this.recognitionEngine !== null) {
      try {
        this.recognitionEngine.shutdown();
      } catch (_) {
      }
      this.recognitionEngine = null;
    }
    if (this.ttsEngine !== null) {
      try {
        this.ttsEngine.shutdown();
      } catch (_) {
      }
      this.ttsEngine = null;
    }
    this.languageMode = nextMode;
  }

  async speakRemote(url: string, fallbackText: string): Promise<void> {
    const content = compactSpeechText(
      fallbackText,
      this.languageMode === 'en' ? 120 : 72,
      this.languageMode
    );
    if (content.length === 0) {
      return;
    }
    await this.stopRemotePlayer();
    const token = this.remotePlaybackToken + 1;
    this.remotePlaybackToken = token;
    try {
      await this.ensureAudioFocus();
      if (this.ttsEngine !== null && this.ttsEngine.isBusy()) {
        this.activeTtsRequestId = '';
        this.ttsEngine.stop();
      }
      this.speaking = true;
      this.callbacks.onSpeakingChange(true);
      this.callbacks.onStatus('正在准备自然女声');
      hilog.info(TTS_DOMAIN, TTS_TAG, 'remote speech prepare');
      const player = await media.createAVPlayer();
      if (token !== this.remotePlaybackToken) {
        await player.release();
        return;
      }
      this.remotePlayer = player;
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (token !== this.remotePlaybackToken || player !== this.remotePlayer) {
          return;
        }
        if (state === 'initialized') {
          player.audioRendererInfo = {
            usage: audio.StreamUsage.STREAM_USAGE_VOICE_ASSISTANT,
            rendererFlags: 0
          };
          player.prepare().catch((error: BusinessError) => {
            this.fallbackRemoteSpeech(token, content, error);
          });
        } else if (state === 'prepared') {
          player.setVolume(1.0);
          player.play().catch((error: BusinessError) => {
            this.fallbackRemoteSpeech(token, content, error);
          });
        } else if (state === 'playing') {
          hilog.info(TTS_DOMAIN, TTS_TAG, 'remote speech playing');
          this.callbacks.onStatus('自然女声正在播报');
        } else if (state === 'completed') {
          hilog.info(TTS_DOMAIN, TTS_TAG, 'remote speech completed');
          this.completeRemotePlayback(token);
        } else if (state === 'error') {
          this.fallbackRemoteSpeech(token, content, new Error('AVPlayer error state'));
        }
      });
      player.on('error', (error: BusinessError) => {
        this.fallbackRemoteSpeech(token, content, error);
      });
      player.url = url;
    } catch (error) {
      await this.fallbackRemoteSpeech(token, content, error);
    }
  }

  stopSpeaking(releaseFocus: boolean = true): void {
    this.stopRemotePlayer().catch((_error: Error) => {
    });
    const wasSpeaking = this.speaking;
    if (
      this.ttsEngine !== null &&
      (wasSpeaking || this.ttsEngine.isBusy())
    ) {
      this.activeTtsRequestId = '';
      try {
        this.ttsEngine.stop();
      } catch (_) {
      }
    }
    this.speaking = false;
    this.callbacks.onSpeakingChange(false);
    if (wasSpeaking) {
      this.callbacks.onStatus('播报已停止');
    }
    if (releaseFocus) {
      this.releaseAudioFocus().catch((_error: Error) => {
      });
    }
  }

  shutdown(): void {
    this.cancelListening();
    this.stopSpeaking();
    if (this.audioSession !== null) {
      try {
        this.audioSession.off('audioSessionDeactivated');
      } catch (_) {
      }
    }
    if (this.recognitionEngine !== null) {
      try {
        this.recognitionEngine.shutdown();
      } catch (_) {
      }
      this.recognitionEngine = null;
    }
    this.stopAudioCapture().catch((_error: Error) => {
    });
    if (this.ttsEngine !== null) {
      try {
        this.ttsEngine.shutdown();
      } catch (_) {
      }
      this.ttsEngine = null;
    }
  }

  private async stopRemotePlayer(): Promise<void> {
    this.remotePlaybackToken += 1;
    const player = this.remotePlayer;
    this.remotePlayer = null;
    if (player === null) {
      return;
    }
    try {
      player.off('stateChange');
      player.off('error');
    } catch (_) {
    }
    try {
      await player.release();
    } catch (_) {
    }
  }

  private completeRemotePlayback(token: number): void {
    if (token !== this.remotePlaybackToken) {
      return;
    }
    const player = this.remotePlayer;
    this.remotePlayer = null;
    this.remotePlaybackToken += 1;
    this.speaking = false;
    this.callbacks.onSpeakingChange(false);
    this.callbacks.onStatus('播报完成');
    if (player !== null) {
      player.release().catch((_error: BusinessError) => {
      });
    }
    this.releaseAudioFocus().catch((_error: Error) => {
    });
  }

  private async fallbackRemoteSpeech(
    token: number,
    fallbackText: string,
    error: Object
  ): Promise<void> {
    if (token !== this.remotePlaybackToken) {
      return;
    }
    this.remotePlaybackToken += 1;
    const player = this.remotePlayer;
    this.remotePlayer = null;
    this.speaking = false;
    this.callbacks.onSpeakingChange(false);
    if (player !== null) {
      try {
        player.off('stateChange');
        player.off('error');
        await player.release();
      } catch (_) {
      }
    }
    hilog.warn(
      TTS_DOMAIN,
      TTS_TAG,
      'remote speech failed, fallback system voice: %{public}s',
      this.describeError(error)
    );
    this.callbacks.onStatus('自然女声暂不可用，使用离线女声');
    await this.speak(fallbackText);
  }

  private async ensureMicrophonePermission(context: common.UIAbilityContext): Promise<void> {
    const permissions: Array<Permissions> = ['ohos.permission.MICROPHONE'];
    const atManager = abilityAccessCtrl.createAtManager();
    const result = await atManager.requestPermissionsFromUser(context, permissions);
    if (result.authResults.some((authResult: number) => authResult !== 0)) {
      throw new Error('麦克风权限未授予');
    }
  }

  private async ensureRecognitionEngine(): Promise<void> {
    if (this.recognitionEngine !== null) {
      return;
    }
    const engine = await speechRecognizer.createEngine({
      language: 'zh-CN',
      online: 1,
      extraParams: {
        'recognizerMode': 'short',
        'locate': 'CN'
      }
    });
    engine.listLanguages({
      sessionId: `saig-asr-language-${Date.now()}`,
      extraParams: {
        online: 1
      }
    }).then((languages: Array<string>) => {
      hilog.info(
        ASR_DOMAIN,
        ASR_TAG,
        'languages=%{public}s',
        JSON.stringify(languages)
      );
    }).catch((error: Error) => {
      hilog.error(
        ASR_DOMAIN,
        ASR_TAG,
        'listLanguages failed: %{public}s',
        String(error)
      );
    });
    engine.setListener({
      onStart: (sessionId: string, eventMessage: string) => {
        hilog.info(
          ASR_DOMAIN,
          ASR_TAG,
          'onStart session=%{public}s message=%{public}s',
          sessionId,
          eventMessage
        );
        if (sessionId !== this.recognitionSessionId) {
          return;
        }
        this.startPending = false;
        this.recognitionStarted = true;
        this.callbacks.onStatus(
          this.finishRequested
            ? '正在结束录音并识别…'
            : '麦克风已就绪，请说话；松开发送'
        );
        if (this.finishRequested) {
          engine.finish(sessionId);
        } else {
          this.startAudioCapture(engine, sessionId).catch((error: Error) => {
            this.callbacks.onError(`麦克风启动失败：${this.describeError(error)}`);
            this.cancelListening();
          });
        }
      },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string) => {
        hilog.info(
          ASR_DOMAIN,
          ASR_TAG,
          'onEvent session=%{public}s code=%{public}d message=%{public}s',
          sessionId,
          eventCode,
          eventMessage
        );
        if (sessionId !== this.recognitionSessionId) {
          return;
        }
        if (eventCode === 1) {
          this.callbacks.onStatus('听到声音了，请继续说');
        } else if (eventCode === 3) {
          this.callbacks.onStatus('检测到停顿，正在识别…');
        }
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
        hilog.info(
          ASR_DOMAIN,
          ASR_TAG,
          'onResult session=%{public}s final=%{public}s length=%{public}d',
          sessionId,
          String(result.isFinal),
          result.result.length
        );
        if (sessionId !== this.recognitionSessionId || result.result.length === 0) {
          return;
        }
        this.finalText = result.result;
        this.callbacks.onPartialText(result.result);
      },
      onComplete: (sessionId: string, eventMessage: string) => {
        hilog.info(
          ASR_DOMAIN,
          ASR_TAG,
          'onComplete session=%{public}s message=%{public}s finalLength=%{public}d',
          sessionId,
          eventMessage,
          this.finalText.length
        );
        if (sessionId !== this.recognitionSessionId) {
          return;
        }
        this.completeRecognition();
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string) => {
        hilog.error(
          ASR_DOMAIN,
          ASR_TAG,
          'onError session=%{public}s code=%{public}d message=%{public}s',
          sessionId,
          errorCode,
          errorMessage
        );
        if (sessionId !== this.recognitionSessionId) {
          return;
        }
        this.resetRecognition();
        this.callbacks.onError(`语音识别失败（${errorCode}）：${errorMessage}`);
        this.releaseAudioFocus().catch((_error: Error) => {
        });
      }
    });
    this.recognitionEngine = engine;
  }

  private async ensureTtsEngine(): Promise<void> {
    if (this.ttsEngine !== null) {
      return;
    }
    if (this.languageMode === 'en') {
      await this.ensureEnglishVoiceInstalled();
    }
    const engine = await textToSpeech.createEngine({
      language: this.languageMode === 'en' ? 'en-US' : 'zh-CN',
      person: this.languageMode === 'en' ? this.englishVoicePerson : 13,
      online: 1,
      extraParams: {
        'style': 'interaction-broadcast',
        'locate': 'CN',
        'name': 'saig-city-agent',
        'isBackStage': false
      }
    });
    engine.setListener({
      onStart: (requestId: string, _response: textToSpeech.StartResponse) => {
        if (requestId !== this.activeTtsRequestId) {
          return;
        }
        this.speaking = true;
        this.callbacks.onSpeakingChange(true);
        this.callbacks.onStatus('正在播报短句');
      },
      onComplete: (requestId: string, response: textToSpeech.CompleteResponse) => {
        if (
          requestId !== this.activeTtsRequestId ||
          response.type !== 1
        ) {
          return;
        }
        this.activeTtsRequestId = '';
        this.speaking = false;
        this.callbacks.onSpeakingChange(false);
        this.callbacks.onStatus('播报完成');
        this.releaseAudioFocus().catch((_error: Error) => {
        });
      },
      onStop: (requestId: string, _response: textToSpeech.StopResponse) => {
        if (
          requestId !== this.activeTtsRequestId &&
          this.activeTtsRequestId.length > 0
        ) {
          return;
        }
        this.activeTtsRequestId = '';
        this.speaking = false;
        this.callbacks.onSpeakingChange(false);
        this.callbacks.onStatus('播报已停止');
        this.releaseAudioFocus().catch((_error: Error) => {
        });
      },
      onError: (requestId: string, errorCode: number, errorMessage: string) => {
        if (requestId !== this.activeTtsRequestId) {
          return;
        }
        this.activeTtsRequestId = '';
        this.speaking = false;
        this.callbacks.onSpeakingChange(false);
        this.callbacks.onError(`语音播报失败（${errorCode}）：${errorMessage}`);
        this.releaseAudioFocus().catch((_error: Error) => {
        });
      }
    });
    this.ttsEngine = engine;
  }

  private async ensureEnglishVoiceInstalled(): Promise<void> {
    try {
      const voices = await textToSpeech.listVoices({
        requestId: `saig-tts-voices-${Date.now()}`,
        online: 1,
        extraParams: {
          'locate': 'CN'
        }
      });
      hilog.info(
        TTS_DOMAIN,
        TTS_TAG,
        'voices=%{public}s',
        JSON.stringify(voices)
      );
      const englishVoices = voices.filter((voice: textToSpeech.VoiceInfo) =>
        voice.language.toLowerCase().startsWith('en'));
      if (englishVoices.length === 0) {
        throw new Error('English voice Laura is not available on this device');
      }
      const preferredVoice = englishVoices.find((voice: textToSpeech.VoiceInfo) =>
        voice.person === 8);
      const englishVoice = preferredVoice ?? englishVoices[0];
      this.englishVoicePerson = englishVoice.person;
      if (englishVoice.status === 'INSTALLED') {
        return;
      }
      if (englishVoice.status === 'EOM') {
        throw new Error('English voice Laura cannot be downloaded on this device');
      }
      this.callbacks.onStatus('Downloading the English voice…');
      await new Promise<void>((resolve, reject) => {
        let settled = false;
        const timeout = setTimeout(() => {
          if (!settled) {
            settled = true;
            reject(new Error('English voice download timed out'));
          }
        }, 45000);
        const finish = (error?: Error): void => {
          if (settled) {
            return;
          }
          settled = true;
          clearTimeout(timeout);
          if (error === undefined) {
            resolve();
          } else {
            reject(error);
          }
        };
        textToSpeech.downloadVoice({
          requestId: `saig-tts-download-${Date.now()}`,
          language: englishVoice.language,
          person: englishVoice.person,
          style: englishVoice.style
        }, (error: BusinessError, response: textToSpeech.DownloadResponse) => {
          if (error !== undefined && error !== null) {
            if (error.code === 1002300010) {
              finish();
            } else {
              finish(new Error(error.message));
            }
            return;
          }
          response.on('complete', (_voice: textToSpeech.VoiceInfo) => {
            finish();
          });
          response.on('cancel', (_message: string) => {
            finish(new Error('English voice download was cancelled'));
          });
          response.on('error', (downloadError: BusinessError) => {
            finish(new Error(downloadError.message));
          });
        });
      });
      this.callbacks.onStatus('English voice is ready');
    } catch (error) {
      throw new Error(
        `English voice setup failed: ${this.describeError(error)}`
      );
    }
  }

  private completeRecognition(): void {
    this.stopAudioCapture().catch((_error: Error) => {
    });
    const text = this.finalText.trim();
    this.resetRecognition();
    if (text.length === 0) {
      this.callbacks.onError('没有识别到语音内容');
      return;
    }
    this.callbacks.onStatus('语音识别完成');
    this.callbacks.onFinalText(text);
    this.releaseAudioFocus().catch((_error: Error) => {
    });
  }

  private resetRecognition(): void {
    this.stopAudioCapture().catch((_error: Error) => {
    });
    this.startPending = false;
    this.recognitionStarted = false;
    this.finishRequested = false;
    this.recognitionSessionId = '';
    this.finalText = '';
    this.pendingAudio = new Uint8Array(0);
    this.setListening(false);
  }

  private async startAudioCapture(
    engine: speechRecognizer.SpeechRecognitionEngine,
    sessionId: string
  ): Promise<void> {
    if (this.audioCapturer !== null || this.audioCaptureStarting) {
      return;
    }
    this.audioCaptureStarting = true;
    this.pendingAudio = new Uint8Array(0);
    try {
      const capturer = await audio.createAudioCapturer({
        streamInfo: {
          samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
          channels: audio.AudioChannel.CHANNEL_1,
          sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
          encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
        },
        capturerInfo: {
          source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
          capturerFlags: 0
        }
      });
      if (!this.listening || sessionId !== this.recognitionSessionId) {
        await capturer.release();
        return;
      }
      const listener = (data: ArrayBuffer): void => {
        this.forwardAudio(engine, sessionId, data);
      };
      capturer.on('readData', listener);
      this.audioCapturer = capturer;
      this.audioReadListener = listener;
      await capturer.start();
      hilog.info(
        ASR_DOMAIN,
        ASR_TAG,
        'AudioCapturer started session=%{public}s bufferSize=%{public}d',
        sessionId,
        capturer.getBufferSizeSync()
      );
    } catch (error) {
      hilog.error(
        ASR_DOMAIN,
        ASR_TAG,
        'AudioCapturer failed: %{public}s',
        this.describeError(error)
      );
      await this.stopAudioCapture();
      throw new Error(this.describeError(error));
    } finally {
      this.audioCaptureStarting = false;
    }
  }

  private forwardAudio(
    engine: speechRecognizer.SpeechRecognitionEngine,
    sessionId: string,
    data: ArrayBuffer
  ): void {
    if (
      !this.listening ||
      sessionId !== this.recognitionSessionId ||
      engine !== this.recognitionEngine
    ) {
      return;
    }
    const incoming = new Uint8Array(data);
    if (incoming.length === 0) {
      return;
    }
    const merged = new Uint8Array(this.pendingAudio.length + incoming.length);
    merged.set(this.pendingAudio, 0);
    merged.set(incoming, this.pendingAudio.length);
    let offset = 0;
    while (merged.length - offset >= 640) {
      const chunk = merged.slice(offset, offset + 640);
      try {
        engine.writeAudio(sessionId, chunk);
      } catch (error) {
        hilog.error(
          ASR_DOMAIN,
          ASR_TAG,
          'writeAudio failed: %{public}s',
          this.describeError(error)
        );
        this.cancelListening();
        return;
      }
      offset += 640;
    }
    this.pendingAudio = merged.slice(offset);
  }

  private async stopAudioCapture(): Promise<void> {
    const capturer = this.audioCapturer;
    const listener = this.audioReadListener;
    this.audioCapturer = null;
    this.audioReadListener = null;
    if (capturer === null) {
      return;
    }
    if (listener !== null) {
      try {
        capturer.off('readData', listener);
      } catch (_) {
      }
    }
    try {
      await capturer.stop();
    } catch (_) {
    }
    try {
      await capturer.release();
    } catch (_) {
    }
    hilog.info(ASR_DOMAIN, ASR_TAG, 'AudioCapturer stopped');
  }

  private setListening(value: boolean): void {
    if (this.listening === value) {
      return;
    }
    this.listening = value;
    this.callbacks.onListeningChange(value);
  }

  private async ensureAudioFocus(): Promise<void> {
    if (this.audioSession === null) {
      this.audioSession = audio.getAudioManager().getSessionManager();
      this.audioSession.on('audioSessionDeactivated', (_event: audio.AudioSessionDeactivatedEvent) => {
        this.handleAudioInterruption();
      });
    }
    if (!this.audioSessionActive) {
      await this.audioSession.activateAudioSession({
        concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_PAUSE_OTHERS
      });
      this.audioSessionActive = true;
    }
  }

  private async releaseAudioFocus(): Promise<void> {
    if (
      this.audioSession === null ||
      !this.audioSessionActive ||
      this.listening ||
      this.speaking
    ) {
      return;
    }
    try {
      await this.audioSession.deactivateAudioSession();
    } catch (_) {
    }
    this.audioSessionActive = false;
  }

  private handleAudioInterruption(): void {
    if (this.recognitionEngine !== null && this.listening) {
      this.cancelListening();
    }
    if (this.ttsEngine !== null && this.speaking) {
      this.stopSpeaking();
    }
    this.audioSessionActive = false;
    this.callbacks.onAudioInterrupted();
  }

  private describeError(error: Object): string {
    const businessError = error as BusinessError;
    if (businessError.code !== undefined && businessError.message !== undefined) {
      return `${businessError.code}: ${businessError.message}`;
    }
    return String(error);
  }
}
