import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { filePreview } from '@kit.PreviewKit';
import { cameraPicker, camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { FileApi } from './FileApi';
import { util } from '@kit.ArkTS';
import { Attachment } from '../model/Models';

// ---------- 分区一：常量与内部返回结构 ----------

class ImportResult {
  item: Attachment | null = null;
  error: string = '';
}

const TEXT_EXTS: string[] = [
  'txt', 'md', 'json', 'json5', 'csv', 'log',
  'ts', 'js', 'ets', 'py', 'java', 'c', 'cpp', 'h', 'hpp',
  'xml', 'yaml', 'yml', 'html', 'css', 'sh', 'sql', 'toml', 'ini'
];

const TEXT_LIMIT: number = 200 * 1024;

// 附件服务：从系统相机/相册/文件选择器取附件，拷入沙箱并做发送前预处理
// （文本内联；图片经 ImageKit 缩到 1600px/JPEG75 转 base64；文档上传 Files API）。
export class AttachmentService {
  // 读取本地文件后立刻返回，网络上传放后台；待发卡片不再被上传阻塞。
  private static uploads: Map<string, Promise<string | null>> = new Map();
  // ---------- 分区二：三个选择入口（相册 / 相机 / 文件） ----------

  static async pickImages(context: common.UIAbilityContext): Promise<Attachment[]> {
    const p = new photoAccessHelper.PhotoViewPicker();
    const opt = new photoAccessHelper.PhotoSelectOptions();
    opt.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
    opt.maxSelectNumber = 3;
    console.info('知星轨 打开相册选择器');
    const res = await p.select(opt);
    console.info(`知星轨 相册选择返回: ${res.photoUris.length} 项`);
    const out: Attachment[] = [];
    let lastErr: string = '';
    for (const uri of res.photoUris) {
      const r = await AttachmentService.importFile(context, uri, 'image');
      if (r.item !== null) {
        out.push(r.item);
      } else {
        lastErr = r.error;
      }
    }
    if (res.photoUris.length > 0 && out.length === 0) {
      throw new Error(`图片导入失败：${lastErr || '未知原因'}`);
    }
    return out;
  }

  static async pickFromCameraRaw(context: common.UIAbilityContext): Promise<string> {
    const profile: cameraPicker.PickerProfile = {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
    };
    console.info('知星轨 打开系统相机（拍照后进入编辑）');
    const res = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], profile);
    if (res === undefined || res === null) {
      throw new Error('系统相机未返回结果，当前设备可能没有可用的相机组件');
    }
    if (res.resultUri.length === 0) {
      return '';
    }
    return res.resultUri;
  }

  static async pickFromCamera(context: common.UIAbilityContext): Promise<Attachment[]> {
    // 坑：PickerProfile 必须对象字面量一次成形，new 出来的实例写 cameraPosition 会抛只读错误
    const profile: cameraPicker.PickerProfile = {
      cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
    };
    console.info('知星轨 打开系统相机');
    const res = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], profile);
    if (res === undefined || res === null) {
      throw new Error('系统相机未返回结果，当前设备可能没有可用的相机组件');
    }
    console.info(`知星轨 相机返回: code=${res.resultCode} 有图片=${res.resultUri.length > 0}`);
    if (res.resultUri.length === 0) {
      return [];
    }
    const r = await AttachmentService.importFile(context, res.resultUri, 'image');
    if (r.item === null) {
      throw new Error(`拍照导入失败：${r.error || '未知原因'}`);
    }
    console.info('知星轨 拍照图片已进入沙箱');
    return [r.item];
  }

  static async pickDocuments(context: common.UIAbilityContext): Promise<Attachment[]> {
    const p = new picker.DocumentViewPicker(context);
    const opt = new picker.DocumentSelectOptions();
    opt.maxSelectNumber = 3;
    const uris = await p.select(opt);
    const out: Attachment[] = [];
    let lastErr: string = '';
    for (const uri of uris) {
      const r = await AttachmentService.importFile(context, uri, 'file');
      if (r.item !== null) {
        out.push(r.item);
      } else {
        lastErr = r.error;
      }
    }
    if (uris.length > 0 && out.length === 0) {
      throw new Error(`文件导入失败：${lastErr || '未知原因'}`);
    }
    return out;
  }

  // ---------- 分区三：导入核心（把系统的临时文件搬进自家沙箱） ----------

  /** 图片和需走 Files API 的文档在本地导入完成后后台上传；不阻塞附件预览。 */
  static startUpload(a: Attachment): void {
    if (a.serverId.length > 0 || a.uri.length === 0) {
      return;
    }
    if (a.kind !== 'image' && (a.kind !== 'file' || a.text.length > 0)) {
      return;
    }
    AttachmentService.uploadTask(a).catch(() => {});
  }

  static async ensureUploaded(a: Attachment): Promise<boolean> {
    if (a.kind === 'file' && a.text.length > 0) {
      return true;
    }
    if (a.serverId.length > 0) {
      return true;
    }
    if (a.uri.length === 0) {
      return false;
    }
    if (a.kind !== 'image' && a.kind !== 'file') {
      return true;
    }
    const id = await AttachmentService.uploadTask(a);
    return a.serverId.length > 0 || id !== null;
  }

  private static uploadTask(a: Attachment): Promise<string | null> {
    const existing = AttachmentService.uploads.get(a.id);
    if (existing !== undefined) {
      return existing;
    }
    const work = new Promise<string | null>((resolve) => {
      // 先让待发卡片完成一帧渲染，再开始读文件/连网上传；避免导入结束时同步阻塞卡片出现。
      setTimeout(() => {
        const up = a.kind === 'image'
          ? FileApi.uploadImage(a.uri, a.name)
          : FileApi.uploadDocument(a.uri, a.name);
        up.then((id: string | null) => resolve(id)).catch(() => resolve(null));
      }, 100);
    });
    const task = work.then((id: string | null) => {
      if (id !== null && id.length > 0) {
        a.serverId = id;
      }
      return id;
    }).catch((e: Error) => {
      console.warn(`知星轨 附件后台上传失败 name=${a.name}: ${e.message}`);
      return null;
    });
    AttachmentService.uploads.set(a.id, task);
    task.then(() => {
      if (AttachmentService.uploads.get(a.id) === task) {
        AttachmentService.uploads.delete(a.id);
      }
    });
    return task;
  }

  /** 待发附件被移除时连仍在进行中的后台上传也一并清理，避免留下孤儿 file_id。 */
  static async discardUpload(a: Attachment): Promise<void> {
    const pending = AttachmentService.uploads.get(a.id);
    let uploaded = '';
    if (pending !== undefined) {
      const id = await pending;
      if (id !== null && a.serverId.length === 0) {
        uploaded = id;
      }
    }
    const id = a.serverId.length > 0 ? a.serverId : uploaded;
    if (id.length > 0) {
      a.serverId = '';
      await FileApi.deleteFile(id);
    }
  }

  private static previewMime(name: string): string {
    const ext = name.substring(name.lastIndexOf('.') + 1).toLowerCase();
    switch (ext) {
      case 'txt': case 'md': case 'json': case 'csv': case 'log': return 'text/plain';
      case 'pdf': return 'application/pdf';
      case 'doc': return 'application/msword';
      case 'docx': return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls': return 'application/vnd.ms-excel';
      case 'xlsx': return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt': return 'application/vnd.ms-powerpoint';
      case 'pptx': return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'ofd': return 'application/ofd';
      default: return 'application/octet-stream';
    }
  }

  static async previewFile(context: common.UIAbilityContext, a: Attachment): Promise<void> {
    if (a.uri.length === 0) {
      throw new Error('文件不在本机，无法预览');
    }
    const uri = a.uri.startsWith('file://') ? a.uri : fileUri.getUriFromPath(a.uri);
    const mime = AttachmentService.previewMime(a.name);
    const can = await filePreview.canPreview(context, uri);
    if (!can) {
      throw new Error('系统暂不支持预览此格式');
    }
    console.info(`知星轨 打开文件预览 name=${a.name} mime=${mime}`);
    await filePreview.openPreview(context, {
      title: a.name,
      uri: uri,
      mimeType: mime
    });
  }

  static async importLocalFile(context: common.UIAbilityContext, path: string): Promise<ImportResult> {
    return AttachmentService.importFile(context, path, 'image');
  }

  private static async importFile(context: common.UIAbilityContext, uri: string, kind: string): Promise<ImportResult> {
    const r = new ImportResult();
    let step = '获取文件名';
    try {
      const name = AttachmentService.fileName(uri);
      // 坑：用户也能从文件入口选到 png/jpg，此时 kind 传进来是 'file'，按扩展名纠正成图片走视觉链路
      if (kind === 'file' && AttachmentService.isImageFile(name)) {
        kind = 'image';
      }
      step = '创建目录';
      const dir = `${context.filesDir}/attachments`;
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      step = '打开源文件';
      // 坑：picker 的 uri 必须先 openSync 拿 fd 再 copyFileSync，直接传 uri 字符串报 13900002
      const srcFile = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      step = '拷贝文件';
      const dest = `${dir}/${Date.now()}_${name}`;
      try {
        await fs.copyFile(srcFile.fd, dest);
      } finally {
        fs.closeSync(srcFile);
      }

      step = '读取信息';
      const stat = fs.statSync(dest);
      const a = Attachment.create(kind, name, dest);
      if (kind === 'file' && stat.size <= TEXT_LIMIT && AttachmentService.isTextFile(name)) {
        a.text = AttachmentService.readText(dest, TEXT_LIMIT);
      }
      if (a.kind === 'image' || (a.kind === 'file' && a.text.length === 0)) {
        AttachmentService.startUpload(a);
      }
      r.item = a;
    } catch (e) {
      const be = e as BusinessError;
      r.error = (be !== null && be !== undefined && typeof be.code === 'number')
        ? `${step}出错，错误码 ${be.code}${be.message ? '，' + be.message : ''}`
        : `${step}出错，${e}`;
      console.error(`知星轨 附件导入失败: ${r.error} uri=${uri}`);
    }
    return r;
  }

  // ---------- 分区四：图片 → base64（发送前才做的压缩编码） ----------

  private static dataUrlCache: Map<string, string> = new Map();

  // 坑：必须先用 ImageKit 缩到 1600px/JPEG75 再转 base64，data url 前缀写死 jpeg，改成 png 要同步改
  static async readImageAsDataUrl(path: string): Promise<string | null> {
    const cached = AttachmentService.dataUrlCache.get(path);
    if (cached !== undefined) {
      return cached;
    }
    let imgSrc: image.ImageSource | null = null;
    let pm: image.PixelMap | null = null;
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      imgSrc = image.createImageSource(file.fd);
      fs.closeSync(file);
      pm = await imgSrc.createPixelMap({ desiredSize: { width: 1600, height: 1600 } });
      const packer = image.createImagePacker();
      const data = await packer.packToData(pm, { format: 'image/jpeg', quality: 75 });
      const b64 = new util.Base64Helper().encodeToStringSync(new Uint8Array(data));
      console.info(`知星轨 图片编码完成: ${(data.byteLength / 1024).toFixed(0)}KB`);
      const url = `data:image/jpeg;base64,${b64}`;
      if (AttachmentService.dataUrlCache.size > 20) {
        AttachmentService.dataUrlCache.clear();
      }
      AttachmentService.dataUrlCache.set(path, url);
      return url;
    } catch (e) {
      console.error(`知星轨 图片编码失败: ${JSON.stringify(e)}`);
      return null;
    } finally {
      // 坑：ImageKit 的 PixelMap/ImageSource 必须手动 release，否则内存泄漏
      if (pm !== null) {
        pm.release();
      }
      if (imgSrc !== null) {
        imgSrc.release();
      }
    }
  }

  // ---------- 分区五：三个小工具（读文本 / 还原文件名 / 判类型） ----------

  private static readText(path: string, limit: number): string {
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const stat = fs.statSync(path);
    const size = Math.min(stat.size, limit);
    const buf = new ArrayBuffer(size);
    fs.readSync(file.fd, buf);
    fs.closeSync(file);
    return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(new Uint8Array(buf));
  }

  private static fileName(uri: string): string {
    const parts = uri.split('/');
    const raw = parts[parts.length - 1];
    try {
      return decodeURIComponent(raw);
    } catch (e) {
      return raw;
    }
  }

  static isImageFile(name: string): boolean {
    const lower = name.toLowerCase();
    return lower.endsWith('.png') || lower.endsWith('.jpg') || lower.endsWith('.jpeg')
      || lower.endsWith('.webp') || lower.endsWith('.gif') || lower.endsWith('.bmp')
      || lower.endsWith('.heic') || lower.endsWith('.heif');
  }

  private static isTextFile(name: string): boolean {
    const ext = name.split('.').pop()?.toLowerCase() ?? '';
    return TEXT_EXTS.indexOf(ext) >= 0;
  }
}
