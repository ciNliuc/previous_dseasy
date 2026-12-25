// Files API：图片/文档上传一次拿到 file_id，之后请求只发 id（失败返回 null，调用方退回内联 base64）。

import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Store } from './Store';
import { Constants } from '../common/Constants';

interface UploadResp {
  id?: string;
  type?: string;
  size_bytes?: number;
}

export class FileApi {
  // 坑：缺这个 beta 头会被服务端当成老接口拒绝
  private static readonly BETA: string = 'files-api-2025-04-14';

  private static filesUrl(): string {
    return `${Store.apiBase}${Constants.FILES}`;
  }

  private static asciiBytes(text: string): Uint8Array {
    const out = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) {
      out[i] = text.charCodeAt(i) & 0xff;
    }
    return out;
  }

  private static safeFileName(name: string): string {
    // 坑：文件名清洗必须保留扩展名，否则「完美.xlsx」会被当成 .jpg 上传、按错类型解析
    let out = '';
    const dot = name.lastIndexOf('.');
    const base = dot > 0 ? name.substring(0, dot) : name;
    const ext = dot > 0 ? name.substring(dot) : '';
    for (let i = 0; i < base.length; i++) {
      const c = base.charCodeAt(i);
      const safe = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
        || c === 95 || c === 45;
      out += safe ? base.charAt(i) : '_';
    }
    if (out.length === 0) {
      out = 'file';
    }
    return out + ext;
  }

  private static headers(): Record<string, string> {
    return {
      'x-api-key': Store.apiKey,
      'anthropic-version': '2023-06-01',
      'anthropic-beta': FileApi.BETA
    };
  }

  static async uploadDocument(path: string, fileName: string): Promise<string | null> {
    if (Store.apiKey.length === 0) {
      return null;
    }
    const ext = FileApi.extOf(fileName);
    const layout = ext === 'pdf' || ext === 'doc' || ext === 'docx'
      || ext === 'ppt' || ext === 'pptx';
    const purpose = layout ? 'rich_layout_recognition' : 'user_data';
    const limitMb = layout ? 64 : 32;
    let fd = -1;
    try {
      const stat = fs.statSync(path);
      if (stat.size <= 0 || stat.size > limitMb * 1024 * 1024) {
        console.info(`知星轨 文档上传跳过 体积异常 size=${stat.size} 上限=${limitMb}MB`);
        return null;
      }
      const buf = new ArrayBuffer(stat.size);
      fd = fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
      fs.readSync(fd, buf);
      fs.closeSync(fd);
      fd = -1;

      const boundary = `----DSeasyDoc${Date.now()}`;
      const safeName = FileApi.safeFileName(fileName);
      // 坑：purpose 必须排在 file 之前（服务端按出现顺序解析）
      const head = FileApi.asciiBytes(
        `--${boundary}\r\n` +
        `Content-Disposition: form-data; name="purpose"\r\n\r\n` +
        `${purpose}\r\n` +
        `--${boundary}\r\n` +
        `Content-Disposition: form-data; name="file"; filename="${safeName}"\r\n` +
        `Content-Type: application/octet-stream\r\n\r\n`);
      const tail = FileApi.asciiBytes(`\r\n--${boundary}--\r\n`);
      const multipart = new Uint8Array(head.length + buf.byteLength + tail.length);
      multipart.set(head, 0);
      multipart.set(new Uint8Array(buf), head.length);
      multipart.set(tail, head.length + buf.byteLength);

      const req = http.createHttp();
      try {
        const resp = await req.request(FileApi.filesUrl(), {
          method: http.RequestMethod.POST,
          header: {
            'x-api-key': Store.apiKey,
            'anthropic-version': '2023-06-01',
            'anthropic-beta': FileApi.BETA,
            'content-type': `multipart/form-data; boundary=${boundary}`
          },
          extraData: multipart.buffer,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 15000,
          readTimeout: 120000
        });
        const respBody = typeof resp.result === 'string' ? resp.result as string : '';
        if (resp.responseCode !== 200) {
          console.info(`知星轨 文档上传失败 code=${resp.responseCode} purpose=${purpose} body=${respBody.slice(0, 200)}`);
          return null;
        }
        const parsed = JSON.parse(respBody) as UploadResp;
        const id = parsed.id !== undefined ? parsed.id : '';
        if (id.length === 0) {
          console.info(`知星轨 文档上传无 id: ${respBody.slice(0, 200)}`);
          return null;
        }
        console.info(`知星轨 文档已上传 file_id=${id} purpose=${purpose} 体积=${Math.round(stat.size / 1024)}KB`);
        return id;
      } finally {
        req.destroy();
      }
    } catch (e) {
      console.info(`知星轨 文档上传异常 ${JSON.stringify(e)}`);
      return null;
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e) {
        }
      }
    }
  }

  private static extOf(name: string): string {
    const dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
  }

  static async uploadImage(path: string, fileName: string): Promise<string | null> {
    if (Store.apiKey.length === 0) {
      return null;
    }
    let fd = -1;
    try {
      const stat = fs.statSync(path);
      if (stat.size <= 0 || stat.size > 20 * 1024 * 1024) {
        console.info(`知星轨 图片上传跳过 体积异常 size=${stat.size}`);
        return null;
      }
      const buf = new ArrayBuffer(stat.size);
      fd = fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
      fs.readSync(fd, buf);
      fs.closeSync(fd);
      fd = -1;

      // 坑：鸿蒙 http.MultiFormData 实测被服务端判 400（Parsing multipart form failed），故按 RFC 7578 手拼
      const boundary = `----DSeasy${Date.now()}`;
      const safeName = FileApi.safeFileName(fileName);
      const head = FileApi.asciiBytes(
        `--${boundary}\r\n` +
        `Content-Disposition: form-data; name="file"; filename="${safeName}"\r\n` +
        `Content-Type: image/jpeg\r\n\r\n`);
      const tail = FileApi.asciiBytes(`\r\n--${boundary}--\r\n`);
      const multipart = new Uint8Array(head.length + buf.byteLength + tail.length);
      multipart.set(head, 0);
      multipart.set(new Uint8Array(buf), head.length);
      multipart.set(tail, head.length + buf.byteLength);

      const req = http.createHttp();
      try {
        const resp = await req.request(FileApi.filesUrl(), {
          method: http.RequestMethod.POST,
          header: {
            'x-api-key': Store.apiKey,
            'anthropic-version': '2023-06-01',
            'anthropic-beta': FileApi.BETA,
            'content-type': `multipart/form-data; boundary=${boundary}`
          },
          extraData: multipart.buffer,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 15000,
          readTimeout: 60000
        });
        const respBody = typeof resp.result === 'string' ? resp.result as string : '';
        if (resp.responseCode !== 200) {
          console.info(`知星轨 图片上传失败 code=${resp.responseCode} body=${respBody.slice(0, 160)}`);
          return null;
        }
        const parsed = JSON.parse(respBody) as UploadResp;
        const id = parsed.id !== undefined ? parsed.id : '';
        if (id.length === 0) {
          console.info(`知星轨 图片上传无 id: ${respBody.slice(0, 160)}`);
          return null;
        }
        console.info(`知星轨 图片已上传 file_id=${id} 体积=${Math.round(stat.size / 1024)}KB`);
        return id;
      } finally {
        req.destroy();
      }
    } catch (e) {
      const be = e as BusinessError;
      console.info(`知星轨 图片上传异常 code=${be.code} msg=${be.message}`);
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (ignore) {
        }
      }
      return null;
    }
  }

  static async deleteFile(fileId: string): Promise<void> {
    if (Store.apiKey.length === 0) {
      return;
    }
    if (fileId.length === 0) {
      return;
    }
    const req = http.createHttp();
    try {
      const resp = await req.request(`${FileApi.filesUrl()}/${fileId}`, {
        method: http.RequestMethod.DELETE,
        header: FileApi.headers(),
        connectTimeout: 15000,
        readTimeout: 30000
      });
      console.info(`知星轨 图片删除 code=${resp.responseCode} file_id=${fileId}`);
    } catch (e) {
      const be = e as BusinessError;
      console.info(`知星轨 图片删除异常 code=${be.code} msg=${be.message}`);
    } finally {
      req.destroy();
    }
  }
}
