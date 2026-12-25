import { speechRecognizer, textToSpeech } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { Store } from './Store';
import { DeepSeekTts } from './DeepSeekTts';
import { DeepSeekAsr } from './DeepSeekAsr';

// ---------- 分区一：对外类型与文件说明 ----------

// 坑：isLast=true 才是最终结果，界面要整体替换而不是追加（前面的临时稿会被修正）
export type AsrCallback = (text: string, isLast: boolean) => void;

// 语音服务门面：ASR 与 TTS 的统一入口，真正实现分别在 DeepSeekAsr / DeepSeekTts（系统 CoreSpeechKit 已弃用）。
// 坑：任何结束路径都必须 dispose 否则麦克风一直被占；先 dispose 再通知页面；shutdown 一律 try 吞异常。
export class SpeechService {
  private static asrEngine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private static asrSessionId: string = '';
  private static asrGotStart: boolean = false;
  private static asrGotResult: boolean = false;
  private static ttsEngine: textToSpeech.TextToSpeechEngine | null = null;
  private static ttsRequestId: string = '';
  private static ttsBusyTimer: number = -1;

  // ---------- 分区二：语音识别（ASR：说话 → 文字） ----------

  static async requestMicPermission(context: common.UIAbilityContext): Promise<boolean> {
    const atManager = abilityAccessCtrl.createAtManager();
    const permissions: Permissions[] = ['ohos.permission.MICROPHONE'];
    try {
      const result = await atManager.requestPermissionsFromUser(context, permissions);
      return result.authResults.every((v: number) => v === 0);
    } catch (e) {
      console.error(`知星轨 麦克风权限申请失败: ${JSON.stringify(e)}`);
      return false;
    }
  }

  private static listenGeneration: number = 0;

  static get inputLevel(): number {
    return DeepSeekAsr.inputLevel;
  }

  static get isListening(): boolean {
    return DeepSeekAsr.isActive;
  }

  private static get isSystemListening(): boolean {
    return SpeechService.asrEngine !== null;
  }

  static async startListening(
    context: common.UIAbilityContext,
    onResult: AsrCallback,
    onError: (msg: string) => void,
    onTranscribing: () => void
  ): Promise<void> {
    const generation = ++SpeechService.listenGeneration;
    const granted = await SpeechService.requestMicPermission(context);
    if (generation !== SpeechService.listenGeneration) {
      return;
    }
    if (!granted) {
      onError('没有麦克风权限。请到「设置 → 应用和元服务 → DSeasy → 权限」里打开麦克风');
      return;
    }
    await DeepSeekAsr.start((text: string) => {
      onResult(text, true);
    }, (msg: string) => {
      onError(msg);
    }, onTranscribing);
  }

  static finishListening(): void {
    try {
      void DeepSeekAsr.finish();
    } catch (e) {
      console.warn(`知星轨 finishListening warn: ${e}`);
    }
  }

  static cancelListening(): void {
    SpeechService.listenGeneration++;
    void DeepSeekAsr.cancel();
  }

  private static disposeAsr(): void {
    try {
      SpeechService.asrEngine?.shutdown();
    } catch (e) {
      console.warn(`知星轨 asr shutdown warn: ${e}`);
    }
    SpeechService.asrEngine = null;
  }

  // ---------- 分区三：文本转语音（TTS：文字 → 朗读） ----------

  static get isSpeaking(): boolean {
    return SpeechService.ttsEngine !== null;
  }

  static async speak(text: string, onDone: () => void, onError: (msg: string) => void): Promise<void> {
    return DeepSeekTts.speak(text, onDone, onError);
  }

  /** 旧的系统 TTS 实现（已停用，保留作对照） */
  private static async speakSystemTts(text: string, onDone: () => void, onError: (msg: string) => void): Promise<void> {
    SpeechService.stopSpeaking();
    const requestId = `tts_${Date.now()}`;
    SpeechService.ttsRequestId = requestId;
    try {
      const engine = await textToSpeech.createEngine({
        language: 'zh-CN', person: Store.ttsPerson, online: 1
      });
      if (requestId !== SpeechService.ttsRequestId) {
        try {
          engine.shutdown();
        } catch (e) {
          console.warn(`知星轨 stale tts shutdown warn: ${e}`);
        }
        return;
      }
      SpeechService.ttsEngine = engine;
      console.info(`知星轨 TTS 引擎已创建，准备朗读 ${text.length} 字 request=${requestId}`);
      const listener: textToSpeech.SpeakListener = {
        onStart: () => {},
        onComplete: (completedId: string, response: textToSpeech.CompleteResponse) => {
          console.info(`知星轨 TTS 完成回调 request=${completedId} type=${response.type}`);
          if (completedId !== SpeechService.ttsRequestId) {
            return;
          }
          if (response.type === 0) {
            SpeechService.watchTtsPlayback(engine, completedId, onDone, onError);
            return;
          }
          if (response.type !== 1 || !SpeechService.endTts(completedId)) {
            return;
          }
          console.info(`知星轨 TTS 播报完成，释放引擎 request=${completedId} source=callback`);
          onDone();
        },
        onStop: (stoppedId: string) => {
          if (!SpeechService.endTts(stoppedId)) {
            return;
          }
          AppStorage.setOrCreate('ttsSpeaking', false);
          onDone();
        },
        onError: (failedId: string, errorCode: number, errorMessage: string) => {
          if (!SpeechService.endTts(failedId)) {
            return;
          }
          onError(`朗读失败(${errorCode})：${errorMessage}`);
        }
      };
      engine.setListener(listener);
      AppStorage.setOrCreate('ttsSpeaking', true);
      const extraParams: Record<string, Object> = { 'playType': 1, 'queueMode': 0 };
      engine.speak(text, { requestId: requestId, extraParams: extraParams });
    } catch (e) {
      if (!SpeechService.endTts(requestId)) {
        return;
      }
      onError(`朗读引擎启动失败: ${JSON.stringify(e)}`);
    }
  }

  private static clearTtsBusyTimer(): void {
    if (SpeechService.ttsBusyTimer >= 0) {
      clearInterval(SpeechService.ttsBusyTimer);
      SpeechService.ttsBusyTimer = -1;
    }
  }

  private static endTts(requestId: string): boolean {
    if (requestId.length === 0 || requestId !== SpeechService.ttsRequestId) {
      return false;
    }
    SpeechService.clearTtsBusyTimer();
    SpeechService.ttsRequestId = '';
    SpeechService.disposeTts();
    AppStorage.setOrCreate('ttsSpeaking', false);
    return true;
  }

  private static watchTtsPlayback(
    engine: textToSpeech.TextToSpeechEngine,
    requestId: string,
    onDone: () => void,
    onError: (msg: string) => void
  ): void {
    SpeechService.clearTtsBusyTimer();
    let idleTicks = 0;
    SpeechService.ttsBusyTimer = setInterval(() => {
      if (requestId !== SpeechService.ttsRequestId) {
        SpeechService.clearTtsBusyTimer();
        return;
      }
      try {
        if (engine.isBusy()) {
          idleTicks = 0;
          return;
        }
        idleTicks++;
        if (idleTicks < 2 || !SpeechService.endTts(requestId)) {
          return;
        }
        console.info(`知星轨 TTS 播报完成，释放引擎 request=${requestId} source=isBusy`);
        onDone();
      } catch (e) {
        if (!SpeechService.endTts(requestId)) {
          return;
        }
        onError(`朗读状态检查失败: ${JSON.stringify(e)}`);
      }
    }, 300);
  }

  static stopSpeaking(): void {
    DeepSeekTts.stopSpeaking();
    return;
  }

  private static stopSystemTts(): void {
    SpeechService.clearTtsBusyTimer();
    SpeechService.ttsRequestId = '';
    try {
      SpeechService.ttsEngine?.stop();
    } catch (e) {
      console.warn(`知星轨 tts stop warn: ${e}`);
    }
    SpeechService.disposeTts();
    AppStorage.setOrCreate('ttsSpeaking', false);
  }

  private static disposeTts(): void {
    try {
      SpeechService.ttsEngine?.shutdown();
    } catch (e) {
      console.warn(`知星轨 tts shutdown warn: ${e}`);
    }
    SpeechService.ttsEngine = null;
  }

  static async listVoices(): Promise<textToSpeech.VoiceInfo[]> {
    let engine: textToSpeech.TextToSpeechEngine | null = null;
    try {
      engine = await textToSpeech.createEngine({ language: 'zh-CN', person: 0, online: 1 });
      const query: textToSpeech.VoiceQuery = { requestId: `vq_${Date.now()}`, online: 1 };
      const voices = await engine.listVoices(query);
      return voices.filter((v: textToSpeech.VoiceInfo) => v.language.indexOf('zh') >= 0);
    } finally {
      try {
        engine?.shutdown();
      } catch (e) {
        console.warn(`知星轨 listVoices shutdown warn: ${e}`);
      }
    }
  }
}
