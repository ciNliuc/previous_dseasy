import { fileIo as fs } from '@kit.CoreFileKit';
import { util, taskpool } from '@kit.ArkTS';
import { picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { Attachment, ChatMessage, ChatSession, CotStep, SearchSource } from '../model/Models';

// ZIP 导出：把会话按 chat-demo v3 规范（manifest + chat_sessions/{id}.json + 会话索引）导出成 ZIP。
// 坑：ZIP 是手写最小写入器，只用 STORE 不压缩、零第三方依赖（系统 zlib 保不住目录结构）。
export class DeepSeekZipExport {
  private static readonly WORK: string = 'dseasy_export';

  // 保存框先弹，选好目标后再生成；提示层由页面控制。
  static async pickExportTarget(context: common.UIAbilityContext): Promise<string | null> {
    const d = new Date();
    const pad = (n: number): string => n.toString().padStart(2, '0');
    const name = `dseasy_data-${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}.zip`;
    const docPicker = new picker.DocumentViewPicker(context);
    const opt = new picker.DocumentSaveOptions();
    opt.newFileNames = [name];
    const uris = await docPicker.save(opt);
    return uris.length > 0 ? uris[0] : null;
  }

  // 把这些会话转成 v3 导出目录；只做轻量准备，ZIP/CRC/写目标放到 TaskPool。
  static prepareZipWork(context: common.UIAbilityContext, sessions: ChatSession[]): string {
    const work = `${context.cacheDir}/${DeepSeekZipExport.WORK}`;
    const files = `${work}/chat_sessions`;
    if (fs.accessSync(work)) {
      fs.rmdirSync(work);
    }
    fs.mkdirSync(files, true);

    DeepSeekZipExport.writeText(`${work}/manifest.json`,
      JSON.stringify({ export_format_version: 3 }));

    const indexItems: string[] = [];
    for (const s of sessions) {
      const dir = `${files}/${s.id}_files`;
      fs.mkdirSync(dir, true);
      const sessionJson = DeepSeekZipExport.sessionToV3(s, dir);
      DeepSeekZipExport.writeText(`${files}/${s.id}.json`, sessionJson);
      indexItems.push('{' +
        `"id":${DeepSeekZipExport.q(s.id)},` +
        `"title":${DeepSeekZipExport.qn(s.title.length > 0 ? s.title : null)},` +
        `"pinned":${s.pinned},` +
        `"message_count":${s.messages.length},` +
        `"inserted_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(s.createdAt))},` +
        `"updated_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(s.updatedAt))}` +
        '}');
    }

    DeepSeekZipExport.writeText(`${work}/chat_session_index.json`, `[${indexItems.join(',')}]`);
    return work;
  }

  static cleanupZipWork(context: common.UIAbilityContext): void {
    const work = `${context.cacheDir}/${DeepSeekZipExport.WORK}`;
    try {
      if (fs.accessSync(work)) {
        fs.rmdirSync(work);
      }
    } catch (e) {
      console.warn(`知星轨 导出临时目录清理失败: ${JSON.stringify(e)}`);
    }
  }

  // 在 TaskPool 子线程调用：把准备目录直接压进用户选择的 URI，不再先写一份 cache zip。
  static zipWorkToUri(work: string, targetUri: string): number {
    return DeepSeekZipExport.zipDirectory(work, targetUri);
  }

  // ---------- 数据转换 ----------

  private static iso(ms: number): string {
    const t = ms > 0 ? ms : Date.now();
    return new Date(t).toISOString().replace(/\.\d{3}Z$/, 'Z');
  }

  private static writeText(path: string, text: string): void {
    const f = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf = util.TextEncoder.create().encodeInto(text);
    fs.writeSync(f.fd, buf.buffer as ArrayBuffer);
    fs.closeSync(f);
  }

  private static q(v: string): string {
    return JSON.stringify(v);
  }

  private static qn(v: string | null): string {
    return v === null ? 'null' : JSON.stringify(v);
  }

  private static n(v: number): string {
    return `${v}`;
  }

  // 坑：ArkTS 的 Record 装不下 null，而 v3 规范要求显式 null，故这里直接拼 JSON 文本
  private static sessionToV3(s: ChatSession, imageDir: string): string {
    const msgs: string[] = [];
    let prevId = 'null';
    let seq = 0;
    for (const m of s.messages) {
      seq++;
      const frags = DeepSeekZipExport.messageFragments(m, imageDir, seq).join(',');
      msgs.push('{' +
        `"id":${seq},` +
        `"parent_id":${prevId},` +
        `"role":${DeepSeekZipExport.q(m.role === 'user' ? 'USER' : 'ASSISTANT')},` +
        '"status":"FINISHED",' +
        `"thinking_enabled":${m.reasoning.length > 0},` +
        `"search_enabled":${m.sources.length > 0},` +
        `"accumulated_token_usage":${m.usageHit + m.usageMiss + m.usageOut},` +
        `"inserted_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(m.createdAt))},` +
        `"fragments":[${frags}]` +
        '}');
      prevId = `${seq}`;
    }
    return '{' +
      `"id":${DeepSeekZipExport.q(s.id)},` +
      `"title":${DeepSeekZipExport.qn(s.title.length > 0 ? s.title : null)},` +
      `"pinned":${s.pinned},` +
      `"current_message_id":${seq},` +
      `"inserted_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(s.createdAt))},` +
      `"updated_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(s.updatedAt))},` +
      `"messages":[${msgs.join(',')}]` +
      '}';
  }

  private static messageFragments(m: ChatMessage, imageDir: string, seq: number): string[] {
    const out: string[] = [];
    if (m.role === 'user') {
      out.push(`{"type":"REQUEST","content":${DeepSeekZipExport.q(m.content)}}`);
    } else {
      if (m.cotSteps.length > 0) {
        let searchEmitted = false;
        for (const step of m.cotSteps) {
          if (step.kind === 'think') {
            out.push(`{"type":"THINK","content":${DeepSeekZipExport.q(step.text)},"elapsed_secs":null}`);
          } else if (step.kind === 'search' && !searchEmitted) {
            searchEmitted = true;
            out.push(DeepSeekZipExport.searchFragment(m.sources));
          } else if (step.kind === 'browse') {
            const first: SearchSource | null = m.sources.length > 0 ? m.sources[0] : null;
            out.push('{"type":"TOOL_OPEN","status":"FINISHED",' +
              `"url":${DeepSeekZipExport.qn(first !== null ? first.url : null)},` +
              `"title":${DeepSeekZipExport.qn(first !== null ? first.title : null)},` +
              '"snippet":null,"site_name":null,"published_at":null}');
          }
        }
      } else if (m.reasoning.length > 0) {
        out.push('{"type":"THINK","content":' + DeepSeekZipExport.q(m.reasoning) +
          `,"elapsed_secs":${m.thinkSeconds > 0 ? DeepSeekZipExport.n(m.thinkSeconds) : 'null'}}`);
      }
      if (m.sources.length > 0 && !out.some((x: string) => x.indexOf('"type":"TOOL_SEARCH"') >= 0)) {
        out.push(DeepSeekZipExport.searchFragment(m.sources));
      }
      out.push(`{"type":"RESPONSE","content":${DeepSeekZipExport.q(m.content)}}`);
    }
    if (m.attachments.length > 0) {
      const files: string[] = [];
      const dirName = imageDir.substring(imageDir.lastIndexOf('/chat_sessions/') + '/chat_sessions/'.length);
      for (const a of m.attachments) {
        const isImage = a.kind === 'image';
        let exportPath: string | null = null;
        let size = 0;
        if (isImage && a.uri.length > 0 && fs.accessSync(a.uri)) {
          const safe = DeepSeekZipExport.safeName(a.name);
          const dest = `${imageDir}/${safe}`;
          const src = fs.openSync(a.uri, fs.OpenMode.READ_ONLY);
          fs.copyFileSync(src.fd, dest);
          fs.closeSync(src);
          size = fs.statSync(dest).size;
          exportPath = `chat_sessions/${dirName}/${safe}`;
        }
        files.push('{' +
          `"id":${DeepSeekZipExport.q(`${seq}_${files.length}`)},` +
          `"file_name":${DeepSeekZipExport.q(a.name)},` +
          `"file_size":${DeepSeekZipExport.n(size)},` +
          '"token_usage":null,' +
          `"inserted_at":${DeepSeekZipExport.q(DeepSeekZipExport.iso(m.createdAt))},` +
          `"export_path":${DeepSeekZipExport.qn(exportPath)},` +
          `"is_image":${isImage},` +
          '"width":null,"height":null}');
      }
      out.push(`{"type":"FILE","files":[${files.join(',')}]}`);
    }
    return out;
  }

  private static searchFragment(sources: SearchSource[]): string {
    const results: string[] = [];
    for (const s of sources) {
      results.push('{' +
        `"url":${DeepSeekZipExport.q(s.url)},` +
        `"title":${DeepSeekZipExport.q(s.title)},` +
        `"snippet":${DeepSeekZipExport.q(s.snippet)},` +
        '"published_at":null,"site_name":null}');
    }
    return '{"type":"TOOL_SEARCH","queries":[],"results":[' + results.join(',') + '],"status":"FINISHED"}';
  }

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

  // ---------- 最小 ZIP 写入器（STORE，不压缩） ----------

  private static entriesCount: number = 0;

  private static zipDirectory(root: string, zipPath: string): number {
    const entries: string[] = [];
    const walk = (dir: string, prefix: string): void => {
      const names = fs.listFileSync(dir);
      for (const n of names) {
        const full = `${dir}/${n}`;
        if (fs.statSync(full).isDirectory()) {
          walk(full, prefix.length > 0 ? `${prefix}/${n}` : n);
        } else {
          entries.push(prefix.length > 0 ? `${prefix}/${n}` : n);
        }
      }
    };
    walk(root, '');
    DeepSeekZipExport.entriesCount = entries.length;
    if (taskpool.Task.isCanceled()) {
      throw new Error('导出已取消');
    }
    const f = fs.openSync(zipPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    let completed = false;
    try {
      let offset = 0;
      const central: Uint8Array[] = [];
      for (const name of entries) {
        if (taskpool.Task.isCanceled()) {
          throw new Error('导出已取消');
        }
        const data = DeepSeekZipExport.readAll(`${root}/${name}`);
        const crc = DeepSeekZipExport.crc32(data);
        const nameBytes = util.TextEncoder.create().encodeInto(name);
        const header = new Uint8Array(30 + nameBytes.length);
        const hv = new DataView(header.buffer);
        hv.setUint32(0, 0x04034b50, true);
        hv.setUint16(4, 10, true);
        hv.setUint16(6, 0, true);
        hv.setUint16(8, 0, true);
        hv.setUint16(10, 0, true);
        hv.setUint16(12, 0, true);
        hv.setUint32(14, crc, true);
        hv.setUint32(18, data.length, true);
        hv.setUint32(22, data.length, true);
        hv.setUint16(26, nameBytes.length, true);
        hv.setUint16(28, 0, true);
        header.set(nameBytes, 30);
        DeepSeekZipExport.write(f.fd, header);
        DeepSeekZipExport.write(f.fd, data);
        const cd = new Uint8Array(46 + nameBytes.length);
        const cv = new DataView(cd.buffer);
        cv.setUint32(0, 0x02014b50, true);
        cv.setUint16(4, 10, true);
        cv.setUint16(6, 10, true);
        cv.setUint16(8, 0, true);
        cv.setUint16(10, 0, true);
        cv.setUint16(12, 0, true);
        cv.setUint16(14, 0, true);
        cv.setUint32(16, crc, true);
        cv.setUint32(20, data.length, true);
        cv.setUint32(24, data.length, true);
        cv.setUint16(28, nameBytes.length, true);
        cv.setUint16(30, 0, true);
        cv.setUint16(32, 0, true);
        cv.setUint16(34, 0, true);
        cv.setUint16(36, 0, true);
        cv.setUint32(38, 0, true);
        cv.setUint32(42, offset, true);
        cd.set(nameBytes, 46);
        central.push(cd);
        offset += header.length + data.length;
      }
      let cdSize = 0;
      for (const cd of central) {
        DeepSeekZipExport.write(f.fd, cd);
        cdSize += cd.length;
      }
      const eocd = new Uint8Array(22);
      const ev = new DataView(eocd.buffer);
      ev.setUint32(0, 0x06054b50, true);
      ev.setUint16(8, central.length, true);
      ev.setUint16(10, central.length, true);
      ev.setUint32(12, cdSize, true);
      ev.setUint32(16, offset, true);
      DeepSeekZipExport.write(f.fd, eocd);
      completed = true;
    } finally {
      try {
        fs.closeSync(f);
      } catch (e) {
        console.warn(`知星轨 导出文件关闭失败: ${JSON.stringify(e)}`);
      }
      // 半成品清理放到页面主线程：公共目录 URI 需要在主线程走 FileManagerService。
    }
    return entries.length;
  }

  private static readAll(path: string): Uint8Array {
    const f = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const size = fs.statSync(f.fd).size;
    const buf = new ArrayBuffer(size);
    fs.readSync(f.fd, buf);
    fs.closeSync(f);
    return new Uint8Array(buf);
  }

  private static write(fd: number, data: Uint8Array): void {
    fs.writeSync(fd, data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength) as ArrayBuffer);
  }

  private static crcTable: Uint32Array | null = null;

  private static crc32(data: Uint8Array): number {
    if (DeepSeekZipExport.crcTable === null) {
      const table = new Uint32Array(256);
      for (let i = 0; i < 256; i++) {
        let c = i;
        for (let k = 0; k < 8; k++) {
          c = (c & 1) !== 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
        }
        table[i] = c >>> 0;
      }
      DeepSeekZipExport.crcTable = table;
    }
    let crc = 0xFFFFFFFF;
    for (let i = 0; i < data.length; i++) {
      crc = (DeepSeekZipExport.crcTable[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8)) >>> 0;
    }
    return (crc ^ 0xFFFFFFFF) >>> 0;
  }
}
