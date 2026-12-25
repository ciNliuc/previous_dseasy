import { ChatSession } from '../model/Models';

// 导入流程中转站：解析好的会话暂存于静态字段，确认页独立路由，聊天页 onPageShow 时执行导入。
// 坑：系统文件选择器关闭后页面状态刷新不可靠，靠页面 @State 分派会停在设置页或确认页一闪就没。
export class ImportFlow {
  static pending: ChatSession[] = [];
  static archiveBytes: number = 0;
  static archiveName: string = '';
  static mode: string = '';

  static questionCount(): number {
    let n = 0;
    for (const s of ImportFlow.pending) {
      for (const m of s.messages) {
        if (m.role === 'user') {
          n++;
        }
      }
    }
    return n;
  }

  static answerCount(): number {
    let n = 0;
    for (const s of ImportFlow.pending) {
      for (const m of s.messages) {
        if (m.role === 'assistant') {
          n++;
        }
      }
    }
    return n;
  }

  static attachmentCount(): number {
    let n = 0;
    for (const s of ImportFlow.pending) {
      for (const m of s.messages) {
        n += m.attachments.length;
      }
    }
    return n;
  }

  static sizeLabel(): string {
    const bytes = ImportFlow.archiveBytes;
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }

  static clear(): void {
    ImportFlow.pending = [];
    ImportFlow.archiveBytes = 0;
    ImportFlow.archiveName = '';
    ImportFlow.mode = '';
  }
}
