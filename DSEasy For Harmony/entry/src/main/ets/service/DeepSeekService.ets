import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { Constants } from '../common/Constants';
import { Store } from './Store';
import { SearchSource } from '../model/Models';

// 对话服务（流式）：OpenAI 兼容 /chat/completions 与 Messages API 的 SSE 收发、解析、取消
// （每个实例一条流，可并发；支持深度思考、服务端搜索事件、服务端标题与用量回传）。

// ---------- 分区一：SSE 报文长什么样（数据结构） ----------

interface SseDelta {
  content?: string;
  reasoning_content?: string;
}

interface SseChoice {
  delta?: SseDelta;
  finish_reason?: string;
}

interface SseUsage {
  prompt_tokens?: number;
  completion_tokens?: number;
  prompt_cache_hit_tokens?: number;
  prompt_cache_miss_tokens?: number;
}

interface SseChunk {
  choices?: SseChoice[];
  /** 只有请求里带 stream_options.include_usage 时，最后一个 chunk 才会带用量 */
  usage?: SseUsage;
}

// ---------- 分区二：对外暴露的类型（留给页面层插的"插座"） ----------

export type StreamCallback = (content: string, reasoning: string) => void;

export interface ImageUrl {
  url: string;
}

export interface Base64ImageSource {
  type: string;
  media_type: string;
  data: string;
}

export interface FileImageSource {
  type: string;
  file_id: string;
}

export interface ContentPart {
  type: string;
  text?: string;
  image_url?: ImageUrl;
  source?: Base64ImageSource | FileImageSource;
}

export class ThinkingParam {
  type: string = 'enabled';
  constructor(on: boolean) {
    this.type = on ? 'enabled' : 'disabled';
  }
}

export class SearchProgress {
  sources: SearchSource[] = [];
  queries: string[] = [];
  browsedPages: number = 0;
  browseTried: boolean = false;
  status: string = '';
}

export type SearchProgressCallback = (progress: SearchProgress) => void;

class ServerToolSpec {
  type: string;
  name: string;
  constructor(name: string) {
    this.type = name;
    this.name = name;
  }
}

class SafetyCheckParam {
  level: string = 'high';
}

class TitleParam {
  enabled: boolean = true;
}

export interface ApiMessage {
  role: string;
  content: string | ContentPart[];
}

// ---------- 分区三：服务主体 ----------

export class DeepSeekService {
  // 坑：多字节 UTF-8 可能横跨两个 chunk，必须 { stream: true } 增量解码，
  // 残余字节先攒进 buffer、凑到换行才解析，否则中文乱码/随机丢字
  private buffer: string = '';
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  private activeReq: http.HttpRequest | null = null;
  private aborted: boolean = false;
  // 引用角标只展示给用户：citations_delta 不直接落到正文，等当前 text 块结束时插到块尾。
  private textBlockIndex: number = -1;
  private pendingCiteNumbers: number[] = [];
  private pendingTextTail: string = '';

  isBusy(): boolean {
    return this.activeReq !== null;
  }

  cancel(): void {
    this.aborted = true;
    const req = this.activeReq;
    this.activeReq = null;
    if (req !== null) {
      try {
        req.destroy();
      } catch (e) {
        console.warn(`知星轨 cancel destroy warn: ${e}`);
      }
    }
  }

  static async describeImages(urls: string[], question: string): Promise<string> {
    if (Store.apiKey.length === 0) {
      return '';
    }
    const parts: ContentPart[] = [];
    for (const u of urls) {
      parts.push({ type: 'image_url', image_url: { url: u } });
    }
    parts.push({
      type: 'text',
      text: question.length > 0
        ? `请客观、具体地描述这张图片里能看到的全部信息（文字、图表、界面元素、数字都要写清楚），供后续分析使用。用户的问题是：${question}`
        : '请客观、具体地描述这张图片里能看到的全部信息（文字、图表、界面元素、数字都要写清楚）。'
    });
    parts.pop();
    parts.push({
      type: 'text',
      text: (question.length > 0
        ? `请做两件事：① **逐字转写**图片里所有可见文字（品牌名、缩写、百分比、编号、按钮文字都要原样写出，` +
          `看不清的写成"疑似 X"），再描述图表/界面结构；② 结合用户的问题「${question}」，给出 4 个最可能追问的**简短**中文短语。`
        : '请做两件事：① **逐字转写**图片里所有可见文字（品牌名、缩写、百分比、编号、按钮文字都要原样写出，' +
          '看不清的写成"疑似 X"），再描述图表/界面结构；② 给出 4 个最可能追问的**简短**中文短语。') +
        '【转写优先级最高】宁可多写也别漏：像 "A%"、"K8s"、"HMS" 这种缩写必须原样保留，不要改写成中文解释。' +
        '追问短语的硬性要求：每条不超过 8 个字、动词开头、像按钮一样简短' +
        '（例如：解释一下 / 这是什么 / 分析一下 / 怎么办 / 有什么问题 / 帮我总结）。' +
        '输出格式（严格遵守）：先写描述，然后单独一行写 "SUGGEST:"，再写四个短语用 | 分隔。'
    });
    const req = http.createHttp();
    try {
      const res = await req.request(`${Store.apiBase}${Constants.CHAT_COMPLETIONS}`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${Store.apiKey}`
        },
        extraData: JSON.stringify({
          model: Constants.MODEL_MAIN,
          messages: [{ role: 'user', content: parts }] as ApiMessage[],
          stream: false
        }),
        connectTimeout: 15000,
        readTimeout: 60000,
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode !== 200) {
        console.warn(`知星轨 看图失败 code=${res.responseCode}`);
        return '';
      }
      const body = JSON.parse(res.result as string) as Record<string, Object>;
      const choices = body['choices'] as Array<Record<string, Object>>;
      if (choices === undefined || choices.length === 0) {
        return '';
      }
      const msg = choices[0]['message'] as Record<string, Object>;
      const txt = msg['content'] as string;
      return txt !== undefined && txt !== null ? txt : '';
    } catch (e) {
      console.warn(`知星轨 看图异常: ${JSON.stringify(e)}`);
      return '';
    } finally {
      req.destroy();
    }
  }

  static async suggestTopics(context: string): Promise<string[]> {
    if (Store.apiKey.length === 0) {
      return [];
    }
    const req = http.createHttp();
    try {
      const res = await req.request(`${Store.apiBase}${Constants.CHAT_COMPLETIONS}`, {
        method: http.RequestMethod.POST,
        header: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${Store.apiKey}`
        },
        extraData: JSON.stringify({
          model: Constants.MODEL_MAIN,
          messages: [
            {
              role: 'user',
              content: `下面是一张图片的内容描述。请给出 4 个用户看完后最可能追问的**简短**中文短语，` +
                `每条不超过 8 个字、动词开头、像按钮（如：解释一下 / 这是什么 / 分析预测 / 怎么办）。` +
                `只输出这 4 条，用 | 分隔，不要解释。\n\n${context}`
            }
          ] as ApiMessage[],
          stream: false
        }),
        connectTimeout: 10000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode !== 200) {
        return [];
      }
      const body = JSON.parse(res.result as string) as Record<string, Object>;
      const choices = body['choices'] as Array<Record<string, Object>>;
      if (choices === undefined || choices.length === 0) {
        return [];
      }
      const msg = choices[0]['message'] as Record<string, Object>;
      const txt = (msg['content'] as string) ?? '';
      return txt.split('|').map((x: string) => x.trim())
        .filter((x: string) => x.length > 0 && x.length <= 14)
        .slice(0, 4);
    } catch (e) {
      console.warn(`知星轨 生成推荐失败: ${JSON.stringify(e)}`);
      return [];
    } finally {
      req.destroy();
    }
  }

  chatStream(
    history: ApiMessage[],
    model: string,
    onDelta: StreamCallback,
    onDone: () => void,
    onError: (msg: string) => void,
    thinking: boolean = true,
    wantTitle: boolean = false
  ): void {
    const key = Store.apiKey;
    if (key.length === 0) {
      onError('请先在接口设置中填入 DeepSeek API Key');
      return;
    }

    this.buffer = '';
    this.aborted = false;
    this.usageHit = 0;
    this.usageMiss = 0;
    this.usageOut = 0;
    const req = http.createHttp();
    this.activeReq = req;
    const url = `${Store.apiBase}${Constants.CHAT_COMPLETIONS}`;
    const bodyObj: Record<string, Object> = {
      'model': model,
      'messages': history,
      'stream': true,
      'thinking': new ThinkingParam(thinking),
      'stream_options': { 'include_usage': true } as Record<string, Object>
    };
    if (thinking) {
      bodyObj['reasoning_effort'] = 'high';
    }
    const body = JSON.stringify(bodyObj);

    req.on('dataReceive', (data: ArrayBuffer) => {
      if (this.aborted) {
        return;
      }
      this.buffer += this.decoder.decodeToString(new Uint8Array(data), { stream: true });
      this.consumeBuffer(onDelta);
    });
    req.on('dataEnd', () => {
      if (this.activeReq === req) {
        this.activeReq = null;
      }
      if (this.aborted) {
        req.destroy();
        return;
      }
      this.consumeBuffer(onDelta);
      req.destroy();
      onDone();
    });

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: {
        'Content-Type': 'application/json',
        'Authorization': `Bearer ${key}`
      },
      extraData: body,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 30000,
      readTimeout: 300000
    };

    req.requestInStream(url, options).then((code: number) => {
      console.info(`知星轨 请求返回 code=${code} 模型=${model} 历史条数=${history.length} 体长=${body.length}`);
      if (code !== 200) {
        if (this.activeReq === req) {
          this.activeReq = null;
        }
        req.destroy();
        if (!this.aborted) {
          onError(`DeepSeek 接口返回 ${code}，请检查 API Key 与额度`);
        }
      }
    }).catch((err: BusinessError) => {
      if (this.activeReq === req) {
        this.activeReq = null;
      }
      req.destroy();
      if (!this.aborted) {
        onError(`请求发起失败: ${err.message}`);
      }
    });
  }

  static readonly FILES_EXPIRED: string = 'FILES_EXPIRED';
  private messagesStop: boolean = false;
  private messagesStopReason: string = '';
  private messagesError: string = '';
  messagesTitle: string = '';
  usageHit: number = 0;
  usageMiss: number = 0;
  usageOut: number = 0;

  private applyChatUsage(u: SseUsage): void {
    if (u === undefined || u === null) {
      return;
    }
    const prompt = typeof u.prompt_tokens === 'number' ? u.prompt_tokens : 0;
    const hit = typeof u.prompt_cache_hit_tokens === 'number' ? u.prompt_cache_hit_tokens : 0;
    const missRaw = typeof u.prompt_cache_miss_tokens === 'number' ? u.prompt_cache_miss_tokens : -1;
    this.usageHit = hit;
    this.usageMiss = missRaw >= 0 ? missRaw : Math.max(0, prompt - hit);
    this.usageOut = typeof u.completion_tokens === 'number' ? u.completion_tokens : 0;
    console.info(`知星轨 Chat用量 命中=${this.usageHit} 未命中=${this.usageMiss} 输出=${this.usageOut}`);
  }

  private applyUsage(u: Record<string, Object>): void {
    const read = (key: string): number => {
      const v = u[key];
      return typeof v === 'number' ? v as number : -1;
    };
    const cacheRead = read('cache_read_input_tokens');
    const input = read('input_tokens');
    const cacheCreate = read('cache_creation_input_tokens');
    const output = read('output_tokens');
    if (cacheRead >= 0) {
      this.usageHit = cacheRead;
    }
    if (input >= 0) {
      this.usageMiss = input + Math.max(0, cacheCreate);
    }
    if (output >= 0) {
      this.usageOut = output;
    }
  }

  messagesSearchStream(
    history: ApiMessage[],
    model: string,
    system: string,
    latestReminder: string,
    onDelta: StreamCallback,
    onSearch: SearchProgressCallback,
    onDone: () => void,
    onError: (msg: string) => void,
    thinking: boolean = true,
    wantTitle: boolean = false,
    enableSearch: boolean = true
  ): void {
    const key = Store.apiKey;
    if (key.length === 0) {
      onError('请先在接口设置中填入 DeepSeek API Key');
      return;
    }
    this.buffer = '';
    this.aborted = false;
    this.messagesStop = false;
    this.messagesStopReason = '';
    this.messagesError = '';
    this.messagesTitle = '';
    this.textBlockIndex = -1;
    this.pendingCiteNumbers = [];
    this.pendingTextTail = '';
    this.usageHit = 0;
    this.usageMiss = 0;
    this.usageOut = 0;
    const messages = DeepSeekService.prepareMessages(history, latestReminder);
    const tools: ServerToolSpec[] = enableSearch
      ? [new ServerToolSpec('deepseek_read_url'), new ServerToolSpec('deepseek_web_search')]
      : [new ServerToolSpec('deepseek_read_url')];
    const bodyObj: Record<string, Object> = {
      'model': model,
      'system': system,
      'messages': messages,
      'thinking': new ThinkingParam(thinking),
      'tools': tools,
      'safety_check': new SafetyCheckParam(),
      'stream': true
    };
    if (wantTitle) {
      bodyObj['title'] = new TitleParam();
    }
    const body = JSON.stringify(bodyObj);
    const progress = new SearchProgress();
    const req = http.createHttp();
    this.activeReq = req;
    let finished = false;
    let httpCode = -1;
    const fail = (message: string): void => {
      if (finished || this.aborted) {
        return;
      }
      finished = true;
      if (this.activeReq === req) {
        this.activeReq = null;
      }
      req.destroy();
      onError(message);
    };

    req.on('dataReceive', (data: ArrayBuffer) => {
      if (this.aborted || finished) {
        return;
      }
      this.buffer += this.decoder.decodeToString(new Uint8Array(data), { stream: true });
      this.consumeMessagesBuffer(onDelta, onSearch, progress);
    });

    req.on('dataEnd', () => {
      if (this.activeReq === req) {
        this.activeReq = null;
      }
      if (this.aborted || finished) {
        req.destroy();
        return;
      }
      this.consumeMessagesBuffer(onDelta, onSearch, progress);
      // 极端断流情况下块尾的 citations_delta 已到但 content_block_stop 没到，仍尽量把角标落出来。
      this.flushTextBlock(onDelta);
      if (this.messagesError.length > 0) {
        fail(this.messagesError);
        return;
      }
      if (this.messagesStopReason === 'refusal') {
        fail('本次请求未通过内容安全检查，请调整提问后重试');
        return;
      }
      if (!this.messagesStop && this.messagesStopReason.length === 0) {
        setTimeout(() => {
          if (finished || this.aborted) {
            return;
          }
          if (httpCode === 200) {
            fail('搜索连接中断，请重试');
          } else if (httpCode > 0) {
            console.info(`知星轨 Messages 请求失败 code=${httpCode} 正文=${this.buffer.slice(0, 400)}`);
            if (this.buffer.indexOf('file_ids do not exist') >= 0) {
              fail(DeepSeekService.FILES_EXPIRED);
            } else {
              fail(`DeepSeek 搜索接口返回 ${httpCode}，请检查 API Key、接口地址与额度`);
            }
          } else {
            fail('搜索连接中断，请重试');
          }
        }, 350);
        return;
      }
      finished = true;
      req.destroy();
      console.info(`知星轨 服务端搜索完成 来源=${progress.sources.length} 浏览=${progress.browsedPages}`);
      onDone();
    });

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.POST,
      header: {
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
        'x-api-key': key,
        // 坑：请求里带 file 块时必须带这个 beta 头，否则服务端不认文件引用（不带 → 400）
        'anthropic-beta': 'files-api-2025-04-14'
      },
      extraData: body,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 30000,
      readTimeout: 300000
    };
    const url = `${Store.apiBase}${Constants.MESSAGES}`;
    req.requestInStream(url, options).then((code: number) => {
      httpCode = code;
      console.info(`知星轨 Messages 搜索请求 code=${code} 历史条数=${messages.length} 体长=${body.length}`);
      if (code !== 200) {
        const errBody = this.buffer.slice(0, 400);
        console.info(`知星轨 Messages 错误正文 ${errBody}`);
        if (errBody.indexOf('file_ids do not exist') >= 0 || errBody.indexOf('not created under your account') >= 0) {
          fail(DeepSeekService.FILES_EXPIRED);
          return;
        }
        fail(`DeepSeek 搜索接口返回 ${code}，请检查 API Key、接口地址与额度`);
      }
    }).catch((err: BusinessError) => {
      fail(`搜索请求发起失败: ${err.message}`);
    });
  }

  private static prepareMessages(history: ApiMessage[], latestReminder: string): ApiMessage[] {
    const out: ApiMessage[] = [];
    for (const msg of history) {
      if (msg.role === 'system') {
        continue;
      }
      if (typeof msg.content === 'string') {
        if (msg.role === 'assistant') {
          const parts: ContentPart[] = [{ type: 'text', text: msg.content }];
          out.push({ role: msg.role, content: parts });
        } else {
          out.push({ role: msg.role, content: msg.content });
        }
        continue;
      }
      const parts: ContentPart[] = [];
      for (const part of msg.content) {
        if (part.type === 'text' && part.text !== undefined) {
          parts.push({ type: 'text', text: part.text });
        } else if (part.type === 'image_url' && part.image_url !== undefined) {
          const match = /^data:([^;]+);base64,([\s\S]+)$/.exec(part.image_url.url);
          if (match !== null) {
            const source: Base64ImageSource = { type: 'base64', media_type: match[1], data: match[2] };
            parts.push({ type: 'image', source: source });
          }
        } else if (part.type === 'document' && part.source !== undefined) {
          parts.push({ type: 'document', source: part.source });
        } else if (part.type === 'image' && part.source !== undefined) {
          parts.push({ type: 'image', source: part.source });
        }
      }
      out.push({ role: msg.role, content: parts });
    }
    let reminderIndex = out.length;
    for (let i = out.length - 1; i >= 0; i--) {
      if (out[i].role === 'user') {
        reminderIndex = i;
        break;
      }
    }
    out.splice(reminderIndex, 0, { role: 'latest_reminder', content: latestReminder });
    return out;
  }

  private static field(obj: Record<string, Object>, key: string): string {
    const value = obj[key];
    return typeof value === 'string' ? value : '';
  }

  private static addSource(
    progress: SearchProgress,
    title: string,
    url: string,
    snippet: string,
    siteIcon: string = ''
  ): boolean {
    if (url.length === 0 || !url.startsWith('http')) {
      return false;
    }
    const existing = progress.sources.find((s: SearchSource) => s.url === url);
    if (existing !== undefined) {
      let changed = false;
      if (existing.snippet.length === 0 && snippet.length > 0) {
        existing.snippet = snippet;
        changed = true;
      }
      if (existing.siteIcon.length === 0 && siteIcon.length > 0) {
        existing.siteIcon = siteIcon;
        changed = true;
      }
      return changed;
    }
    const source = new SearchSource();
    source.title = title.length > 0 ? title : SearchSource.host(url);
    source.url = url;
    source.snippet = snippet;
    source.siteIcon = siteIcon;
    progress.sources.push(source);
    return true;
  }

  private static eventIndex(event: Record<string, Object>): number {
    const raw = event['index'];
    return typeof raw === 'number' ? raw as number : -1;
  }

  private static sourceNumber(progress: SearchProgress, url: string): number {
    for (let i = 0; i < progress.sources.length; i++) {
      if (progress.sources[i].url === url) {
        return i + 1;
      }
    }
    return 0;
  }

  private emitMessageText(text: string, onDelta: StreamCallback): void {
    if (text.length === 0) {
      return;
    }
    let end = text.length;
    while (end > 0) {
      const c = text.charCodeAt(end - 1);
      if (c === 32 || c === 9 || c === 10 || c === 13) {
        end--;
      } else {
        break;
      }
    }
    const body = text.substring(0, end);
    const tail = text.substring(end);
    if (body.length > 0) {
      if (this.pendingTextTail.length > 0) {
        onDelta(this.pendingTextTail, '');
        this.pendingTextTail = '';
      }
      onDelta(body, '');
    }
    this.pendingTextTail += tail;
  }

  private flushTextBlock(onDelta: StreamCallback): void {
    if (this.textBlockIndex < 0) {
      return;
    }
    let out = '';
    for (const n of this.pendingCiteNumbers) {
      out += `[citation:${n}]`;
    }
    out += this.pendingTextTail;
    if (out.length > 0) {
      onDelta(out, '');
    }
    this.textBlockIndex = -1;
    this.pendingCiteNumbers = [];
    this.pendingTextTail = '';
  }

  private addCitation(
    progress: SearchProgress,
    citation: Record<string, Object>,
    onSearch: SearchProgressCallback,
    blockIndex: number
  ): void {
    const url = DeepSeekService.field(citation, 'url');
    const changed = DeepSeekService.addSource(progress,
      DeepSeekService.field(citation, 'title'), url, '');
    const n = DeepSeekService.sourceNumber(progress, url);
    if (n > 0 && blockIndex >= 0 && blockIndex === this.textBlockIndex
      && this.pendingCiteNumbers.indexOf(n) < 0) {
      this.pendingCiteNumbers.push(n);
    }
    if (changed) {
      onSearch(progress);
    }
  }

  private consumeMessagesBuffer(
    onDelta: StreamCallback,
    onSearch: SearchProgressCallback,
    progress: SearchProgress
  ): void {
    let idx = this.buffer.indexOf('\n');
    while (idx >= 0) {
      const line = this.buffer.substring(0, idx).trim();
      this.buffer = this.buffer.substring(idx + 1);
      if (line.startsWith('data:')) {
        const payload = line.substring(5).trim();
        if (payload.length > 0) {
          try {
            const event = JSON.parse(payload) as Record<string, Object>;
            const type = DeepSeekService.field(event, 'type');
            if (type === 'content_block_start') {
              const block = event['content_block'] as Record<string, Object>;
              const blockType = DeepSeekService.field(block, 'type');
              const blockIndex = DeepSeekService.eventIndex(event);
              // 上一个文本块正常已在 stop 收尾；这里兜底处理异常中断的块。
              this.flushTextBlock(onDelta);
              if (blockType === 'text') {
                this.textBlockIndex = blockIndex;
                this.pendingCiteNumbers = [];
                this.pendingTextTail = '';
                const initialCitations = block['citations'] as Record<string, Object>[];
                if (initialCitations !== undefined) {
                  for (const citation of initialCitations) {
                    this.addCitation(progress, citation, onSearch, blockIndex);
                  }
                }
                const text = DeepSeekService.field(block, 'text');
                if (text.length > 0) {
                  this.emitMessageText(text, onDelta);
                }
              } else if (blockType === 'thinking') {
                const thinking = DeepSeekService.field(block, 'thinking');
                if (thinking.length > 0) {
                  onDelta('', thinking);
                }
              } else if (blockType === 'server_tool_use') {
                const input = block['input'] as Record<string, Object>;
                const action = DeepSeekService.field(input, 'action');
                if (action === 'search') {
                  const rawQueries = input['queries'] as string[];
                  const queries: string[] = rawQueries !== undefined
                    ? rawQueries.filter((q: string) => q.trim().length > 0)
                    : [];
                  if (queries.length === 0) {
                    const single = DeepSeekService.field(input, 'query');
                    if (single.length > 0) {
                      queries.push(single);
                    }
                  }
                  progress.queries = progress.queries.concat(queries);
                  progress.status = queries.length > 0 ? `正在搜索：${queries.join('、')}` : '正在联网搜索…';
                  console.info(`知星轨 服务端搜索查询 ${queries.join(' | ')}`);
                  onSearch(progress);
                } else if (action === 'open_page' || action === 'read_link' || action === 'find_in_page') {
                  progress.status = '正在阅读网页…';
                  onSearch(progress);
                }
              } else if (blockType === 'web_search_tool_result') {
                const items = block['content'] as Record<string, Object>[];
                if (items !== undefined) {
                  for (const item of items) {
                    if (DeepSeekService.field(item, 'type') === 'web_search_result') {
                      DeepSeekService.addSource(progress,
                        DeepSeekService.field(item, 'title'),
                        DeepSeekService.field(item, 'url'),
                        DeepSeekService.field(item, 'snippet'),
                        DeepSeekService.field(item, 'site_icon'));
                    }
                  }
                }
                progress.status = `已找到 ${progress.sources.length} 个网页`;
                onSearch(progress);
              } else if (blockType === 'web_fetch_tool_result') {
                progress.browseTried = true;
                const content = block['content'] as Record<string, Object>;
                if (DeepSeekService.field(content, 'type') === 'web_fetch_result') {
                  progress.browsedPages++;
                  const document = content['content'] as Record<string, Object>;
                  DeepSeekService.addSource(progress,
                    DeepSeekService.field(document, 'title'),
                    DeepSeekService.field(content, 'url'), '');
                }
                progress.status = progress.browsedPages > 0
                  ? `已阅读 ${progress.browsedPages} 个页面`
                  : '网页正文读取失败';
                onSearch(progress);
              }
            } else if (type === 'content_block_delta') {
              const delta = event['delta'] as Record<string, Object>;
              const deltaType = DeepSeekService.field(delta, 'type');
              const deltaIndex = DeepSeekService.eventIndex(event);
              if (deltaType === 'text_delta') {
                const text = DeepSeekService.field(delta, 'text');
                if (text.length > 0) {
                  this.emitMessageText(text, onDelta);
                }
              } else if (deltaType === 'thinking_delta') {
                const thinking = DeepSeekService.field(delta, 'thinking');
                if (thinking.length > 0) {
                  onDelta('', thinking);
                }
              } else if (deltaType === 'citations_delta') {
                const citation = delta['citation'] as Record<string, Object>;
                this.addCitation(progress, citation, onSearch, deltaIndex);
              }
            } else if (type === 'content_block_stop') {
              const stopIndex = DeepSeekService.eventIndex(event);
              if (stopIndex < 0 || stopIndex === this.textBlockIndex) {
                this.flushTextBlock(onDelta);
              }
            } else if (type === 'message_start') {
              const started = event['message'] as Record<string, Object>;
              const usage0 = started !== undefined ? started['usage'] as Record<string, Object> : undefined;
              if (usage0 !== undefined) {
                this.applyUsage(usage0);
              }
            } else if (type === 'message_delta') {
              const delta = event['delta'] as Record<string, Object>;
              this.messagesStopReason = DeepSeekService.field(delta, 'stop_reason');
              const usage = event['usage'] as Record<string, Object>;
              if (usage !== undefined) {
                this.applyUsage(usage);
              }
              const autoTitle = DeepSeekService.field(delta, 'title').trim();
              if (autoTitle.length > 0) {
                this.messagesTitle = autoTitle;
              }
            } else if (type === 'message_stop') {
              this.messagesStop = true;
            } else if (type === 'error') {
              const error = event['error'] as Record<string, Object>;
              this.messagesError = error !== undefined
                ? DeepSeekService.field(error, 'message')
                : '搜索服务返回错误，请重试';
              if (this.messagesError.length === 0) {
                this.messagesError = '搜索服务返回错误，请重试';
              }
            }
          } catch (e) {
            console.warn(`知星轨 Messages 片段解析跳过: ${payload.substring(0, 64)}`);
          }
        }
      }
      idx = this.buffer.indexOf('\n');
    }
  }

  private consumeBuffer(onDelta: StreamCallback): void {
    let idx = this.buffer.indexOf('\n');
    while (idx >= 0) {
      const line = this.buffer.substring(0, idx).trim();
      this.buffer = this.buffer.substring(idx + 1);
      if (line.startsWith('data:')) {
        const payload = line.substring(5).trim();
        // 坑：[DONE] 不是 JSON，必须先排除，否则走进 JSON.parse 抛异常
        if (payload !== '[DONE]' && payload.length > 0) {
          try {
            const chunk = JSON.parse(payload) as SseChunk;
            if (chunk.usage !== undefined && chunk.usage !== null) {
              this.applyChatUsage(chunk.usage);
            }
            const choices = chunk.choices;
            if (choices !== undefined && choices.length > 0) {
              const delta = choices[0].delta;
              const c = delta?.content ?? '';
              const r = delta?.reasoning_content ?? '';
              if (c.length > 0 || r.length > 0) {
                onDelta(c, r);
              }
            }
          } catch (e) {
            // 坑：单个片段解析失败只跳过，不让一个坏包废掉整段回答
            console.warn(`知星轨 SSE 片段解析跳过: ${payload.substring(0, 64)}`);
          }
        }
      }
      idx = this.buffer.indexOf('\n');
    }
  }
}
