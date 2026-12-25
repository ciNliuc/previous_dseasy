import { zlib } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { Attachment, ChatMessage, ChatSession, CotStep, SearchSource } from '../model/Models';

// ZIP 导入：解压 DeepSeek / chat-demo 的 v3 历史归档（manifest 校验 → 会话线性化 → fragments 映射）→ ChatSession。
export class DeepSeekZipImport {
  private static imageChecked: boolean = false;

  private static safeName(name: string): string {
    const dot = name.lastIndexOf('.');
    const ext = dot >= 0 ? name.substring(dot).toLowerCase().replace(/[^.a-z0-9]/g, '') : '';
    let base = dot >= 0 ? name.substring(0, dot) : name;
    base = base.replace(/[^A-Za-z0-9_-]/g, '_');
    if (base.replace(/_/g, '').length === 0) {
      base = `img_${Math.floor(Math.random() * 100000)}`;
    }
    return ext.length > 0 ? `${base}${ext}` : base;
  }

  // 坑：每次导入都清空重建临时目录，避免上次内容串味
  private static readonly WORK_DIR: string = 'ds_import_work';

  // ---------- 严格校验（对应 chat-demo 的 schema.ts） ----------

  private static fail(where: string, why: string): never {
    throw new Error(`归档格式不正确（${where}）：${why}`);
  }

  private static needStr(o: Record<string, Object>, key: string, where: string): string {
    const v = o[key];
    if (typeof v !== 'string') {
      DeepSeekZipImport.fail(where, `${key} 不是字符串`);
    }
    return v as string;
  }

  private static needNum(o: Record<string, Object>, key: string, where: string): number {
    const v = o[key];
    if (typeof v !== 'number' || !isFinite(v)) {
      DeepSeekZipImport.fail(where, `${key} 不是数字`);
    }
    return v as number;
  }

  private static needBool(o: Record<string, Object>, key: string, where: string): boolean {
    const v = o[key];
    if (typeof v !== 'boolean') {
      DeepSeekZipImport.fail(where, `${key} 不是布尔值`);
    }
    return v as boolean;
  }

  private static needArray(o: Record<string, Object>, key: string, where: string): object[] {
    const v = o[key];
    if (!Array.isArray(v)) {
      DeepSeekZipImport.fail(where, `${key} 不是数组`);
    }
    return v as object[];
  }

  private static needTime(o: Record<string, Object>, key: string, where: string): string {
    const v = DeepSeekZipImport.needStr(o, key, where);
    if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/.test(v)) {
      DeepSeekZipImport.fail(where, `${key} 不是合法 UTC 时间`);
    }
    return v;
  }

  private static validateIndex(arr: object[]): void {
    for (let i = 0; i < arr.length; i++) {
      const o = arr[i] as Record<string, Object>;
      const where = `index[${i}]`;
      if (typeof o !== 'object' || o === null) {
        DeepSeekZipImport.fail(where, '不是对象');
      }
      if (DeepSeekZipImport.needStr(o, 'id', where).length === 0) {
        DeepSeekZipImport.fail(where, 'id 为空');
      }
      const title = o['title'];
      if (title !== null && typeof title !== 'string') {
        DeepSeekZipImport.fail(where, 'title 不是字符串或 null');
      }
      DeepSeekZipImport.needBool(o, 'pinned', where);
      DeepSeekZipImport.needNum(o, 'message_count', where);
      DeepSeekZipImport.needTime(o, 'inserted_at', where);
      DeepSeekZipImport.needTime(o, 'updated_at', where);
    }
  }

  private static validateSession(file: Record<string, Object>, where: string): void {
    DeepSeekZipImport.needStr(file, 'id', where);
    const title = file['title'];
    if (title !== null && typeof title !== 'string') {
      DeepSeekZipImport.fail(where, 'title 不是字符串或 null');
    }
    DeepSeekZipImport.needBool(file, 'pinned', where);
    DeepSeekZipImport.needNum(file, 'current_message_id', where);
    DeepSeekZipImport.needTime(file, 'inserted_at', where);
    DeepSeekZipImport.needTime(file, 'updated_at', where);
    const messages = DeepSeekZipImport.needArray(file, 'messages', where);
    const ids = new Set<number>();
    for (let i = 0; i < messages.length; i++) {
      const m = messages[i] as Record<string, Object>;
      const mw = `${where}.messages[${i}]`;
      if (typeof m !== 'object' || m === null) {
        DeepSeekZipImport.fail(mw, '不是对象');
      }
      const id = DeepSeekZipImport.needNum(m, 'id', mw);
      if (ids.has(id)) {
        DeepSeekZipImport.fail(mw, `消息 id 重复 ${id}`);
      }
      ids.add(id);
      const pid = m['parent_id'];
      if (pid !== null && typeof pid !== 'number') {
        DeepSeekZipImport.fail(mw, 'parent_id 不是数字或 null');
      }
      const role = DeepSeekZipImport.needStr(m, 'role', mw);
      if (role !== 'USER' && role !== 'ASSISTANT') {
        DeepSeekZipImport.fail(mw, `role 非法 ${role}`);
      }
      const status = DeepSeekZipImport.needStr(m, 'status', mw);
      const okStatus = ['WIP', 'FINISHED', 'CONTENT_FILTER', 'FAILED', 'INCOMPLETE',
        'CONTEXT_LENGTH_EXCEEDED', 'TIMEOUT'];
      if (okStatus.indexOf(status) < 0) {
        DeepSeekZipImport.fail(mw, `status 非法 ${status}`);
      }
      DeepSeekZipImport.needTime(m, 'inserted_at', mw);
      const frags = DeepSeekZipImport.needArray(m, 'fragments', mw);
      for (let j = 0; j < frags.length; j++) {
        DeepSeekZipImport.validateFragment(frags[j] as Record<string, Object>, `${mw}.fragments[${j}]`);
      }
    }
  }

  private static validateFragment(fr: Record<string, Object>, where: string): void {
    if (typeof fr !== 'object' || fr === null) {
      DeepSeekZipImport.fail(where, '不是对象');
    }
    const type = fr['type'];
    if (typeof type !== 'string') {
      DeepSeekZipImport.fail(where, 'type 不是字符串');
    }
    if (type === 'REQUEST' || type === 'RESPONSE' || type === 'TEMPLATE_RESPONSE'
      || type === 'TIP' || type === 'CONTENT_RISK') {
      DeepSeekZipImport.needStr(fr, 'content', where);
    } else if (type === 'THINK') {
      DeepSeekZipImport.needStr(fr, 'content', where);
      const e = fr['elapsed_secs'];
      if (e !== null && e !== undefined && typeof e !== 'number') {
        DeepSeekZipImport.fail(where, 'elapsed_secs 不是数字');
      }
    } else if (type === 'FILE') {
      const files = DeepSeekZipImport.needArray(fr, 'files', where);
      for (let i = 0; i < files.length; i++) {
        const f = files[i] as Record<string, Object>;
        const fw = `${where}.files[${i}]`;
        DeepSeekZipImport.needStr(f, 'file_name', fw);
        DeepSeekZipImport.needBool(f, 'is_image', fw);
        const ep = f['export_path'];
        if (ep !== null && typeof ep !== 'string') {
          DeepSeekZipImport.fail(fw, 'export_path 不是字符串或 null');
        }
      }
    } else if (type === 'TOOL_SEARCH') {
      DeepSeekZipImport.needArray(fr, 'results', where);
    } else if (type === 'READ_LINK') {
      DeepSeekZipImport.needArray(fr, 'results', where);
    } else if (type === 'TOOL_OPEN') {
      const st = fr['status'];
      if (typeof st !== 'string') {
        DeepSeekZipImport.fail(where, 'status 不是字符串');
      }
    }
  }

  private static str(o: Record<string, Object>, key: string, def: string = ''): string {
    const v = o[key];
    return typeof v === 'string' ? v as string : def;
  }

  private static num(o: Record<string, Object>, key: string, def: number = 0): number {
    const v = o[key];
    return typeof v === 'number' ? v as number : def;
  }

  private static ms(iso: string): number {
    const t = Date.parse(iso);
    return isNaN(t) ? 0 : t;
  }

  static async importZip(context: common.UIAbilityContext, zipUri: string): Promise<ChatSession[]> {
    // 坑：picker 的 uri 不能直接交给 zlib 解压，先复制进缓存目录
    const zipPath = `${context.cacheDir}/ds_import.zip`;
    const src = fs.openSync(zipUri, fs.OpenMode.READ_ONLY);
    fs.copyFileSync(src.fd, zipPath);
    fs.closeSync(src);

    const workDir = `${context.cacheDir}/${DeepSeekZipImport.WORK_DIR}`;
    if (fs.accessSync(workDir)) {
      fs.rmdirSync(workDir);
    }
    fs.mkdirSync(workDir, true);
    await zlib.decompressFile(zipPath, workDir);
    console.info(`知星轨 归档解压完成 ${workDir}`);

    const manifestText = DeepSeekZipImport.readText(`${workDir}/manifest.json`);
    const manifest = JSON.parse(manifestText) as Record<string, Object>;
    const version = DeepSeekZipImport.num(manifest, 'export_format_version', -1);
    if (version !== 3) {
      throw new Error(`不支持的归档版本：${version}（只支持 3）`);
    }

    const indexPath = `${workDir}/chat_session_index.json`;
    const indexArr = JSON.parse(DeepSeekZipImport.readText(indexPath)) as object[];
    if (!Array.isArray(indexArr)) {
      throw new Error('归档格式不正确：chat_session_index.json 不是数组');
    }
    DeepSeekZipImport.validateIndex(indexArr);
    const sessions: ChatSession[] = [];
    const attachDir = `${context.filesDir}/attachments`;
    if (!fs.accessSync(attachDir)) {
      fs.mkdirSync(attachDir, true);
    }
    let imageCount = 0;
    for (const item of indexArr) {
      const meta = item as Record<string, Object>;
      const id = DeepSeekZipImport.str(meta, 'id');
      if (id.length === 0) {
        continue;
      }
      const sessionPath = `${workDir}/chat_sessions/${id}.json`;
      if (!fs.accessSync(sessionPath)) {
        console.warn(`知星轨 归档缺少会话文件 ${id}`);
        continue;
      }
      const file = JSON.parse(DeepSeekZipImport.readText(sessionPath)) as Record<string, Object>;
      DeepSeekZipImport.validateSession(file, `sessions/${id}`);
      const s = DeepSeekZipImport.convertSession(file, workDir, attachDir);
      imageCount += DeepSeekZipImport.countImages(s);
      sessions.push(s);
    }
    console.info(`知星轨 归档导入 会话=${sessions.length} 图片=${imageCount}`);
    try {
      fs.rmdirSync(workDir);
    } catch (e) {
      console.warn('知星轨 归档临时目录清理失败');
    }
    return sessions;
  }

  private static readText(path: string): string {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const stat = fs.statSync(f.fd);
    const buf = new ArrayBuffer(stat.size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(buf));
  }

  private static countImages(s: ChatSession): number {
    let n = 0;
    for (const m of s.messages) {
      for (const a of m.attachments) {
        if (a.kind === 'image') {
          n++;
        }
      }
    }
    return n;
  }

  private static convertSession(
    file: Record<string, Object>,
    workDir: string,
    attachDir: string
  ): ChatSession {
    const s = new ChatSession();
    s.id = DeepSeekZipImport.str(file, 'id');
    s.title = DeepSeekZipImport.str(file, 'title');
    s.pinned = file['pinned'] === true;
    s.createdAt = DeepSeekZipImport.ms(DeepSeekZipImport.str(file, 'inserted_at'));
    s.updatedAt = DeepSeekZipImport.ms(DeepSeekZipImport.str(file, 'updated_at'));

    const rawMessages = (file['messages'] as object[]) ?? [];
    const byId: Map<number, Record<string, Object>> = new Map();
    for (const raw of rawMessages) {
      const m = raw as Record<string, Object>;
      byId.set(DeepSeekZipImport.num(m, 'id'), m);
    }
    const chain: Record<string, Object>[] = [];
    let cursor = byId.get(DeepSeekZipImport.num(file, 'current_message_id'));
    let guard = 0;
    while (cursor !== undefined && guard < 100000) {
      chain.push(cursor);
      const pid = cursor['parent_id'];
      cursor = typeof pid === 'number' ? byId.get(pid) : undefined;
      guard++;
    }
    chain.reverse();
    if (chain.length === 0) {
      chain.push(...rawMessages.map((o: object): Record<string, Object> => o as Record<string, Object>));
      chain.sort((a: Record<string, Object>, b: Record<string, Object>) =>
        DeepSeekZipImport.num(a, 'id') - DeepSeekZipImport.num(b, 'id'));
    }

    for (const rm of chain) {
      s.messages.push(DeepSeekZipImport.convertMessage(rm, workDir, attachDir));
    }
    return s;
  }

  private static convertMessage(
    rm: Record<string, Object>,
    workDir: string,
    attachDir: string
  ): ChatMessage {
    const m = new ChatMessage();
    m.id = `${DeepSeekZipImport.num(rm, 'id')}_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    m.role = DeepSeekZipImport.str(rm, 'role') === 'USER' ? 'user' : 'assistant';
    m.createdAt = DeepSeekZipImport.ms(DeepSeekZipImport.str(rm, 'inserted_at'));
    m.done = DeepSeekZipImport.str(rm, 'status') === 'FINISHED';
    m.model = '';
    m.attachments = [];
    m.sources = [];
    m.cotSteps = [];
    m.quotes = [];

    let thinkSeconds = 0;
    const fragments = (rm['fragments'] as object[]) ?? [];
    for (const f of fragments) {
      const fr = f as Record<string, Object>;
      const type = DeepSeekZipImport.str(fr, 'type');
      if (type === 'REQUEST' || type === 'RESPONSE' || type === 'TEMPLATE_RESPONSE') {
        m.content += DeepSeekZipImport.str(fr, 'content');
      } else if (type === 'THINK') {
        const text = DeepSeekZipImport.str(fr, 'content');
        m.reasoning += text;
        thinkSeconds += DeepSeekZipImport.num(fr, 'elapsed_secs', 0);
        const step = new CotStep();
        step.kind = 'think';
        step.text = text;
        m.cotSteps.push(step);
      } else if (type === 'FILE') {
        const files = (fr['files'] as object[]) ?? [];
        for (const raw of files) {
          const a = DeepSeekZipImport.convertFile(raw as Record<string, Object>, workDir, attachDir);
          if (a !== null) {
            m.attachments.push(a);
          }
        }
      } else if (type === 'TOOL_SEARCH') {
        const results = (fr['results'] as object[]) ?? [];
        const searchStep = new CotStep();
        searchStep.kind = 'search';
        searchStep.count = results.length;
        m.cotSteps.push(searchStep);
        for (const raw of results) {
          const r = raw as Record<string, Object>;
          const src = new SearchSource();
          src.url = DeepSeekZipImport.str(r, 'url');
          src.title = DeepSeekZipImport.str(r, 'title');
          src.snippet = DeepSeekZipImport.str(r, 'snippet');
          if (src.url.length > 0) {
            m.sources.push(src);
          }
        }
        m.browseTried = true;
      } else if (type === 'TOOL_OPEN' || type === 'READ_LINK') {
        const browseStep = new CotStep();
        browseStep.kind = 'browse';
        browseStep.count = 1;
        m.cotSteps.push(browseStep);
        const url = DeepSeekZipImport.str(fr, 'url');
        if (url.length > 0) {
          const src = new SearchSource();
          src.url = url;
          src.title = DeepSeekZipImport.str(fr, 'title');
          src.snippet = DeepSeekZipImport.str(fr, 'snippet');
          m.sources.push(src);
        }
        m.browseTried = true;
      }
    }
    m.thinkSeconds = Math.round(thinkSeconds);
    m.browsedPages = m.sources.length;
    return m;
  }

  private static convertFile(
    fr: Record<string, Object>,
    workDir: string,
    attachDir: string
  ): Attachment | null {
    const name = DeepSeekZipImport.str(fr, 'file_name', 'file');
    const isImage = fr['is_image'] === true;
    const exportPath = DeepSeekZipImport.str(fr, 'export_path');
    if (isImage && exportPath.length > 0) {
      const srcPath = `${workDir}/${exportPath}`;
      if (!fs.accessSync(srcPath)) {
        console.warn(`知星轨 归档缺少图片 ${exportPath}`);
        return null;
      }
      const safe = DeepSeekZipImport.safeName(name);
      const dest = `${attachDir}/${Date.now()}_${Math.floor(Math.random() * 100000)}_${safe}`;
      const s = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
      fs.copyFileSync(s.fd, dest);
      fs.closeSync(s);
      if (!DeepSeekZipImport.imageChecked) {
        DeepSeekZipImport.imageChecked = true;
        try {
          const src = image.createImageSource(dest);
          src.createPixelMap().then((pm: image.PixelMap) => {
            console.info(`知星轨 归档图片自检 成功 ${pm.getImageInfoSync().size.width}x${pm.getImageInfoSync().size.height}`);
          }).catch((e: Error) => {
            console.error(`知星轨 归档图片自检 失败 ${e.message}`);
          });
        } catch (e) {
          console.error('知星轨 归档图片自检 异常');
        }
      }
      return Attachment.create('image', name, dest);
    }
    const a = Attachment.create('file', name, '');
    a.text = '';
    return a;
  }
}
