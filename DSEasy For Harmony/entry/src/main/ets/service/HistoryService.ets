import { picker, fileIo as fs, Environment, fileUri } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { ChatSession } from '../model/Models';

// 历史会话导入/导出：导出全部会话为 JSON 归档（不含 API Key 等私密配置），
// 导入校验结构后经 ChatSession.fromPlain 还原（zip 走 DeepSeekZipImport）。

// ---------- 归档结构 ----------

interface HistoryArchive {
  app?: string;
  version?: number;
  sessions?: object[];
}

export class HistoryService {
  // ---------- 导出：会话列表 → 用户选的 JSON 文件 ----------

  static async exportSessions(context: common.UIAbilityContext, sessions: ChatSession[]): Promise<string | null> {
    const d = new Date();
    const pad = (n: number): string => n.toString().padStart(2, '0');
    const name = `dseasy_history_${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}.json`;

    const docPicker = new picker.DocumentViewPicker(context);
    const opt = new picker.DocumentSaveOptions();
    opt.newFileNames = [name];
    const uris = await docPicker.save(opt);
    if (uris.length === 0) {
      return null;
    }
    const payload = JSON.stringify({
      app: 'dseasy',
      version: 1,
      exportedAt: Date.now(),
      sessions: sessions
    });
    const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    const buf = util.TextEncoder.create().encodeInto(payload);
    fs.writeSync(file.fd, buf.buffer as ArrayBuffer);
    fs.closeSync(file);
    return uris[0];
  }

  // ---------- 导入：用户选的文件 → 校验 → 会话列表 ----------

  static async pickArchiveFile(context: common.UIAbilityContext): Promise<string | null> {
    const docPicker = new picker.DocumentViewPicker(context);
    const opt = new picker.DocumentSelectOptions();
    opt.maxSelectNumber = 1;
    opt.selectMode = picker.DocumentSelectMode.FILE;
    opt.fileSuffixFilters = ['.json', '.zip'];
    // 默认打开「下载」，否则选择器停在空的「最近」页，用户以为读不到 zip。
    try {
      opt.defaultFilePathUri = fileUri.getUriFromPath(Environment.getUserDownloadDir());
    } catch (e) {
      console.warn(`知星轨 导入选择器默认目录设置失败 ${JSON.stringify(e)}`);
    }
    const uris = await docPicker.select(opt);
    return uris.length === 0 ? null : uris[0];
  }

  static async parseArchive(context: common.UIAbilityContext, uri: string): Promise<ChatSession[]> {
    // 坑：每处 openSync 都要配 closeSync，漏关会泄漏文件句柄
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    const stat = fs.statSync(file.fd);
    console.info(`知星轨 导入 文件大小=${(stat.size / 1024 / 1024).toFixed(2)}MB`);
    const buf = new ArrayBuffer(stat.size);
    fs.readSync(file.fd, buf);
    fs.closeSync(file);
    const text = util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(buf));

    const parsed = JSON.parse(text) as HistoryArchive;
    if (parsed.sessions === undefined || !Array.isArray(parsed.sessions)) {
      throw new Error('归档格式不正确：缺少 sessions 字段');
    }
    // 坑：必须经 fromPlain 还原成 @Observed 实例，裸对象塞进列表界面不会刷新
    const sessions: ChatSession[] = [];
    parsed.sessions.forEach((o: object) => {
      const s = ChatSession.fromPlain(o);
      if (s.id.length === 0) {
        s.id = `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
      }
      sessions.push(s);
    });
    return sessions;
  }
}
