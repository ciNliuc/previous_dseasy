// Models：数据模型定义——Attachment / SearchSource / QuoteContext / CotStep / ChatMessage / PluginItem / ChatSession，各带 create 工厂与 fromPlain 兜底还原。
// 坑：加字段必须三处一起改（字段声明、fromPlain、snapshot），fromPlain 全用 ?? 兜底——漏一处杀进程重进就丢字段。

// ---------- 分区一：附件 Attachment（一张图片 / 一个文件） ----------
export class Attachment {
  id: string = '';
  kind: string = 'file';
  name: string = '';
  uri: string = '';
  serverId: string = '';
  text: string = '';

  static create(kind: string, name: string, uri: string): Attachment {
    const a = new Attachment();
    a.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
    a.kind = kind;
    a.name = name;
    a.uri = uri;
    return a;
  }

  static fromPlain(o: object): Attachment {
    const src = o as Attachment;
    const a = new Attachment();
    a.id = src.id ?? '';
    a.kind = src.kind ?? 'file';
    a.name = src.name ?? '';
    a.uri = src.uri ?? '';
    a.text = src.text ?? '';
    a.serverId = src.serverId ?? '';
    return a;
  }
}

// ---------- 分区二：搜索来源 SearchSource（AI 回答下面的参考链接） ----------
export class SearchSource {
  title: string = '';
  url: string = '';
  snippet: string = '';
  siteIcon: string = '';

  static fromPlain(o: object): SearchSource {
    const src = o as SearchSource;
    const s = new SearchSource();
    s.title = src.title ?? '';
    s.url = src.url ?? '';
    s.snippet = src.snippet ?? '';
    s.siteIcon = src.siteIcon ?? '';
    return s;
  }

  static host(url: string): string {
    const m = /https?:\/\/([^/]+)/.exec(url);
    let h = m !== null ? m[1] : url;
    if (h.startsWith('www.')) {
      h = h.substring(4);
    }
    return h;
  }

  static letter(url: string): string {
    const h = SearchSource.host(url);
    return h.length > 0 ? h.substring(0, 1).toUpperCase() : '?';
  }

  static faviconUrl(url: string, siteIcon: string = ''): string {
    if (siteIcon.length > 0) {
      return siteIcon;
    }
    const host = SearchSource.hostOf(url);
    return host.length > 0 ? `https://${host}/favicon.ico` : '';
  }

  static hostOf(url: string): string {
    let h = url.replace(/^https?:\/\//i, '');
    const slash = h.indexOf('/');
    if (slash >= 0) {
      h = h.slice(0, slash);
    }
    return h;
  }

  static dotColor(url: string): string {
    const palette: string[] = ['#4D6BFE', '#00B96B', '#FF7A45', '#9E4DFF', '#E5484D', '#0E9F8A'];
    const h = SearchSource.host(url);
    let sum = 0;
    for (let i = 0; i < h.length; i++) {
      sum += h.charCodeAt(i);
    }
    return palette[sum % palette.length];
  }
}

// ---------- 分区三：引用快照 QuoteContext（选择时冻结，发送时展开） ----------
export class QuoteContextItem {
  messageId: string = '';
  role: string = '';
  turn: number = 0;
  branch: number = 0;
  content: string = '';
  isSource: boolean = false;

  static fromPlain(o: object): QuoteContextItem {
    const src = o as QuoteContextItem;
    const item = new QuoteContextItem();
    item.messageId = src.messageId ?? '';
    item.role = src.role ?? '';
    item.turn = src.turn ?? 0;
    item.branch = src.branch ?? 0;
    item.content = src.content ?? '';
    item.isSource = src.isSource === true;
    return item;
  }

  copy(): QuoteContextItem {
    return QuoteContextItem.fromPlain(this);
  }
}

export class QuoteContext {
  id: string = '';
  text: string = '';
  sourceMessageId: string = '';
  sourceRole: string = '';
  sourceBranch: number = 0;
  sourceBlockIndex: number = -1;
  sourceBlock: string = '';
  selectionStart: number = 0;
  selectionEnd: number = 0;
  contextStart: number = 0;
  contextEnd: number = 0;
  turn: number = 0;
  question: string = '';
  context: QuoteContextItem[] = [];
  createdAt: number = 0;

  static create(): QuoteContext {
    const q = new QuoteContext();
    q.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
    q.createdAt = Date.now();
    return q;
  }

  static fromPlain(o: object): QuoteContext {
    const src = o as QuoteContext;
    const q = new QuoteContext();
    q.id = src.id ?? '';
    q.text = src.text ?? '';
    q.sourceMessageId = src.sourceMessageId ?? '';
    q.sourceRole = src.sourceRole ?? '';
    q.sourceBranch = src.sourceBranch ?? 0;
    q.sourceBlockIndex = src.sourceBlockIndex ?? -1;
    q.sourceBlock = src.sourceBlock ?? '';
    q.selectionStart = src.selectionStart ?? 0;
    q.selectionEnd = src.selectionEnd ?? q.selectionStart + q.text.length;
    q.contextStart = src.contextStart ?? q.selectionStart;
    q.contextEnd = src.contextEnd ?? q.selectionEnd;
    q.turn = src.turn ?? 0;
    q.question = src.question ?? '';
    q.createdAt = src.createdAt ?? 0;
    if (src.context !== undefined) {
      q.context = src.context.map((item: object): QuoteContextItem => QuoteContextItem.fromPlain(item));
    }
    return q;
  }

  copy(): QuoteContext {
    return QuoteContext.fromPlain(this);
  }

  sameSelection(other: QuoteContext): boolean {
    return this.sourceMessageId === other.sourceMessageId
      && this.sourceBranch === other.sourceBranch
      && this.sourceBlockIndex === other.sourceBlockIndex
      && this.text === other.text;
  }

  preview(): string {
    const oneLine = this.text.replace(/\s+/g, ' ').trim();
    return oneLine.length > 36 ? `${oneLine.slice(0, 36)}…` : oneLine;
  }
}

// ---------- 分区四：聊天消息 ChatMessage（这个 App 最核心的物件） ----------
@Observed
export class CotStep {
  kind: string = 'think';
  text: string = '';
  count: number = 0;

  copy(): CotStep {
    const c = new CotStep();
    c.kind = this.kind;
    c.text = this.text;
    c.count = this.count;
    return c;
  }

  static fromPlain(o: object): CotStep {
    const src = o as CotStep;
    const c = new CotStep();
    c.kind = src.kind ?? 'think';
    c.text = src.text ?? '';
    c.count = src.count ?? 0;
    return c;
  }
}

@Observed
export class ChatMessage {
  id: string = '';
  role: string = 'user';
  content: string = '';
  reasoning: string = '';
  cotSteps: CotStep[] = [];
  usageHit: number = 0;
  usageMiss: number = 0;
  usageOut: number = 0;
  model: string = '';
  attachments: Attachment[] = [];
  quotes: QuoteContext[] = [];
  branches: ChatMessage[] = [];
  branchIdx: number = 0;
  sources: SearchSource[] = [];
  browsedPages: number = 0;
  browseTried: boolean = false;
  createdAt: number = 0;
  thinkSeconds: number = 0;
  cotOpen: boolean = false;
  cotAllOpen: boolean = false;
  cotManual: boolean = false;

  // 坑：done 必须挂在 @Observed 消息对象上——靠页面 @Prop 传流状态会停在旧值，生成结束后操作行不出现（实测）。
  done: boolean = true;

  static create(role: string, content: string, model: string = ''): ChatMessage {
    const m = new ChatMessage();
    m.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
    m.role = role;
    m.content = content;
    m.model = model;
    m.createdAt = Date.now();
    m.cotOpen = false;
    m.done = role !== 'assistant';
return m;
  }

  // 坑：重新生成必须先 snapshot 复制旧稿再改内容，否则旧答案永久没了。
  snapshot(): ChatMessage {
    const m = new ChatMessage();
    m.id = this.id;
    m.role = this.role;
    m.content = this.content;
    m.reasoning = this.reasoning;
    m.model = this.model;
    m.attachments = this.attachments;
    m.quotes = this.quotes.map((q: QuoteContext): QuoteContext => q.copy());
    m.createdAt = this.createdAt;
    m.thinkSeconds = this.thinkSeconds;
    m.cotOpen = this.cotOpen;
    m.cotManual = this.cotManual;
    m.cotAllOpen = this.cotAllOpen;
    m.done = this.done;
    m.browsedPages = this.browsedPages;
    m.browseTried = this.browseTried;
    m.sources = this.sources;
    m.cotSteps = this.cotSteps.map((x: CotStep): CotStep => x.copy());
    m.usageHit = this.usageHit;
    m.usageMiss = this.usageMiss;
    m.usageOut = this.usageOut;
    return m;
  }

  // 引用角标只属于展示层：复制/朗读/分享/送给模型的上下文都不能带 [citation:N] 原文。
  static stripCitationMarks(text: string, sourceCount: number = 0): string {
    let out = text.replace(/\[citation:\d+\]/g, '');
    if (sourceCount > 0) {
      out = out.replace(/\[(\d{1,2})\]/g, (m: string, d: string): string => {
        const n = parseInt(d);
        return n >= 1 && n <= sourceCount ? '' : m;
      });
    }
    return out;
  }

  // 坑：JSON.parse 出来的是没有 @Observed 的普通对象，必须逐字段 new 回实例，否则流式刷新失效。
  static fromPlain(o: object): ChatMessage {
    const src = o as ChatMessage;
    const m = new ChatMessage();
    m.id = src.id ?? '';
    m.role = src.role ?? 'user';
    m.content = src.content ?? '';
    m.reasoning = src.reasoning ?? '';
    m.model = src.model ?? '';
    m.createdAt = src.createdAt ?? 0;
    m.thinkSeconds = src.thinkSeconds ?? 0;
    m.cotOpen = src.cotOpen ?? false;
    m.cotManual = src.cotManual ?? false;
    m.cotAllOpen = src.cotAllOpen ?? false;
    m.browsedPages = src.browsedPages ?? 0;
    m.browseTried = src.browseTried ?? false;
    if (src.cotSteps !== undefined) {
      m.cotSteps = src.cotSteps.map((x: object): CotStep => CotStep.fromPlain(x));
    }
    m.usageHit = src.usageHit ?? 0;
    m.usageMiss = src.usageMiss ?? 0;
    m.usageOut = src.usageOut ?? 0;
    m.done = true;
    if (src.attachments !== undefined) {
      m.attachments = src.attachments.map((a: object): Attachment => Attachment.fromPlain(a));
    }
    if (src.quotes !== undefined) {
      m.quotes = src.quotes.map((q: object): QuoteContext => QuoteContext.fromPlain(q));
    }
    if (src.branches !== undefined) {
      m.branches = src.branches.map((b: object): ChatMessage => {
        const branch = ChatMessage.fromPlain(b);
        branch.branches = []; // 分支不再嵌套分支（只允许一层历史版本）
        return branch;
      });
    }
    m.branchIdx = src.branchIdx ?? m.branches.length;
    if (src.sources !== undefined) {
      m.sources = src.sources.map((s: object): SearchSource => SearchSource.fromPlain(s));
    }
    return m;
  }
}

// ---------- 分区四：插件 PluginItem（「减法原则」的落点） ----------
export class PluginItem {
  id: string = '';
  name: string = '';
  desc: string = '';
  enabled: boolean = false;
}

// ---------- 分区五：会话 ChatSession（抽屉里的一行对话记录） ----------
export class ChatSession {
  unread: boolean = false;
  titleLocked: boolean = false;
  id: string = '';
  title: string = '';
  messages: ChatMessage[] = [];
  pinned: boolean = false;
  featureCardId: string = '';
  createdAt: number = 0;
  updatedAt: number = 0;
  // 归档里的会话：删除时间；0 表示正常会话。30 天后自动清理。
  deletedAt: number = 0;

  static create(): ChatSession {
    const s = new ChatSession();
    s.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
    s.createdAt = Date.now();
    s.updatedAt = Date.now();
    return s;
  }

  // 坑：pinned/unread 必须 === true 严格判断，老数据里的 'false' 字符串不能当真值。
  static fromPlain(o: object): ChatSession {
    const src = o as ChatSession;
    const s = new ChatSession();
    s.id = src.id ?? '';
    s.title = src.title ?? '';
    s.pinned = src.pinned === true;
    s.featureCardId = src.featureCardId ?? '';
    s.createdAt = src.createdAt ?? 0;
    s.updatedAt = src.updatedAt ?? 0;
    s.deletedAt = src.deletedAt ?? 0;
    s.unread = src.unread === true;
    s.titleLocked = src.titleLocked === true;
    if (src.messages !== undefined) {
      s.messages = src.messages.map((m: object): ChatMessage => ChatMessage.fromPlain(m));
    }
    return s;
  }
}
