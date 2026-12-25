package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.animation.*;
import android.app.*;
import android.content.*;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.provider.*;
import android.text.*;
import android.view.*;
import android.widget.*;

import androidx.camera.core.*;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.camera.view.PreviewView;
import androidx.core.content.FileProvider;

import com.dseasy.app.Ui.Glyph;

import org.json.*;

import java.io.*;
import java.util.*;

// The picker copies untrusted URIs into an app-only directory before display and sharing.
final class Media {
    final MainActivity a;
    final File dir;
    Chat target;
    File capture, export;
    ProcessCameraProvider camera;
    androidx.camera.core.Camera cameraRef;
    ImageCapture shutter;
    FrameLayout cameraPanel;
    boolean front, flash, options, closing;
    int savedOrientation, rotation;
    OrientationEventListener orientation;
    AnimatorSet animation;
    Runnable cleanup;

    Media(MainActivity a) {
        this.a = a;
        dir = new File(a.getFilesDir(), "media");
        dir.mkdirs();
    }

    void pick(int type) {
        target = a.current;
        if (type == 1) {
            if (a.checkSelfPermission(android.Manifest.permission.CAMERA)
                    != PackageManager.PERMISSION_GRANTED) {
                a.requestPermissions(new String[] {android.Manifest.permission.CAMERA}, 80);
                return;
            }
            if (a.modern) {
                camera();
                return;
            }
            capture = new File(dir, UUID.randomUUID() + ".jpg");
            Uri uri = FileProvider.getUriForFile(a, a.getPackageName() + ".files", capture);
            launch(
                    new Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                            .putExtra(MediaStore.EXTRA_OUTPUT, uri)
                            .addFlags(
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                                            | Intent.FLAG_GRANT_READ_URI_PERMISSION),
                    71);
        } else {
            Intent i =
                    type == 0 && Build.VERSION.SDK_INT >= 33
                            ? new Intent(MediaStore.ACTION_PICK_IMAGES)
                                    .setType("image/*")
                                    .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, 9)
                            : new Intent(Intent.ACTION_OPEN_DOCUMENT)
                                    .addCategory(Intent.CATEGORY_OPENABLE)
                                    .setType(type == 0 ? "image/*" : "*/*")
                                    .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            launch(i, 70);
        }
    }

    void launch(Intent i, int req) {
        try {
            a.startActivityForResult(i, req);
        } catch (Exception e) {
            a.toast("设备没有可用的处理应用");
        }
    }

    void result(int req, Intent intent) {
        if (req == 71 && capture != null) {
            add(target, Uri.fromFile(capture), capture);
            return;
        }
        if (intent == null) return;
        if (req == 70) {
            ClipData clip = intent.getClipData();
            if (clip != null)
                for (int i = 0; i < Math.min(9, clip.getItemCount()); i++)
                    add(target, clip.getItemAt(i).getUri(), null);
            else if (intent.getData() != null) add(target, intent.getData(), null);
        } else if (req == 72 && export != null) {
            File file = export;
            IO.execute(
                    () -> {
                        try (InputStream in = new FileInputStream(file);
                                OutputStream out =
                                        a.getContentResolver().openOutputStream(intent.getData())) {
                            DeepSeek.copy(in, out, 32L << 20);
                            a.ui.post(() -> a.toast("图片已保存"));
                        } catch (Exception e) {
                            a.ui.post(() -> a.toast("保存失败"));
                        }
                    });
        }
    }

    File file(JSONObject item) {
        return new File(dir, item.optString("file"));
    }

    void add(Chat chat, Uri uri, File source) {
        IO.execute(
                () -> {
                    try {
                        String
                                mime =
                                        source == null
                                                ? a.getContentResolver().getType(uri)
                                                : "image/jpeg",
                                name = "照片.jpg";
                        if (mime == null) mime = "application/octet-stream";
                        if (source == null) {
                            if (!"content".equals(uri.getScheme())) throw new IOException();
                            name = "附件";
                            try (Cursor cursor =
                                    a.getContentResolver()
                                            .query(
                                                    uri,
                                                    new String[] {OpenableColumns.DISPLAY_NAME},
                                                    null,
                                                    null,
                                                    null)) {
                                if (cursor != null && cursor.moveToFirst())
                                    name = cursor.getString(0);
                            }
                        }
                        File dst =
                                new File(
                                        dir,
                                        UUID.randomUUID()
                                                + (mime.startsWith("image/") ? ".jpg" : ".dat"));
                        if (mime.startsWith("image/")) {
                            ImageDecoder.Source image =
                                    source == null
                                            ? ImageDecoder.createSource(a.getContentResolver(), uri)
                                            : ImageDecoder.createSource(source);
                            Bitmap bitmap = decode(image, 2048);
                            try (FileOutputStream out = new FileOutputStream(dst)) {
                                bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out);
                            }
                            bitmap.recycle();
                            mime = "image/jpeg";
                            if (source != null) source.delete();
                        } else {
                            try (InputStream in = a.getContentResolver().openInputStream(uri);
                                    OutputStream out = new FileOutputStream(dst)) {
                                DeepSeek.copy(in, out, 32L << 20);
                            } catch (Exception e) {
                                dst.delete();
                                throw e;
                            }
                        }
                        JSONObject item = obj("file", dst.getName(), "name", name, "mime", mime);
                        a.ui.post(
                                () -> {
                                    chat.files.add(item);
                                    if (chat == a.current) {
                                        a.composer.attachments();
                                        if (item.optString("mime").startsWith("image/"))
                                            a.composer.suggest(item);
                                        a.bottom();
                                    }
                                });
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("无法读取附件，请检查文件大小和格式"));
                    }
                });
    }

    static Bitmap decode(ImageDecoder.Source source, int max) throws IOException {
        return ImageDecoder.decodeBitmap(
                source,
                (d, info, s) -> {
                    d.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);
                    var dim = info.getSize();
                    float scale =
                            Math.min(1f, max / (float) Math.max(dim.getWidth(), dim.getHeight()));
                    d.setTargetSize(
                            Math.max(1, Math.round(scale * dim.getWidth())),
                            Math.max(1, Math.round(scale * dim.getHeight())));
                });
    }

    final android.util.LruCache<String, Bitmap> thumbs = new android.util.LruCache<>(24);

    View tile(JSONObject item, boolean pending) {
        File file = file(item);
        if (item.optString("mime").startsWith("image/")) {
            ImageView iv = new ImageView(a);
            iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
            iv.setMinimumWidth(a.dp(pending ? 62 : 118));
            iv.setMaxWidth(a.dp(pending ? 72 : 180));
            iv.setAdjustViewBounds(true);
            iv.setContentDescription("查看图片");
            iv.setBackground(a.round(a.gray, 14));
            iv.setClipToOutline(true);
            Bitmap cached = thumbs.get(file.getName());
            if (cached != null) iv.setImageBitmap(cached);
            else
                IO.execute(
                        () -> {
                            try {
                                Bitmap b = decode(ImageDecoder.createSource(file), 440);
                                thumbs.put(file.getName(), b);
                                a.ui.post(() -> iv.setImageBitmap(b));
                            } catch (Exception e) {
                                a.ui.post(
                                        () ->
                                                iv.setImageResource(
                                                        android.R.drawable.ic_dialog_alert));
                            }
                        });
            return a.click(iv, () -> viewer(item, pending));
        }
        TextView v = a.single("▤  " + item.optString("name"), 14, a.ink);
        a.pad(v, 14, 8);
        v.setMaxWidth(a.dp(220));
        v.setBackground(a.round(a.gray, 16));
        return a.click(
                v,
                () -> {
                    Uri u = FileProvider.getUriForFile(a, a.getPackageName() + ".files", file);
                    launch(
                            new Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(u, item.optString("mime"))
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
                            74);
                });
    }

    void viewer(JSONObject item, boolean edit) {
        IO.execute(
                () -> {
                    try {
                        Bitmap image = decode(ImageDecoder.createSource(file(item)), 2500);
                        a.ui.post(() -> new Photo(a, item, image, edit).show());
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("图片不可用"));
                    }
                });
    }

    FrameLayout expandShell;
    boolean expandPlugin;

    void expandCamera(View content, int h, Runnable after) {
        expandPanel(content, h, false, after);
    }

    void expandPlugin(View content, int h, Runnable after) {
        expandPanel(content, h, true, after);
    }

    // 鸿蒙 InlineCamera/pluginPopup 的等价：外层圆角壳只改宽高，内容按最终尺寸裁切；
    // 先横向 155ms，再纵向 245ms，避免 clipBounds 的方角硬切。
    void expandPanel(View content, int h, boolean plugin, Runnable after) {
        a.closeLayer();
        closing = false;
        cleanup = after;
        expandPlugin = plugin;
        a.overlay = new FrameLayout(a);
        a.root.addView(a.overlay, a.f(MATCH, MATCH, TOP));
        final int w = a.page.getWidth() - a.dp(24);
        final int narrow = a.dp(plugin ? 44 : 48);
        final int low = a.dp(plugin ? 52 : 50);
        FrameLayout shell = new FrameLayout(a);
        shell.setClickable(true);
        shell.setClipChildren(true);
        if (plugin) a.surface(shell, 28, false);
        else {
            shell.setBackground(a.round(Color.BLACK, 28));
            shell.setClipToOutline(true);
        }
        content.setElevation(0);
        shell.addView(
                content,
                new FrameLayout.LayoutParams(
                        w, h, plugin ? (TOP | START) : CENTER));
        if (plugin) content.setVisibility(View.INVISIBLE);
        else setCameraControls(false, false);
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(narrow, low, START | BOTTOM);
        lp.leftMargin = a.dp(12);
        lp.bottomMargin = a.dp(27);
        a.overlay.addView(shell, lp);
        expandShell = shell;
        a.composer.box.setVisibility(View.INVISIBLE);
        final FrameLayout wrapper = shell;

        ValueAnimator across = ValueAnimator.ofInt(narrow, w);
        across.setDuration(155);
        across.setInterpolator(OUT);
        across.addUpdateListener(x -> setShellWidth((int) x.getAnimatedValue()));
        ValueAnimator rise = ValueAnimator.ofInt(low, h);
        rise.setStartDelay(155);
        rise.setDuration(245);
        rise.setInterpolator(OUT);
        rise.addUpdateListener(x -> setShellHeight((int) x.getAnimatedValue()));
        animation = new AnimatorSet();
        animation.playTogether(across, rise);
        animation.start();
        a.ui.postDelayed(
                () -> {
                    if (closing || a.overlay == null || expandShell != wrapper) return;
                    if (plugin) {
                        content.setVisibility(View.VISIBLE);
                        content.setAlpha(0f);
                        content.animate().alpha(1f).setDuration(140).start();
                    } else setCameraControls(true, true);
                },
                250);

        a.dismiss =
                () -> {
                    if (options && cameraPanel != null) {
                        toggleOptions(false);
                        return;
                    }
                    if (closing) return;
                    closing = true;
                    if (animation != null) animation.cancel();
                    if (plugin) content.setVisibility(View.INVISIBLE);
                    else setCameraControls(false, true);
                    FrameLayout.LayoutParams now =
                            (FrameLayout.LayoutParams) wrapper.getLayoutParams();
                    ValueAnimator tall = ValueAnimator.ofInt(now.height, low);
                    tall.setDuration(245);
                    tall.setInterpolator(new android.view.animation.AccelerateInterpolator());
                    tall.addUpdateListener(x -> setShellHeight((int) x.getAnimatedValue()));
                    ValueAnimator wide = ValueAnimator.ofInt(now.width, narrow);
                    wide.setDuration(155);
                    wide.setStartDelay(245);
                    wide.setInterpolator(new android.view.animation.AccelerateInterpolator());
                    wide.addUpdateListener(x -> setShellWidth((int) x.getAnimatedValue()));
                    animation = new AnimatorSet();
                    animation.playTogether(tall, wide);
                    animation.addListener(
                            new AnimatorListenerAdapter() {
                                public void onAnimationEnd(Animator anim) {
                                    a.composer.box.setVisibility(View.VISIBLE);
                                    a.closeLayer();
                                    closing = false;
                                    expandShell = null;
                                    cleanup.run();
                                }
                            });
                    animation.start();
                };
        a.overlay.setOnClickListener(x -> a.dismiss.run());
    }

    void setShellWidth(int w) {
        if (expandShell == null) return;
        android.view.ViewGroup.LayoutParams lp = expandShell.getLayoutParams();
        if (lp.width == w) return;
        lp.width = w;
        expandShell.setLayoutParams(lp);
    }

    void setShellHeight(int h) {
        if (expandShell == null) return;
        android.view.ViewGroup.LayoutParams lp = expandShell.getLayoutParams();
        if (lp.height == h) return;
        lp.height = h;
        expandShell.setLayoutParams(lp);
    }

    void setCameraControls(boolean show, boolean animate) {
        for (View v : new View[] {exit, more, shutterKey}) {
            if (v == null) continue;
            v.animate().cancel();
            if (show) {
                if (animate) {
                    v.setAlpha(0f);
                    v.animate().alpha(1f).setDuration(140).start();
                } else v.setAlpha(1f);
            } else {
                if (animate) v.animate().alpha(0f).setDuration(110).start();
                else v.setAlpha(0f);
            }
        }
    }

    Glyph exit, flip, light, more;
    FrameLayout shutterKey;
    PreviewView preview;

    Glyph cameraKey(String name, String label, Runnable click, int pos, int bottom) {
        Glyph v = a.icon(name, label, Color.WHITE, 22, click);
        v.setBackground(a.round(0x88000000, 22));
        cameraPanel.addView(v, a.f(44, 44, BOTTOM | pos, 22, 0, 22, bottom));
        return v;
    }

    void camera() {
        savedOrientation = a.getRequestedOrientation();
        a.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LOCKED);
        front = false;
        flash = false;
        options = false;
        rotation = a.getWindowManager().getDefaultDisplay().getRotation();
        cameraPanel = new FrameLayout(a);
        cameraPanel.setBackground(a.round(Color.BLACK, 28));
        preview = new PreviewView(a);
        preview.setImplementationMode(PreviewView.ImplementationMode.COMPATIBLE);
        cameraPanel.addView(preview, a.f(MATCH, MATCH, CENTER));
        exit =
                cameraKey(
                        "back",
                        "退出相机",
                        () -> {
                            options = false;
                            a.dismiss.run();
                        },
                        START,
                        26);
        light =
                cameraKey(
                        "flash",
                        "闪光灯",
                        () -> {
                            if (shutter == null
                                    || cameraRef == null
                                    || !cameraRef.getCameraInfo().hasFlashUnit()) {
                                a.toast("当前镜头无闪光灯");
                                return;
                            }
                            flash = !flash;
                            shutter.setFlashMode(
                                    flash
                                            ? ImageCapture.FLASH_MODE_ON
                                            : ImageCapture.FLASH_MODE_OFF);
                            light.set("flash", flash ? Color.YELLOW : Color.WHITE);
                        },
                        END,
                        126);
        flip =
                cameraKey(
                        "flip",
                        "切换摄像头",
                        () -> {
                            front = !front;
                            bindCamera();
                        },
                        END,
                        76);
        more = cameraKey("more", "相机选项", () -> toggleOptions(!options), END, 26);
        for (Glyph v : new Glyph[] {flip, light}) {
            v.setAlpha(0);
            v.setEnabled(false);
            v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        flip.setTranslationY(a.dp(50));
        light.setTranslationY(a.dp(100));
        shutterKey = new FrameLayout(a);
        shutterKey.setContentDescription("拍照");
        shutterKey.setBackground(a.round(0x99000000, 34));
        View white = new View(a);
        white.setBackground(a.round(Color.WHITE, 28));
        shutterKey.addView(white, a.f(56, 56, CENTER));
        cameraPanel.addView(
                a.click(shutterKey, this::shoot),
                a.f(68, 68, CENTER_HORIZONTAL | BOTTOM, 0, 0, 0, 14));
        ScaleGestureDetector pinch =
                new ScaleGestureDetector(
                        a,
                        new ScaleGestureDetector.SimpleOnScaleGestureListener() {
                            public boolean onScale(ScaleGestureDetector d) {
                                if (cameraRef == null) return false;
                                var z = cameraRef.getCameraInfo().getZoomState().getValue();
                                if (z != null)
                                    cameraRef
                                            .getCameraControl()
                                            .setZoomRatio(
                                                    Math.max(
                                                            z.getMinZoomRatio(),
                                                            Math.min(
                                                                    z.getMaxZoomRatio(),
                                                                    z.getZoomRatio()
                                                                            * d.getScaleFactor())));
                                return true;
                            }
                        });
        preview.setOnTouchListener(
                (v, e) -> {
                    pinch.onTouchEvent(e);
                    return true;
                });
        int h = Math.min(a.page.getHeight() - a.dp(50), (a.page.getWidth() - a.dp(24)) * 4 / 3);
        expandCamera(cameraPanel, h, this::releaseCamera);
        orientation =
                new OrientationEventListener(a) {
                    int prev = -1;

                    public void onOrientationChanged(int degree) {
                        if (degree < 0 || cameraPanel == null) return;
                        int quadrant = ((degree + 45) / 90) % 4;
                        if (prev == quadrant) return;
                        prev = quadrant;
                        a.ui.postDelayed(
                                () -> {
                                    if (cameraPanel == null
                                            || prev != quadrant
                                            || orientation != this) return;
                                    rotation = (4 - quadrant) % 4;
                                    if (shutter != null) shutter.setTargetRotation(rotation);
                                    for (Glyph v : new Glyph[] {exit, flip, light, more})
                                        v.animate()
                                                .rotationBy(
                                                        ((-quadrant * 90 - v.getRotation() + 540)
                                                                                        % 360
                                                                                + 360)
                                                                        % 360
                                                                - 180)
                                                .setDuration(180)
                                                .start();
                                },
                                350);
                    }
                };
        orientation.enable();
        bindCamera();
    }

    void toggleOptions(boolean open) {
        options = open;
        a.wave(light, open, 0, 2, 100);
        a.wave(flip, open, 1, 2, 50);
        more.set(open ? "close" : "more", Color.WHITE);
        more.setContentDescription(open ? "收起相机选项" : "相机选项");
        more.setScaleX(.72f);
        more.setScaleY(.72f);
        more.animate().scaleX(1).scaleY(1).setDuration(230).setInterpolator(OUT).start();
    }

    void bindCamera() {
        var provider = ProcessCameraProvider.getInstance(a);
        FrameLayout panel = cameraPanel;
        provider.addListener(
                () -> {
                    if (cameraPanel != panel || closing) return;
                    try {
                        camera = provider.get();
                        CameraSelector selector =
                                front
                                        ? CameraSelector.DEFAULT_FRONT_CAMERA
                                        : CameraSelector.DEFAULT_BACK_CAMERA;
                        if (!camera.hasCamera(selector)) {
                            front = !front;
                            selector =
                                    front
                                            ? CameraSelector.DEFAULT_FRONT_CAMERA
                                            : CameraSelector.DEFAULT_BACK_CAMERA;
                            if (!camera.hasCamera(selector)) {
                                a.toast("设备无可用摄像头");
                                return;
                            }
                        }
                        camera.unbindAll();
                        flash = false;
                        light.set("flash", Color.WHITE);
                        Preview p = new Preview.Builder().build();
                        p.setSurfaceProvider(preview.getSurfaceProvider());
                        shutter =
                                new ImageCapture.Builder()
                                        .setTargetRotation(rotation)
                                        .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                                        .build();
                        cameraRef = camera.bindToLifecycle(a, selector, p, shutter);
                        light.set(
                                "flash",
                                cameraRef.getCameraInfo().hasFlashUnit()
                                        ? Color.WHITE
                                        : 0x77ffffff);
                    } catch (Exception e) {
                        a.toast("无法打开相机，请检查权限");
                    }
                },
                a.getMainExecutor());
    }

    void shoot() {
        if (shutter == null || closing) return;
        FrameLayout panel = cameraPanel;
        File photo = new File(dir, UUID.randomUUID() + ".jpg");
        shutterKey.setEnabled(false);
        Chat chat = target;
        shutter.takePicture(
                new ImageCapture.OutputFileOptions.Builder(photo).build(),
                a.getMainExecutor(),
                new ImageCapture.OnImageSavedCallback() {
                    public void onImageSaved(ImageCapture.OutputFileResults r) {
                        if (cameraPanel != panel || closing) {
                            photo.delete();
                            return;
                        }
                        options = false;
                        a.dismiss.run();
                        add(chat, Uri.fromFile(photo), photo);
                    }

                    public void onError(ImageCaptureException e) {
                        if (cameraPanel == panel) {
                            shutterKey.setEnabled(true);
                            a.toast("拍照失败，请重试");
                        }
                    }
                });
    }

    void releaseCamera() {
        if (orientation != null) orientation.disable();
        orientation = null;
        if (camera != null) camera.unbindAll();
        cameraRef = null;
        camera = null;
        shutter = null;
        cameraPanel = null;
        options = false;
        a.setRequestedOrientation(savedOrientation);
    }

    void stopCamera() {
        if (cameraPanel != null) {
            if (animation != null) {
                animation.removeAllListeners();
                animation.cancel();
            }
            releaseCamera();
            a.closeLayer();
            a.composer.box.setVisibility(View.VISIBLE);
        }
    }
}
