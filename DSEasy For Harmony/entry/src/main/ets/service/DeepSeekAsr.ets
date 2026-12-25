import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, bundleManager } from '@kit.AbilityKit';
import { DeepSeekTts } from './DeepSeekTts';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Store } from './Store';
import { Constants } from '../common/Constants';

// 语音输入（ASR）：AudioCapturer 录 16k/48k PCM → 手工封 WAV → multipart 上传 DeepSeek /v1/tools/asr 换文字
// （结束才上传、拿到整段文字；系统 speechRecognizer 已弃用）。
class AsrConfig {
  rate: number = 48000;
  channels: number = 1;
  source: audio.SourceType = audio.SourceType.SOURCE_TYPE_MIC;

  constructor(rate: number, channels: number, source: audio.SourceType) {
    this.rate = rate;
    this.channels = channels;
    this.source = source;
  }

  samplingRate(): audio.AudioSamplingRate {
    if (this.rate === 16000) {
      return audio.AudioSamplingRate.SAMPLE_RATE_16000;
    }
    if (this.rate === 44100) {
      return audio.AudioSamplingRate.SAMPLE_RATE_44100;
    }
    return audio.AudioSamplingRate.SAMPLE_RATE_48000;
  }
}

export class DeepSeekAsr {
  private static capturer: audio.AudioCapturer | null = null;
  private static chunks: Uint8Array[] = [];
  private static totalBytes: number = 0;
  private static recording: boolean = false;
  private static token: number = 0;
  private static onDoneCb: (text: string) => void = () => {};
  private static onErrorCb: (msg: string) => void = () => {};
  private static onTranscribing: () => void = () => {};
  private static level: number = 0;
  private static activeUpload: http.HttpRequest | null = null;

  static get inputLevel(): number {
    return DeepSeekAsr.recording ? DeepSeekAsr.level : 0;
  }

  private static sampleRate: number = 48000;
  // 坑：实际采集声道数必须与 WAV 头一致，否则服务端按错误声道解释、识别会乱
  private static channels: number = 1;

  static get isActive(): boolean {
    return DeepSeekAsr.recording;
  }

  static async start(
    onDone: (text: string) => void,
    onError: (msg: string) => void,
    onTranscribing: () => void
  ): Promise<void> {
    DeepSeekAsr.token = DeepSeekAsr.token + 1;
    const myToken = DeepSeekAsr.token;
    DeepSeekAsr.chunks = [];
    DeepSeekAsr.totalBytes = 0;
    // 坑：录音前必须先停朗读，TTS 占着音频会话会让麦克风 start 报 6800301
    const waitForPlayback = AppStorage.get<boolean>('ttsSpeaking') === true;
    DeepSeekTts.stopSpeaking();
    try {
      const at = abilityAccessCtrl.createAtManager();
      const bundleInfo = await bundleManager.getBundleInfoForSelf(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const state = at.checkAccessTokenSync(bundleInfo.appInfo.accessTokenId, 'ohos.permission.MICROPHONE');
      console.info(`知星轨 ASR 权限实况 state=${state}（0=已授权）token=${bundleInfo.appInfo.accessTokenId}`);
    } catch (e) {
      console.info(`知星轨 ASR 权限查询失败 ${JSON.stringify(e)}`);
    }
    if (waitForPlayback) {
      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), 320);
      });
    }
    if (myToken !== DeepSeekAsr.token) {
      return;
    }
    DeepSeekAsr.level = 0;
    DeepSeekAsr.onTranscribing = onTranscribing;
    DeepSeekAsr.onDoneCb = onDone;
    DeepSeekAsr.onErrorCb = onError;
    try {
      // 坑：16k 采集在部分机型 start 直接报 6800301，故按 48k→16k→48k 立体声→语音识别源 依次尝试
      const configs: AsrConfig[] = [
        new AsrConfig(48000, 1, audio.SourceType.SOURCE_TYPE_MIC),
        new AsrConfig(16000, 1, audio.SourceType.SOURCE_TYPE_MIC),
        new AsrConfig(48000, 2, audio.SourceType.SOURCE_TYPE_MIC),
        new AsrConfig(48000, 1, audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION)
      ];
      let cap: audio.AudioCapturer | null = null;
      let usedRate = 0;
      for (const cfg of configs) {
        if (myToken !== DeepSeekAsr.token) {
          return;
        }
        const c = await DeepSeekAsr.tryCreate(cfg);
        if (c === null) {
          continue;
        }
        if (myToken !== DeepSeekAsr.token) {
          await c.release();
          return;
        }
        try {
          await c.start();
          if (myToken !== DeepSeekAsr.token) {
            await c.release();
            return;
          }
          cap = c;
          usedRate = cfg.rate;
          DeepSeekAsr.channels = cfg.channels;
          console.info(`知星轨 ASR 使用配置 rate=${cfg.rate} ch=${cfg.channels} src=${cfg.source}`);
          break;
        } catch (e) {
          const err = e as BusinessError;
          console.info(`知星轨 ASR start 失败 rate=${cfg.rate} ch=${cfg.channels} src=${cfg.source} code=${err.code}`);
          try {
            await c.release();
          } catch (e2) {
          }
        }
      }
      if (cap === null) {
        if (myToken !== DeepSeekAsr.token) {
          return;
        }
        DeepSeekAsr.recording = false;
        let muteInfo = '';
        try {
          const mgr = audio.getAudioManager();
          const muted = await mgr.isMicrophoneMute();
          muteInfo = muted ? '；系统麦克风当前处于静音状态' : '';
        } catch (e) {
          muteInfo = '';
        }
        onError(`录音启动失败：系统拒绝了麦克风${muteInfo}。请检查系统设置里的麦克风开关，或断开正在占用的蓝牙耳机后重试`);
        return;
      }
      if (myToken !== DeepSeekAsr.token) {
        await cap.release();
        return;
      }
      DeepSeekAsr.capturer = cap;
      DeepSeekAsr.sampleRate = usedRate;
      DeepSeekAsr.recording = true;
      console.info(`知星轨 ASR 录音开始 ${usedRate}Hz/1/16bit`);
      void DeepSeekAsr.readLoop(cap, myToken);
    } catch (e) {
      if (myToken !== DeepSeekAsr.token) {
        return;
      }
      const err = e as BusinessError;
      console.info(`知星轨 ASR 录音启动失败 code=${err.code} msg=${err.message}`);
      DeepSeekAsr.recording = false;
      const leak = DeepSeekAsr.capturer;
      DeepSeekAsr.capturer = null;
      if (leak !== null) {
        try {
          await leak.release();
        } catch (e2) {
        }
      }
      onError(`录音启动失败(${err.code})：${err.message}`);
    }
  }

  private static async tryCreate(cfg: AsrConfig): Promise<audio.AudioCapturer | null> {
    let c: audio.AudioCapturer | null = null;
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: cfg.samplingRate(),
        channels: cfg.channels === 2 ? audio.AudioChannel.CHANNEL_2 : audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: cfg.source,
        capturerFlags: 0
      };
      const options: audio.AudioCapturerOptions = {
        streamInfo: streamInfo,
        capturerInfo: capturerInfo
      };
      c = await audio.createAudioCapturer(options);
      return c;
    } catch (e) {
      const err = e as BusinessError;
      console.info(`知星轨 ASR 创建 capturer 失败 rate=${cfg.rate} code=${err.code}`);
      if (c !== null) {
        try {
          await c.release();
        } catch (e2) {
        }
      }
      return null;
    }
  }

  private static async readLoop(c: audio.AudioCapturer, myToken: number): Promise<void> {
    const maxBytes = 8 * 1024 * 1024;
    const startedAt = Date.now();
    while (myToken === DeepSeekAsr.token && DeepSeekAsr.recording) {
      try {
        const buf = await c.read(Math.max(3200, Math.round(DeepSeekAsr.sampleRate / 10)), true);
        if (myToken !== DeepSeekAsr.token || !DeepSeekAsr.recording) {
          return;
        }
        if (buf === undefined || buf === null || buf.byteLength === 0) {
          break;
        }
        DeepSeekAsr.chunks.push(new Uint8Array(buf.slice(0)));
        DeepSeekAsr.totalBytes += buf.byteLength;
        const pcm = new Int16Array(buf);
        let peak = 0;
        for (let i = 0; i < pcm.length; i++) {
          const v = pcm[i] < 0 ? -pcm[i] : pcm[i];
          if (v > peak) {
            peak = v;
          }
        }
        // 复用采集峰值。用户控制停止时机，停顿不触发转写或发送。
        const amplitude = Math.sqrt(Math.max(0, peak - 240) / 14000);
        DeepSeekAsr.level = Math.min(1, Math.max(amplitude, DeepSeekAsr.level * 0.62));
        if (Date.now() - startedAt > 60000) {
          console.info('知星轨 ASR 录音超过 60 秒，自动结束');
          void DeepSeekAsr.finish();
          break;
        }
        if (DeepSeekAsr.totalBytes >= maxBytes) {
          console.info('知星轨 ASR 录音达到 8MB 上限，自动结束');
          void DeepSeekAsr.finish();
          break;
        }
      } catch (e) {
        break;
      }
    }
    if (myToken === DeepSeekAsr.token && DeepSeekAsr.recording) {
      const report = DeepSeekAsr.onErrorCb;
      void DeepSeekAsr.cancel();
      report('录音中断，请重试');
    }
  }

  static async finish(): Promise<void> {
    if (!DeepSeekAsr.recording) {
      return;
    }
    DeepSeekAsr.recording = false;
    const myToken = DeepSeekAsr.token;
    DeepSeekAsr.onTranscribing();
    const c = DeepSeekAsr.capturer;
    DeepSeekAsr.capturer = null;
    if (c !== null) {
      try {
        await c.stop();
      } catch (e) {
      }
      try {
        await c.release();
      } catch (e) {
      }
    }
    if (myToken !== DeepSeekAsr.token) {
      return;
    }
    const bytes = DeepSeekAsr.totalBytes;
    console.info(`知星轨 ASR 录音结束 字节=${bytes}`);
    if (bytes < 3200) {
      DeepSeekAsr.onErrorCb('说话时间太短，没录到有效声音');
      return;
    }
    const wav = DeepSeekAsr.buildWav();
    DeepSeekAsr.chunks = [];
    const text = await DeepSeekAsr.upload(wav);
    // 坑：停止/取消用 token 判断，旧会话的回调不许改新状态
    if (myToken !== DeepSeekAsr.token) {
      return;
    }
    if (text === null) {
      DeepSeekAsr.onErrorCb('语音识别失败：服务未返回文字（检查网络或 API Key）');
      return;
    }
    console.info(`知星轨 ASR 识别结果 长度=${text.length}`);
    DeepSeekAsr.onDoneCb(text);
  }

  static async cancel(): Promise<void> {
    DeepSeekAsr.token++;
    const upload = DeepSeekAsr.activeUpload;
    DeepSeekAsr.activeUpload = null;
    if (upload !== null) {
      upload.destroy();
    }
    DeepSeekAsr.onDoneCb = () => {};
    DeepSeekAsr.onErrorCb = () => {};
    DeepSeekAsr.onTranscribing = () => {};
    DeepSeekAsr.recording = false;
    const c = DeepSeekAsr.capturer;
    DeepSeekAsr.capturer = null;
    DeepSeekAsr.chunks = [];
    DeepSeekAsr.totalBytes = 0;
    if (c !== null) {
      try {
        await c.stop();
      } catch (e) {
      }
      try {
        await c.release();
      } catch (e) {
      }
    }
  }

  private static buildWav(): ArrayBuffer {
    const dataLen = DeepSeekAsr.totalBytes;
    const out = new Uint8Array(44 + dataLen);
    const view = new DataView(out.buffer);
    const writeStr = (offset: number, s: string): void => {
      for (let i = 0; i < s.length; i++) {
        out[offset + i] = s.charCodeAt(i);
      }
    };
    writeStr(0, 'RIFF');
    view.setUint32(4, 36 + dataLen, true);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    const ch = DeepSeekAsr.channels;
    view.setUint16(22, ch, true);
    view.setUint32(24, DeepSeekAsr.sampleRate, true);
    view.setUint32(28, DeepSeekAsr.sampleRate * ch * 2, true);
    view.setUint16(32, ch * 2, true);
    view.setUint16(34, 16, true);
    writeStr(36, 'data');
    view.setUint32(40, dataLen, true);
    let offset = 44;
    for (const ch of DeepSeekAsr.chunks) {
      out.set(ch, offset);
      offset += ch.byteLength;
    }
    return out.buffer as ArrayBuffer;
  }

  private static async upload(wav: ArrayBuffer): Promise<string | null> {
    const key = Store.apiKey;
    if (key.length === 0) {
      return null;
    }
    const boundary = `----DSeasyAsr${Date.now()}`;
    const head = DeepSeekAsr.ascii(
      `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="file"; filename="recording.wav"\r\n` +
      `Content-Type: audio/wav\r\n\r\n`);
    const tail = DeepSeekAsr.ascii(`\r\n--${boundary}--\r\n`);
    const body = new Uint8Array(head.length + wav.byteLength + tail.length);
    body.set(head, 0);
    body.set(new Uint8Array(wav), head.length);
    body.set(tail, head.length + wav.byteLength);

    const req = http.createHttp();
    DeepSeekAsr.activeUpload = req;
    try {
      const resp = await req.request(`${Store.apiBase}${Constants.ASR}`, {
        method: http.RequestMethod.POST,
        header: {
          'Authorization': `Bearer ${key}`,
          'content-type': `multipart/form-data; boundary=${boundary}`
        },
        extraData: body.buffer as ArrayBuffer,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 120000
      });
      const text = typeof resp.result === 'string' ? resp.result as string : '';
      if (resp.responseCode !== 200) {
        console.info(`知星轨 ASR 上传失败 code=${resp.responseCode} body=${text.slice(0, 200)}`);
        return null;
      }
      const parsed = JSON.parse(text) as Record<string, Object>;
      const value = parsed['text'];
      return typeof value === 'string' ? value as string : null;
    } catch (e) {
      console.info(`知星轨 ASR 上传异常 ${JSON.stringify(e)}`);
      return null;
    } finally {
      if (DeepSeekAsr.activeUpload === req) {
        DeepSeekAsr.activeUpload = null;
        req.destroy();
      }
    }
  }

  private static ascii(s: string): Uint8Array {
    const out = new Uint8Array(s.length);
    for (let i = 0; i < s.length; i++) {
      out[i] = s.charCodeAt(i) & 0xFF;
    }
    return out;
  }
}
