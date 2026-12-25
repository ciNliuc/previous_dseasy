import { http } from '@kit.NetworkKit';
import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Store } from './Store';
import { Constants } from '../common/Constants';

// 朗读（TTS）：POST DeepSeek /v1/tools/tts 合成语音（音色 stella/tide），AudioRenderer 播放 PCM。
export class DeepSeekTts {
  // 坑：TTS 返回裸 PCM（24kHz 单声道 16bit），必须 AudioRenderer 直接喂字节，不能当 mp3 播
  private static readonly SAMPLE_RATE: number = 24000;
  private static renderer: audio.AudioRenderer | null = null;
  private static token: number = 0;

  static currentVoiceId(): string {
    return Store.ttsPerson === 1 ? 'tide' : 'stella';
  }

  static voiceLabel(index: number): string {
    return index === 1 ? '暗潮（男声）' : '海星（女声）';
  }

  private static async synthesize(text: string, voiceId: string): Promise<ArrayBuffer | null> {
    const key = Store.apiKey;
    if (key.length === 0) {
      return null;
    }
    const body = JSON.stringify({
      'text': text,
      'voice_id': voiceId,
      'format': 'pcm',
      'filter_markdown': true
    });
    const req = http.createHttp();
    try {
      const resp = await req.request(`${Store.apiBase}${Constants.TTS}`, {
        method: http.RequestMethod.POST,
        header: {
          'Authorization': `Bearer ${key}`,
          'Content-Type': 'application/json'
        },
        extraData: body,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 120000
      });
      if (resp.responseCode !== 200) {
        const errText = typeof resp.result === 'string' ? resp.result as string : '';
        console.info(`知星轨 TTS 失败 code=${resp.responseCode} body=${errText.slice(0, 160)}`);
        return null;
      }
      const buf = resp.result as ArrayBuffer;
      console.info(`知星轨 TTS 合成长度=${buf !== undefined && buf !== null ? buf.byteLength : 0} 字节`);
      return buf;
    } catch (e) {
      const err = e as BusinessError;
      console.info(`知星轨 TTS 请求异常 code=${err.code} msg=${err.message}`);
      return null;
    } finally {
      req.destroy();
    }
  }

  private static async createRenderer(): Promise<audio.AudioRenderer | null> {
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_24000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const rendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };
      const options: audio.AudioRendererOptions = {
        streamInfo: streamInfo,
        rendererInfo: rendererInfo
      };
      return await audio.createAudioRenderer(options);
    } catch (e) {
      console.info(`知星轨 TTS 创建播放器失败 ${JSON.stringify(e)}`);
      return null;
    }
  }

  static async speak(text: string, onDone: () => void, onError: (msg: string) => void): Promise<void> {
    const clean = text.trim();
    if (clean.length === 0) {
      onError('没有可朗读的内容');
      return;
    }
    if (Store.apiKey.length === 0) {
      onError('请先在接口设置中填入 DeepSeek API Key');
      return;
    }
    // 坑：播放器独占，开新朗读前必须先 stop 旧的，否则两个声音叠着
    DeepSeekTts.stopSpeaking();
    DeepSeekTts.token = DeepSeekTts.token + 1;
    const myToken = DeepSeekTts.token;
    AppStorage.setOrCreate('ttsSpeaking', true);

    const pcm = await DeepSeekTts.synthesize(clean, DeepSeekTts.currentVoiceId());
    if (myToken !== DeepSeekTts.token) {
      return;
    }
    if (pcm === null) {
      AppStorage.setOrCreate('ttsSpeaking', false);
      onError('朗读失败：语音服务没有返回音频（请检查 API Key、网络或额度）');
      return;
    }
    if (pcm.byteLength === 0) {
      AppStorage.setOrCreate('ttsSpeaking', false);
      onError('朗读失败：返回的音频为空');
      return;
    }

    const renderer = await DeepSeekTts.createRenderer();
    if (renderer === null) {
      AppStorage.setOrCreate('ttsSpeaking', false);
      onError('朗读失败：无法创建音频播放器');
      return;
    }
    if (myToken !== DeepSeekTts.token) {
      await renderer.release();
      return;
    }
    DeepSeekTts.renderer = renderer;

    try {
      await renderer.start();
      const chunkBytes = 65536;
      let offset = 0;
      while (offset < pcm.byteLength) {
        if (myToken !== DeepSeekTts.token) {
          break;
        }
        const end = Math.min(offset + chunkBytes, pcm.byteLength);
        const slice = pcm.slice(offset, end);
        await renderer.write(slice);
        offset = end;
      }
      if (myToken === DeepSeekTts.token) {
        // drain：等声音真正播完再释放，否则最后半句会被切掉
        await renderer.drain();
      }
    } catch (e) {
      console.info(`知星轨 TTS 播放异常 ${JSON.stringify(e)}`);
      if (myToken === DeepSeekTts.token) {
        AppStorage.setOrCreate('ttsSpeaking', false);
        onError('朗读播放失败');
      }
    } finally {
      try {
        await renderer.stop();
      } catch (e) {
      }
      try {
        await renderer.release();
      } catch (e) {
      }
      if (DeepSeekTts.renderer === renderer) {
        DeepSeekTts.renderer = null;
      }
    }
    if (myToken === DeepSeekTts.token) {
      AppStorage.setOrCreate('ttsSpeaking', false);
      onDone();
    }
  }

  static stopSpeaking(): void {
    DeepSeekTts.token = DeepSeekTts.token + 1;
    const r = DeepSeekTts.renderer;
    DeepSeekTts.renderer = null;
    AppStorage.setOrCreate('ttsSpeaking', false);
    if (r !== null) {
      r.stop().then(() => r.release()).catch((e: BusinessError) => {
        console.info(`知星轨 TTS 停止失败 ${e.message}`);
      });
    }
  }
}
