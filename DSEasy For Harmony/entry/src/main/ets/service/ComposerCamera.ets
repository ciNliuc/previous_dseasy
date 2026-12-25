import { camera } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { display } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

// 内嵌相机（崭新布局）：CameraKit 取景会话（选 profile、预览、拍照、释放），仅在使用时占用镜头。
export class ComposerCamera {
  private input?: camera.CameraInput;
  private preview?: camera.PreviewOutput;
  private output?: camera.PhotoOutput;
  private session?: camera.PhotoSession;
  private running: boolean = false;
  private closed: boolean = false;
  private shooting: boolean = false;
  canFlip: boolean = false;
  canFlash: boolean = false;
  front: boolean = false;
  private zoomMin: number = 1;
  private zoomMax: number = 1;
  private zoomRatio: number = 1;
  onPhoto: (path: string) => void = () => {};
  onFailure: () => void = () => {};

  private profile(profiles: camera.Profile[], format: camera.CameraFormat, target: number): camera.Profile {
    const preferred = profiles.filter((p: camera.Profile) => p.format === format);
    // 模拟器的预览可能只有 RGBA，预览表面可直接接收设备声明的其它格式。
    const candidates = preferred.length > 0 ? preferred :
      profiles.filter((p: camera.Profile) => p.format === camera.CameraFormat.CAMERA_FORMAT_RGBA_8888);
    if (candidates.length === 0) {
      throw new Error('No compatible camera profile');
    }
    let best = candidates[0];
    let score = Number.MAX_VALUE;
    for (const p of candidates) {
      const w = Math.max(p.size.width, p.size.height);
      const h = Math.min(p.size.width, p.size.height);
      const cost = Math.abs(w / h - 4 / 3) * 10 + Math.abs(Math.log(w / target));
      if (cost < score) {
        score = cost;
        best = p;
      }
    }
    return best;
  }

  async open(manager: camera.CameraManager, surface: string, front: boolean, dir: string): Promise<void> {
    const devices = manager.getSupportedCameras();
    const rear = devices.find((d: camera.CameraDevice) =>
      d.cameraPosition === camera.CameraPosition.CAMERA_POSITION_BACK);
    const selfie = devices.find((d: camera.CameraDevice) =>
      d.cameraPosition === camera.CameraPosition.CAMERA_POSITION_FRONT);
    this.canFlip = !!rear && !!selfie;
    const device = (front ? selfie : rear) ?? devices[0];
    if (!device) {
      throw new Error('No camera');
    }
    this.front = device.cameraPosition === camera.CameraPosition.CAMERA_POSITION_FRONT;
    const mode = camera.SceneMode.NORMAL_PHOTO;
    const caps = manager.getSupportedOutputCapability(device, mode);
    const preview = this.profile(caps.previewProfiles, camera.CameraFormat.CAMERA_FORMAT_YUV_420_SP, 1440);
    const still = this.profile(caps.photoProfiles, camera.CameraFormat.CAMERA_FORMAT_JPEG, 3264);
    this.input = manager.createCameraInput(device);
    await this.input.open();
    if (this.closed) {
      return;
    }
    this.preview = manager.createPreviewOutput(preview, surface);
    this.preview.on('error', () => this.fail());
    this.output = manager.createPhotoOutput(still);
    this.output.on('photoAvailable', (err: BusinessError, photo: camera.Photo) => {
      if ((err && err.code !== 0) || !photo) {
        if (photo) {
          photo.release().catch(() => {});
        }
        this.fail();
        return;
      }
      this.receive(photo, dir, still);
    });
    this.output.on('error', () => this.fail());
    const session = manager.createSession<camera.PhotoSession>(mode);
    this.session = session;
    session.beginConfig();
    session.addInput(this.input);
    session.addOutput(this.preview);
    session.addOutput(this.output);
    await session.commitConfig();
    if (this.closed) {
      return;
    }
    this.refreshPreviewRotation();
    await session.start();
    console.info('知星轨 内嵌相机 已开启' + (this.front ? '前摄' : '后摄'));
    this.running = true;
    try {
      const range = session.getZoomRatioRange();
      if (range && range.length >= 2) {
        this.zoomMin = range[0];
        this.zoomMax = range[1];
        this.zoomRatio = session.getZoomRatio();
      }
    } catch (_) {
      this.zoomMin = 1;
      this.zoomMax = 1;
      this.zoomRatio = 1;
    }
    try {
      this.canFlash = session.hasFlash() && session.isFlashModeSupported(camera.FlashMode.FLASH_MODE_OPEN)
        && session.isFlashModeSupported(camera.FlashMode.FLASH_MODE_CLOSE);
      if (this.canFlash) {
        this.flash(false);
      }
    } catch (_) {
      this.canFlash = false;
    }
    try {
      if (session.isFocusModeSupported(camera.FocusMode.FOCUS_MODE_CONTINUOUS_AUTO)) {
        session.setFocusMode(camera.FocusMode.FOCUS_MODE_CONTINUOUS_AUTO);
      }
    } catch (_) {
    }
  }

  refreshPreviewRotation(): void {
    if (!this.preview) {
      return;
    }
    try {
      const displayRotation = display.getDefaultDisplaySync().rotation * 90;
      const rotation = this.preview.getPreviewRotation(displayRotation);
      this.preview.setPreviewRotation(rotation);
      console.info(`知星轨 内嵌相机 预览方向 显示=${displayRotation} 设置=${rotation}`);
    } catch (error) {
      console.warn(`知星轨 内嵌相机 刷新预览方向失败: ${(error as Error).message}`);
    }
  }

  currentZoom(): number {
    return this.zoomRatio;
  }

  /** 按倍率缩放（自动夹在设备支持的范围里）；返回实际生效倍率。 */
  setZoom(ratio: number): number {
    let target = Math.max(this.zoomMin, Math.min(this.zoomMax, ratio));
    if (!isFinite(target)) {
      target = this.zoomRatio;
    }
    try {
      this.session?.setZoomRatio(target);
      this.zoomRatio = target;
    } catch (_) {
    }
    return this.zoomRatio;
  }

  zoomRange(): number[] {
    return [this.zoomMin, this.zoomMax];
  }

  flash(on: boolean): void {
    this.session?.setFlashMode(on ? camera.FlashMode.FLASH_MODE_OPEN : camera.FlashMode.FLASH_MODE_CLOSE);
  }

  async capture(deviceDegree: number = -1): Promise<void> {
    if (!this.output || !this.running || this.closed || this.shooting) {
      return;
    }
    this.shooting = true;
    const setting: camera.PhotoCaptureSetting = { quality: camera.QualityLevel.QUALITY_LEVEL_HIGH };
    try {
      const degree = deviceDegree >= 0 ? deviceDegree : display.getDefaultDisplaySync().rotation * 90;
      setting.rotation = this.output.getPhotoRotation(degree);
      console.info(`知星轨 内嵌相机 拍照方向 设备=${Math.round(degree)} 设置=${setting.rotation}`);
    } catch (_) {
    }
    try {
      await this.output.capture(setting);
    } catch (error) {
      console.warn('知星轨 内嵌相机拍摄失败 ' + (error as Error).message);
      this.fail();
    }
  }

  private fail(): void {
    if (!this.closed) {
      this.closed = true;
      this.shooting = false;
      this.onFailure();
    }
  }

  private async receive(photo: camera.Photo, dir: string, profile: camera.Profile): Promise<void> {
    try {
      const part = await photo.main.getComponent(image.ComponentType.JPEG);
      let bytes = part.byteBuffer;
      const header = new Uint8Array(bytes, 0, 2);
      if (profile.format === camera.CameraFormat.CAMERA_FORMAT_RGBA_8888 && (header[0] !== 255 || header[1] !== 216)) {
        if (bytes.byteLength !== profile.size.width * profile.size.height * 4) {
          throw new Error('Invalid RGBA frame');
        }
        const map = await image.createPixelMap(bytes, { size: profile.size, srcPixelFormat: image.PixelMapFormat.RGBA_8888 });
        const packer = image.createImagePacker();
        try {
          bytes = await packer.packToData(map, { format: 'image/jpeg', quality: 94 });
        } finally {
          await packer.release();
          await map.release();
        }
      }
      const jpeg = new Uint8Array(bytes, 0, 2);
      if (this.closed || !this.shooting || jpeg[0] !== 255 || jpeg[1] !== 216) {
        this.fail();
        return;
      }
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
      const path = dir + '/capture_' + Date.now() + '.jpg';
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
      try {
        const count = fs.writeSync(file.fd, bytes);
        if (count !== bytes.byteLength) {
          throw new Error('Incomplete JPEG');
        }
      } finally {
        fs.closeSync(file);
      }
      this.shooting = false;
      this.onPhoto(path);
    } catch (error) {
      console.warn('知星轨 内嵌相机拍摄失败 ' + (error as Error).message);
      this.fail();
    } finally {
      await photo.release().catch(() => {});
    }
  }

  cancel(): void {
    this.closed = true;
  }

  async release(): Promise<void> {
    this.cancel();
    if (this.running) {
      try { await this.session?.stop(); } catch (_) {}
    }
    try { await this.session?.release(); } catch (_) {}
    try { await this.preview?.release(); } catch (_) {}
    try { await this.output?.release(); } catch (_) {}
    try { await this.input?.close(); } catch (_) {}
    this.running = false;
  }
}
