package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;
import static com.dseasy.app.Ui.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.os.*;
import android.text.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.util.*;

final class Photo extends View {
    final MainActivity a;
    final JSONObject item;
    Bitmap image;
    boolean editable, painting, cropping;
    LinearLayout bar;
    final ArrayDeque<Bitmap> undo = new ArrayDeque<>();
    final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    final Matrix matrix = new Matrix(), inverse = new Matrix();
    float x, y, zoom = 1, lastX, lastY;
    RectF rect;
    final RectF selection = new RectF();
    final GestureDetector taps;
    final ScaleGestureDetector scale;

    Photo(MainActivity a, JSONObject item, Bitmap image, boolean edit) {
        super(a);
        this.a = a;
        this.item = item;
        this.image = image;
        editable = edit;
        taps =
                new GestureDetector(
                        a,
                        new GestureDetector.SimpleOnGestureListener() {
                            public boolean onDown(MotionEvent e) {
                                return true;
                            }

                            public boolean onSingleTapConfirmed(MotionEvent e) {
                                return performClick();
                            }

                            public boolean onDoubleTap(MotionEvent e) {
                                zoom = zoom > 1 ? 1 : 2.5f;
                                x = y = 0;
                                invalidate();
                                return true;
                            }

                            public boolean onScroll(
                                    MotionEvent p, MotionEvent q, float dx, float dy) {
                                if (zoom > 1) {
                                    x -= dx;
                                    y -= dy;
                                    invalidate();
                                }
                                return true;
                            }
                        });
        scale =
                new ScaleGestureDetector(
                        a,
                        new ScaleGestureDetector.SimpleOnScaleGestureListener() {
                            public boolean onScale(ScaleGestureDetector d) {
                                zoom = Math.min(6, Math.max(1, zoom * d.getScaleFactor()));
                                if (zoom == 1) x = y = 0;
                                invalidate();
                                return true;
                            }
                        });
    }

    void show() {
        a.root.setBackgroundColor(Color.BLACK);
        FrameLayout v = new FrameLayout(a);
        v.setBackgroundColor(Color.BLACK);
        v.addView(this, a.f(MATCH, MATCH, CENTER, 8, 8, 8, 82));
        bar = a.row();
        a.pad(bar, 16, 5);
        v.addView(bar, a.f(MATCH, 76, BOTTOM));
        buttons(false);
        a.popup(v, a.f(MATCH, MATCH, CENTER));
        a.root.setBackgroundColor(Color.BLACK);
    }

    void key(String icon, String label, Runnable action) {
        Ui.Glyph b = a.icon(icon, label, Color.WHITE, 22, action);
        b.setBackground(a.round(0xff353535, 26));
        bar.addView(b, a.l(48, 48));
        a.gap(bar, 6);
    }

    void buttons(boolean editing) {
        bar.removeAllViews();
        key("close", "关闭", a::closeLayer);
        bar.addView(new Space(a), a.weight());
        if (!editing) {
            key(
                    "down",
                    "保存图片",
                    () -> {
                        a.media.export = a.media.file(item);
                        a.media.launch(
                                new Intent(Intent.ACTION_CREATE_DOCUMENT)
                                        .setType("image/jpeg")
                                        .putExtra(Intent.EXTRA_TITLE, "DSEasy.jpg"),
                                72);
                    });
            if (editable)
                key(
                        "edit",
                        "编辑图片",
                        () -> {
                            buttons(true);
                            a.toast("选择画笔、旋转或裁剪");
                        });
            return;
        }
        key(
                "retry",
                "撤销",
                () -> {
                    if (!undo.isEmpty()) image = undo.pop();
                    reset();
                });
        key(
                "edit",
                "画笔",
                () -> {
                    painting = !painting;
                    cropping = false;
                    a.toast(painting ? "画笔已开启" : "画笔已关闭");
                });
        key(
                "flip",
                "旋转",
                () -> {
                    saveUndo();
                    Matrix m = new Matrix();
                    m.postRotate(90);
                    image =
                            Bitmap.createBitmap(
                                    image, 0, 0, image.getWidth(), image.getHeight(), m, true);
                    reset();
                });
        key(
                "expand",
                "裁剪",
                () -> {
                    reset();
                    cropping = true;
                    a.toast("拖出需要保留的区域");
                });
        key(
                "check",
                "完成",
                () -> {
                    File dest = new File(a.media.dir, UUID.randomUUID() + ".jpg");
                    Bitmap result = image;
                    a.closeLayer();
                    IO.execute(
                            () -> {
                                try (FileOutputStream stream = new FileOutputStream(dest)) {
                                    result.compress(Bitmap.CompressFormat.JPEG, 94, stream);
                                    a.ui.post(
                                            () -> {
                                                try {
                                                    item.put("file", dest.getName());
                                                    a.composer.attachments();
                                                } catch (Exception ignored) {
                                                }
                                            });
                                } catch (Exception e) {
                                    a.ui.post(() -> a.toast("保存失败"));
                                }
                            });
                });
    }

    void saveUndo() {
        if (undo.size() >= 3) undo.removeLast();
        undo.push(image);
    }

    void reset() {
        x = y = 0;
        zoom = 1;
        painting = cropping = false;
        rect = null;
        invalidate();
    }

    protected void onDraw(Canvas c) {
        float w = image.getWidth(),
                h = image.getHeight(),
                k = zoom * Math.min(getWidth() / w, getHeight() / h);
        matrix.setScale(k, k);
        matrix.postTranslate((getWidth() - k * w) / 2 + x, (getHeight() - k * h) / 2 + y);
        matrix.invert(inverse);
        c.drawBitmap(image, matrix, paint);
        if (rect != null) {
            selection.set(rect);
            matrix.mapRect(selection);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(4);
            paint.setColor(Color.WHITE);
            c.drawRect(selection, paint);
        }
    }

    @Override
    public boolean performClick() {
        super.performClick();
        bar.setVisibility(bar.isShown() ? GONE : VISIBLE);
        return true;
    }

    public boolean onTouchEvent(MotionEvent e) {
        if (!painting && !cropping) {
            scale.onTouchEvent(e);
            taps.onTouchEvent(e);
            return true;
        }
        float[] xy = {e.getX(), e.getY()};
        inverse.mapPoints(xy);
        float px = Math.max(0, Math.min(image.getWidth(), xy[0])),
                py = Math.max(0, Math.min(image.getHeight(), xy[1]));
        if (e.getActionMasked() == MotionEvent.ACTION_DOWN) {
            lastX = px;
            lastY = py;
            if (painting) {
                saveUndo();
                image = image.copy(Bitmap.Config.ARGB_8888, true);
            }
        } else if (painting) {
            paint.setColor(Color.RED);
            paint.setStrokeWidth(Math.max(3, image.getWidth() / 200));
            paint.setStrokeCap(Paint.Cap.ROUND);
            new Canvas(image).drawLine(lastX, lastY, px, py, paint);
            lastX = px;
            lastY = py;
        } else {
            rect = new RectF(lastX, lastY, px, py);
            rect.sort();
            if (e.getActionMasked() == MotionEvent.ACTION_UP) {
                if (rect.width() > 20 && rect.height() > 20) {
                    saveUndo();
                    image =
                            Bitmap.createBitmap(
                                    image,
                                    (int) rect.left,
                                    (int) rect.top,
                                    (int) rect.width(),
                                    (int) rect.height());
                }
                reset();
            }
        }
        invalidate();
        return true;
    }
}
