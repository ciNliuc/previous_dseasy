import { DeepSeekZipExport } from './DeepSeekZipExport';

// TaskPool 顶层并发函数：只传路径和 URI，避免把会话对象/大 JSON 跨线程序列化。
// ZIP 打包、逐条 CRC32、写目标文件都在子线程；完成后页面再清理临时目录。
@Concurrent
export function zipExportToUri(work: string, targetUri: string): number {
  return DeepSeekZipExport.zipWorkToUri(work, targetUri);
}
