import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { drawing } from '@kit.ArkGraphics2D';
import { display } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { camera } from '@kit.CameraKit';
import { faceDetector } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { compareLumaGrids } from './ProactiveEngine';

const LOG_DOMAIN = 0xD001;
const LOG_TAG = 'XiaoVision';

export type CameraFacing = 'front' | 'back';

export interface FaceGazeUpdate {
  detected: boolean;
  /** Normalized [-1, 1], positive = look right from user's perspective */
  normX: number;
  /** Normalized [-1, 1], positive = look down */
  normY: number;
  /** Bounding-box width relative to upright frame width [0, 1] */
  faceWidthRatio?: number;
}

interface RotationInfo {
  displayRot: number;
  rotation: number;
}

interface CapturedPixelMap {
  pm: image.PixelMap;
  rawW: number;
  rawH: number;
  rotation: number;
  displayRot: number;
}

interface LiveFrame {
  facing: CameraFacing;
  timestampMs: number;
  dataUrl: string;
}

/**
 * Dual-speed HarmonyOS 7 Vision Engine with Live Video-Call PiP Preview:
 * - Binds directly to XComponent displaySurfaceId when video-call PiP is visible (FaceTime-style live preview!)
 * - Falls back to a hidden ImageReceiver surface when running headless eye tracking
 * - Fast Eye (free NPU): CoreVisionKit faceDetector at ~2.2 fps for real-time LOOI eye contact
 * - Smart Eye (on-demand VLM): silent 640px JPEG snapshot from front (user + ahead) or back (rear)
 */
export class VisionService {
  private context?: common.UIAbilityContext;
  private cameraMgr?: camera.CameraManager;
  private receiver?: image.ImageReceiver;
  private displaySurfaceId: string = '';
  private surfaceId: string = '';
  private usingDisplaySurface: boolean = false;
  private cameraInput?: camera.CameraInput;
  private previewOutput?: camera.PreviewOutput;
  private session?: camera.PhotoSession;
  private activeFacing?: CameraFacing;
  private activeCameraOrientation: number = 0;

  private base64: util.Base64Helper = new util.Base64Helper();
  private detectorReady: boolean = false;
  private previewWanted: boolean = false;
  private trackingActive: boolean = false;
  private trackingBusy: boolean = false;
  private trackingTimer: number = -1;
  private frameReady: boolean = false;
  private onGazeCallback?: (update: FaceGazeUpdate) => void;
  private opLock: boolean = false;
  private liveFrames: LiveFrame[] = [];
  private liveBufferEnabled: boolean = false;
  private liveBufferBusy: boolean = false;
  private liveBufferTimer: number = -1;
  private liveWarmupTimer: number = -1;
  private liveIntervalMs: number = 1800;
  private liveFrameListener?: (facing: CameraFacing, base64Jpeg: string) => void;
  private sceneDiffListener?: (score: number, facing: CameraFacing) => void;
  private headingProvider?: () => number;
  private prevLumaGrid: number[] = [];
  private prevLumaFacing?: CameraFacing;

  private log(msg: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', msg);
  }

  public isTracking(): boolean {
    return this.trackingActive;
  }

  public isCameraOpen(): boolean {
    return !!this.session && this.surfaceId.length > 0;
  }

  public getActiveFacing(): CameraFacing {
    return this.activeFacing ?? 'front';
  }

  private async waitForFrameReady(timeoutMs: number): Promise<boolean> {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      if (this.frameReady) {
        return true;
      }
      await new Promise<void>((resolve) => {
        setTimeout(resolve, 40);
      });
    }
    return this.frameReady;
  }

  /**
   * Attach or clear the visible XComponent surface for live video-call PiP preview.
   */
  public async setDisplaySurface(
    context: common.UIAbilityContext | undefined,
    surfaceId: string,
    facing: CameraFacing = 'front'
  ): Promise<boolean> {
    const trimmed = surfaceId.trim();
    if (trimmed.length === 0) {
      this.displaySurfaceId = '';
      this.previewWanted = false;
      this.stopLiveFrameBuffer();
      if (this.opLock) {
        return true;
      }
      if (this.trackingActive && context) {
        return await this.openCamera(context, 'front');
      }
      await this.closeCamera();
      return true;
    }
    this.displaySurfaceId = trimmed;
    this.previewWanted = true;
    if (this.opLock) {
      return true;
    }
    if (context) {
      this.context = context;
      const ok = await this.openCamera(context, facing);
      if (ok) {
        this.startLiveFrameBuffer();
      }
      return ok;
    }
    return false;
  }

  public setLiveFrameListener(
    listener?: (facing: CameraFacing, base64Jpeg: string) => void,
    intervalMs: number = 1800
  ): void {
    this.liveFrameListener = listener;
    this.liveIntervalMs = Math.max(950, intervalMs);
    if (this.liveBufferEnabled) {
      this.startLiveFrameBuffer();
    }
  }

  public setSceneDiffListener(listener?: (score: number, facing: CameraFacing) => void): void {
    this.sceneDiffListener = listener;
  }

  public setHeadingProvider(provider?: () => number): void {
    this.headingProvider = provider;
  }

  private async sampleLumaGrid(pm: image.PixelMap): Promise<number[]> {
    try {
      const info = await pm.getImageInfo();
      const w = info.size.width;
      const h = info.size.height;
      if (w < 8 || h < 8) {
        return [];
      }
      const bytesPerPixel = 4;
      const rowBytes = w * bytesPerPixel;
      const buf = new ArrayBuffer(rowBytes * h);
      await pm.readPixelsToBuffer(buf);
      const data = new Uint8Array(buf);
      const grid: number[] = [];
      for (let gy = 0; gy < 8; gy++) {
        const y = Math.min(h - 1, Math.floor((gy + 0.5) * (h / 8)));
        for (let gx = 0; gx < 8; gx++) {
          const x = Math.min(w - 1, Math.floor((gx + 0.5) * (w / 8)));
          const idx = y * rowBytes + x * bytesPerPixel;
          // Standard BT.601 luma from RGBA/BGRA bytes (mean difference works symmetrically).
          const luma = Math.round(data[idx] * 0.299 + data[idx + 1] * 0.587 + data[idx + 2] * 0.114);
          grid.push(luma);
        }
      }
      return grid;
    } catch (_) {
      return [];
    }
  }

  /**
   * Stamp a subtle spatial bearing ruler ONLY onto the outgoing JPEG PixelMap
   * (keeps the user's live XComponent PiP preview untouched).
   * Eliminates front/back and left/right confusion inside multimodal VLMs.
   */
  private stampSpatialRuler(pm: image.PixelMap, width: number, height: number, facing: CameraFacing): void {
    if (width < 120 || height < 120) {
      return;
    }
    try {
      const canvas = new drawing.Canvas(pm);
      const barH = 26;
      const bgBrush = new drawing.Brush();
      bgBrush.setColor(150, 8, 12, 20);
      canvas.attachBrush(bgBrush);
      canvas.drawRect(0, 0, width, barH);
      canvas.detachBrush();

      const linePen = new drawing.Pen();
      linePen.setColor(165, 56, 229, 158);
      linePen.setStrokeWidth(1.5);
      canvas.attachPen(linePen);
      const midX = Math.floor(width / 2);
      const leftTickX = Math.floor(width * 0.2);
      const rightTickX = Math.floor(width * 0.8);
      canvas.drawLine(midX, barH, midX, barH + 10);
      canvas.drawLine(leftTickX, barH, leftTickX, barH + 7);
      canvas.drawLine(rightTickX, barH, rightTickX, barH + 7);
      canvas.detachPen();

      const heading = this.headingProvider ? Math.round(this.headingProvider()) : 0;
      const hdgText = heading === 0 ? '0' : (heading > 0 ? `+${heading}` : `${heading}`);
      const label = facing === 'back'
        ? `BACK(-Y)  <-R20 | 0 | L20->  HDG:${hdgText}`
        : `FRONT(+Y) <-L20 | 0 | R20->  HDG:${hdgText}`;

      const font = new drawing.Font();
      font.setSize(13);
      const textBrush = new drawing.Brush();
      textBrush.setColor(240, 240, 248, 255);
      canvas.attachBrush(textBrush);
      const blob = drawing.TextBlob.makeFromString(label, font, drawing.TextEncoding.TEXT_ENCODING_UTF8);
      canvas.drawTextBlob(blob, 10, 18);
      canvas.detachBrush();
    } catch (_) {
      // Never block snapshot capture if graphics overlay fails on any device variant.
    }
  }

  public startLiveFrameBuffer(): void {
    this.liveBufferEnabled = true;
    clearTimeout(this.liveWarmupTimer);
    clearInterval(this.liveBufferTimer);
    // Warm the ring buffer shortly after preview starts so the very first utterance has 0 ms capture delay.
    this.liveWarmupTimer = setTimeout(() => {
      this.captureLiveBufferTick();
    }, 450);
    this.liveBufferTimer = setInterval(() => {
      this.captureLiveBufferTick();
    }, this.liveIntervalMs);
  }

  public stopLiveFrameBuffer(): void {
    this.liveBufferEnabled = false;
    clearTimeout(this.liveWarmupTimer);
    clearInterval(this.liveBufferTimer);
    this.liveWarmupTimer = -1;
    this.liveBufferTimer = -1;
    this.liveFrames = [];
    this.prevLumaGrid = [];
    this.prevLumaFacing = undefined;
  }

  private async captureLiveBufferTick(): Promise<void> {
    if (!this.liveBufferEnabled || this.liveBufferBusy || this.opLock || this.trackingBusy ||
      !this.session || !this.frameReady || this.surfaceId.length === 0 || !this.activeFacing) {
      return;
    }
    this.liveBufferBusy = true;
    const facing = this.activeFacing;
    let pm: image.PixelMap | undefined;
    let packer: image.ImagePacker | undefined;
    try {
      const cap = await this.captureUprightPixelMap(facing);
      pm = cap.pm;
      const info = await pm.getImageInfo();
      const maxDim = Math.max(info.size.width, info.size.height);
      if (maxDim > 512) {
        const ratio = 512 / maxDim;
        await pm.scale(ratio, ratio);
      }
      const outInfo = await pm.getImageInfo();
      // Compute cheap 8x8 luma diff BEFORE stamping overlay so ruler text never pollutes motion diff.
      const grid = await this.sampleLumaGrid(pm);
      if (grid.length === 64) {
        if (this.prevLumaFacing === facing && this.prevLumaGrid.length === 64) {
          const score = compareLumaGrids(this.prevLumaGrid, grid);
          if (this.sceneDiffListener && score >= 0.08) {
            this.sceneDiffListener(score, facing);
          }
        }
        this.prevLumaGrid = grid;
        this.prevLumaFacing = facing;
      }
      this.stampSpatialRuler(pm, outInfo.size.width, outInfo.size.height, facing);
      packer = image.createImagePacker();
      const buf = await packer.packToData(pm, { format: 'image/jpeg', quality: 62 });
      if (this.activeFacing !== facing || !this.liveBufferEnabled) {
        return;
      }
      const b64 = this.base64.encodeToStringSync(new Uint8Array(buf));
      const frame: LiveFrame = {
        facing: facing,
        timestampMs: Date.now(),
        dataUrl: `data:image/jpeg;base64,${b64}`
      };
      const next = this.liveFrames.filter(f => f.facing === facing);
      next.push(frame);
      this.liveFrames = next.slice(-3);
      if (this.liveFrameListener) {
        this.liveFrameListener(facing, b64);
      }
    } catch (_) {
    } finally {
      if (packer) {
        packer.release().catch(() => {
        });
      }
      if (pm) {
        pm.release().catch(() => {
        });
      }
      this.liveBufferBusy = false;
    }
  }

  public getRecentFrames(facing: CameraFacing, count: number, maxAgeMs: number = 6500): string[] {
    const now = Date.now();
    const matching = this.liveFrames.filter(f => f.facing === facing && (now - f.timestampMs) <= maxAgeMs);
    if (matching.length === 0) {
      return [];
    }
    const start = Math.max(0, matching.length - count);
    return matching.slice(start).map(f => f.dataUrl);
  }

  /**
   * Instant 0 ms retrieval from the live video-call ring buffer when fresh frames match the target lens;
   * otherwise falls back to a fresh silent snapshot.
   */
  public async getOrCaptureFrames(
    context: common.UIAbilityContext,
    facing: CameraFacing,
    count: number = 1
  ): Promise<string[]> {
    const wanted = Math.max(1, Math.min(2, count));
    const maxAge = wanted > 1 ? 7500 : 3500;
    const cached = this.getRecentFrames(facing, wanted, maxAge);
    if (cached.length >= wanted) {
      this.log(`LiveBuffer hit facing=${facing} frames=${cached.length}`);
      return cached;
    }
    const fresh = await this.captureSnapshotDataUrl(context, facing);
    if (!fresh) {
      return cached;
    }
    if (wanted > 1 && cached.length > 0) {
      return [cached[cached.length - 1], fresh];
    }
    return [fresh];
  }

  public async switchFacing(context: common.UIAbilityContext, facing: CameraFacing): Promise<boolean> {
    if (this.opLock) {
      return false;
    }
    this.opLock = true;
    try {
      this.context = context;
      const ok = await this.openCamera(context, facing);
      if (ok && this.liveBufferEnabled) {
        clearTimeout(this.liveWarmupTimer);
        this.liveWarmupTimer = setTimeout(() => {
          this.captureLiveBufferTick();
        }, 450);
      }
      return ok;
    } finally {
      this.opLock = false;
    }
  }

  private async ensureDetector(): Promise<boolean> {
    if (this.detectorReady) {
      return true;
    }
    try {
      const ok = await faceDetector.init();
      this.detectorReady = ok;
      this.log(`faceDetector.init() => ${ok}`);
      return ok;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`faceDetector.init failed: ${err.code ?? ''} ${err.message}`);
      return false;
    }
  }

  private pickPreviewProfile(cap: camera.CameraOutputCapability, preferHd: boolean): camera.Profile | undefined {
    const profiles = cap.previewProfiles;
    if (!profiles || profiles.length === 0) {
      return undefined;
    }
    const targetW = preferHd ? 960 : 640;
    const targetH = preferHd ? 720 : 480;
    let best: camera.Profile | undefined;
    let bestScore = Number.MAX_SAFE_INTEGER;
    for (let i = 0; i < profiles.length; i++) {
      const p = profiles[i];
      if (p.format !== camera.CameraFormat.CAMERA_FORMAT_YUV_420_SP) {
        continue;
      }
      const score = Math.abs(p.size.width - targetW) + Math.abs(p.size.height - targetH);
      if (score < bestScore) {
        bestScore = score;
        best = p;
      }
    }
    return best ?? profiles[0];
  }

  private async openCamera(context: common.UIAbilityContext, facing: CameraFacing): Promise<boolean> {
    const wantDisplay = this.displaySurfaceId.length > 0;
    if (this.session && this.activeFacing === facing &&
      this.usingDisplaySurface === wantDisplay && this.surfaceId.length > 0) {
      return true;
    }
    await this.closeCamera();
    this.liveFrames = [];
    this.prevLumaGrid = [];
    this.prevLumaFacing = undefined;
    this.context = context;
    this.frameReady = false;

    try {
      const mgr = this.cameraMgr ?? camera.getCameraManager(context);
      this.cameraMgr = mgr;
      const devices = mgr.getSupportedCameras();
      const targetPos = facing === 'front'
        ? camera.CameraPosition.CAMERA_POSITION_FRONT
        : camera.CameraPosition.CAMERA_POSITION_BACK;
      const device = devices.find(d => d.cameraPosition === targetPos) ?? devices[0];
      if (!device) {
        this.log('No supported camera found');
        return false;
      }

      const cap = mgr.getSupportedOutputCapability(device, camera.SceneMode.NORMAL_PHOTO);
      const profile = this.pickPreviewProfile(cap, wantDisplay);
      if (!profile) {
        this.log('No preview profile available');
        return false;
      }

      let targetSurfaceId = '';
      if (wantDisplay) {
        targetSurfaceId = this.displaySurfaceId;
        this.usingDisplaySurface = true;
        this.frameReady = true;
      } else {
        const receiver = image.createImageReceiver(
          { width: profile.size.width, height: profile.size.height },
          image.ImageFormat.JPEG,
          2
        );
        this.receiver = receiver;
        receiver.on('imageArrival', () => {
          this.frameReady = true;
          receiver.readNextImage((err: BusinessError, nextImg: image.Image) => {
            if (!err && nextImg) {
              nextImg.release().catch(() => {
              });
            }
          });
        });
        targetSurfaceId = await receiver.getReceivingSurfaceId();
        this.usingDisplaySurface = false;
      }
      this.surfaceId = targetSurfaceId;

      const input = mgr.createCameraInput(device);
      this.cameraInput = input;
      await input.open();

      const preview = mgr.createPreviewOutput(profile, targetSurfaceId);
      this.previewOutput = preview;

      const session = mgr.createSession(camera.SceneMode.NORMAL_PHOTO) as camera.PhotoSession;
      this.session = session;
      session.beginConfig();
      session.addInput(input);
      session.addOutput(preview);
      await session.commitConfig();
      await session.start();
      this.activeFacing = facing;
      this.activeCameraOrientation = device.cameraOrientation;
      let rot = -1;
      try {
        const dispRot = display.getDefaultDisplaySync().rotation * 90;
        rot = preview.getPreviewRotation(dispRot);
      } catch (_) {
      }
      this.log(`Camera opened facing=${facing} display=${wantDisplay} ${profile.size.width}x${profile.size.height} camOri=${device.cameraOrientation} previewRot=${rot}`);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`openCamera(${facing}) failed: ${err.code ?? ''} ${err.message}`);
      await this.closeCamera();
      return false;
    }
  }

  private async closeCamera(): Promise<void> {
    const s = this.session;
    this.session = undefined;
    if (s) {
      try {
        await s.stop();
      } catch (_) {
      }
      try {
        await s.release();
      } catch (_) {
      }
    }
    const p = this.previewOutput;
    this.previewOutput = undefined;
    if (p) {
      try {
        await p.release();
      } catch (_) {
      }
    }
    const inp = this.cameraInput;
    this.cameraInput = undefined;
    if (inp) {
      try {
        await inp.close();
      } catch (_) {
      }
    }
    const r = this.receiver;
    this.receiver = undefined;
    if (r) {
      try {
        r.off('imageArrival');
        await r.release();
      } catch (_) {
      }
    }
    this.surfaceId = '';
    this.usingDisplaySurface = false;
    this.activeFacing = undefined;
    this.activeCameraOrientation = 0;
    this.frameReady = false;
  }

  private resolveUprightRotation(facing: CameraFacing): RotationInfo {
    let displayRot = 0;
    try {
      displayRot = display.getDefaultDisplaySync().rotation * 90;
    } catch (_) {
      displayRot = 0;
    }
    let rotation = facing === 'front' ? 270 : 90;
    if (this.activeCameraOrientation === 90 || this.activeCameraOrientation === 180 ||
      this.activeCameraOrientation === 270 || this.activeCameraOrientation === 0) {
      rotation = this.activeCameraOrientation;
    }
    if (this.previewOutput) {
      try {
        const apiRot = this.previewOutput.getPreviewRotation(displayRot);
        if (apiRot === 0 || apiRot === 90 || apiRot === 180 || apiRot === 270) {
          rotation = apiRot;
        }
      } catch (_) {
      }
    }
    // HarmonyOS CameraKit front-camera correction when screen is rotated 90/270 deg.
    if (facing === 'front' && (displayRot === 90 || displayRot === 270)) {
      rotation = (rotation + 180) % 360;
    }
    return { displayRot: displayRot, rotation: rotation };
  }

  /**
   * Capture an upright PixelMap from the active Surface WITHOUT using
   * createPixelMapFromSurfaceWithTransformation(..., true), which applies the
   * Surface transform in reverse direction and flips front-camera frames 180° upside down
   * on HarmonyOS portrait devices (e.g. Pura 70 Ultra: 270° reversed -> 90°).
   */
  private async captureUprightPixelMap(facing: CameraFacing): Promise<CapturedPixelMap> {
    const pm = await image.createPixelMapFromSurface(this.surfaceId);
    const rawInfo = await pm.getImageInfo();
    const rotInfo = this.resolveUprightRotation(facing);
    if (rotInfo.rotation !== 0) {
      await pm.rotate(rotInfo.rotation);
    }
    return {
      pm: pm,
      rawW: rawInfo.size.width,
      rawH: rawInfo.size.height,
      rotation: rotInfo.rotation,
      displayRot: rotInfo.displayRot
    };
  }

  public async startFaceTracking(
    context: common.UIAbilityContext,
    onGaze: (update: FaceGazeUpdate) => void
  ): Promise<boolean> {
    this.onGazeCallback = onGaze;
    this.trackingActive = true;
    const detOk = await this.ensureDetector();
    if (!detOk) {
      this.log('faceDetector unavailable; tracking disabled');
      this.trackingActive = false;
      return false;
    }
    const camOk = await this.openCamera(context, this.activeFacing ?? 'front');
    if (!camOk) {
      this.trackingActive = false;
      return false;
    }

    clearInterval(this.trackingTimer);
    this.trackingTimer = setInterval(() => {
      this.runTrackingTick();
    }, 450);
    return true;
  }

  private async runTrackingTick(): Promise<void> {
    if (!this.trackingActive || this.trackingBusy || this.opLock || !this.frameReady ||
      this.surfaceId.length === 0 || this.activeFacing !== 'front') {
      return;
    }
    this.trackingBusy = true;
    let pm: image.PixelMap | undefined;
    try {
      const cap = await this.captureUprightPixelMap('front');
      pm = cap.pm;
      const info = await pm.getImageInfo();
      const faces = await faceDetector.detect({ pixelMap: pm });
      if (faces.length > 0 && info.size.width > 0 && info.size.height > 0) {
        const rect = faces[0].rect;
        const cx = rect.left + rect.width * 0.5;
        const cy = rect.top + rect.height * 0.5;
        // Raw front buffer is un-mirrored, so invert X so screen eyes follow user naturally like a mirror.
        const rawX = -((cx / info.size.width - 0.5) * 2.0);
        const rawY = (cy / info.size.height - 0.5) * 2.0;
        this.onGazeCallback?.({
          detected: true,
          normX: Math.max(-1, Math.min(1, rawX)),
          normY: Math.max(-1, Math.min(1, rawY)),
          faceWidthRatio: Math.max(0, Math.min(1, rect.width / info.size.width))
        });
      } else {
        this.onGazeCallback?.({ detected: false, normX: 0, normY: 0 });
      }
    } catch (_) {
    } finally {
      if (pm) {
        pm.release().catch(() => {
        });
      }
      this.trackingBusy = false;
    }
  }

  public async stopFaceTracking(): Promise<void> {
    this.trackingActive = false;
    clearInterval(this.trackingTimer);
    this.trackingTimer = -1;
    this.onGazeCallback?.({ detected: false, normX: 0, normY: 0 });
    // Keep live video PiP camera open if call mode preview is active!
    if (!this.previewWanted) {
      await this.closeCamera();
    }
  }

  public async captureSnapshotDataUrl(
    context: common.UIAbilityContext,
    facing: CameraFacing
  ): Promise<string | undefined> {
    if (this.opLock) {
      return undefined;
    }
    this.opLock = true;
    const prevTracking = this.trackingActive;
    const prevPreview = this.previewWanted;
    const prevFacing = this.activeFacing;
    let pm: image.PixelMap | undefined;
    let packer: image.ImagePacker | undefined;

    try {
      const needSwitch = this.activeFacing !== facing || !this.session;
      const ok = await this.openCamera(context, facing);
      if (!ok || this.surfaceId.length === 0) {
        this.log(`captureSnapshot(${facing}) aborted: openCamera failed`);
        return undefined;
      }
      if (!this.usingDisplaySurface) {
        await this.waitForFrameReady(900);
      }
      await new Promise<void>((resolve) => {
        setTimeout(resolve, needSwitch ? 700 : 120);
      });

      const cap = await this.captureUprightPixelMap(facing);
      pm = cap.pm;

      const info = await pm.getImageInfo();
      const maxDim = Math.max(info.size.width, info.size.height);
      if (maxDim > 640) {
        const ratio = 640 / maxDim;
        await pm.scale(ratio, ratio);
      }

      const outInfo = await pm.getImageInfo();
      this.stampSpatialRuler(pm, outInfo.size.width, outInfo.size.height, facing);
      packer = image.createImagePacker();
      const buf = await packer.packToData(pm, { format: 'image/jpeg', quality: 68 });
      const b64 = this.base64.encodeToStringSync(new Uint8Array(buf));
      this.log(`Snapshot ok facing=${facing} camOri=${this.activeCameraOrientation} dispRot=${cap.displayRot} rot=${cap.rotation} raw=${cap.rawW}x${cap.rawH} out=${outInfo.size.width}x${outInfo.size.height} bytes=${buf.byteLength}`);
      return `data:image/jpeg;base64,${b64}`;
    } catch (error) {
      const err = error as BusinessError;
      this.log(`captureSnapshot(${facing}) failed: ${err.code ?? ''} ${err.message}`);
      return undefined;
    } finally {
      if (packer) {
        packer.release().catch(() => {
        });
      }
      if (pm) {
        pm.release().catch(() => {
        });
      }
      if ((prevTracking || prevPreview) && prevFacing && facing !== prevFacing) {
        await this.openCamera(context, prevFacing);
      } else if (!prevTracking && !prevPreview) {
        await this.closeCamera();
      }
      this.opLock = false;
    }
  }

  public shutdown(): void {
    this.previewWanted = false;
    this.displaySurfaceId = '';
    this.stopLiveFrameBuffer();
    this.stopFaceTracking().catch(() => {
    });
    this.closeCamera().catch(() => {
    });
    if (this.detectorReady) {
      this.detectorReady = false;
      faceDetector.release().catch(() => {
      });
    }
  }
}
