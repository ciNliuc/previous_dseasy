package com.dseasy.app;

import android.animation.ValueAnimator;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;
import android.graphics.drawable.Drawable;
import android.view.animation.LinearInterpolator;

// 原子/地球小图标：旧版 chip、工具菜单和布局预览共用。激活时按 480/520ms 线性播放，停用时反向。
final class ToolGlyphDrawable extends Drawable {
    final String glyph;
    final int activeColor, idleColor;
    final ToolMotion.Pen pen = new ToolMotion.Pen(false);
    boolean active;
    float phase;
    ValueAnimator motion;
    int animToken;

    ToolGlyphDrawable(String glyph, boolean active, int activeColor, int idleColor) {
        this.glyph = glyph;
        this.active = active;
        this.activeColor = activeColor;
        this.idleColor = idleColor;
    }

    void setState(boolean on, boolean animate) {
        if (!animate) {
            active = on;
            invalidateSelf();
            return;
        }
        if (on == active) return;
        active = on;
        if (phase <= 0.0001f || phase >= 0.9999f) phase = on ? 0f : 1f;
        float end = on ? 1f : 0f;
        float start = phase;
        stop();
        if (Math.abs(end - start) < 0.0001f) {
            phase = end;
            invalidateSelf();
            return;
        }
        int token = ++animToken;
        motion = ValueAnimator.ofFloat(start, end);
        motion.setDuration(
                Math.max(1, Math.round((glyph.equals("atom") ? 480f : 520f) * Math.abs(end - start))));
        motion.setInterpolator(new LinearInterpolator());
        motion.addUpdateListener(
                value -> {
                    if (token != animToken) return;
                    phase = (float) value.getAnimatedValue();
                    invalidateSelf();
                });
        motion.addListener(
                new android.animation.AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(android.animation.Animator animation) {
                        if (token != animToken) return;
                        motion = null;
                        phase = end;
                        invalidateSelf();
                    }
                });
        motion.start();
    }

    void stop() {
        ValueAnimator previous = motion;
        motion = null;
        animToken++;
        if (previous != null) previous.cancel();
    }

    @Override
    public void draw(Canvas canvas) {
        float size = Math.min(getBounds().width(), getBounds().height());
        if (size <= 0) return;
        float scale = size / 24f;
        canvas.save();
        canvas.translate(getBounds().centerX(), getBounds().centerY());
        canvas.scale(scale, scale);
        int color = active ? activeColor : idleColor;
        if (glyph.equals("atom")) pen.atom(canvas, color, phase, true);
        else pen.globe(canvas, color, phase);
        canvas.restore();
    }

    float phase() {
        return phase;
    }

    String glyph() {
        return glyph;
    }

    boolean active() {
        return active;
    }

    @Override
    public void setAlpha(int alpha) {}

    @Override
    public void setColorFilter(ColorFilter colorFilter) {}

    @Override
    public int getOpacity() {
        return PixelFormat.TRANSLUCENT;
    }

    @Override
    public int getIntrinsicWidth() {
        return 24;
    }

    @Override
    public int getIntrinsicHeight() {
        return 24;
    }
}
