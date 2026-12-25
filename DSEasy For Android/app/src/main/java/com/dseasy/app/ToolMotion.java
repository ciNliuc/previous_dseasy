package com.dseasy.app;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;

// 原子/地球的几何与工具激活图标的局部动画参数；语义对齐鸿蒙 ToolIcon/ActiveToolsIcon。
final class ToolMotion {
    private ToolMotion() {}

    static float clamp01(float value) {
        return Math.max(0f, Math.min(1f, value));
    }

    static float pulse(float phase) {
        return (float) Math.sin(Math.PI * clamp01(phase));
    }

    static float easeGlobe(float t) {
        float p = clamp01(t);
        return p < 0.5f ? 4f * p * p * p : 1f - 4f * (1f - p) * (1f - p) * (1f - p);
    }

    // 可复用的画笔集合；视图只在动画帧调用，不产生页面级重绘。
    static final class Pen {
        final Paint line = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Paint solid = new Paint(Paint.ANTI_ALIAS_FLAG);
        final Path path = new Path();
        final RectF oval = new RectF();

        Pen(boolean round) {
            line.setStyle(Paint.Style.STROKE);
            line.setStrokeWidth(2f);
            if (round) {
                line.setStrokeCap(Paint.Cap.ROUND);
                line.setStrokeJoin(Paint.Join.ROUND);
            }
            solid.setStyle(Paint.Style.FILL);
        }

        void atom(Canvas c, int color, float phase, boolean stagger) {
            line.setColor(color);
            solid.setColor(color);
            float first = stagger ? phase / 0.72f : phase / 0.72f;
            float second = stagger ? (phase - 0.28f) / 0.72f : phase / 0.72f;
            orbit(c, (float) Math.PI / 4f, first);
            orbit(c, -(float) Math.PI / 4f, second);
            c.drawCircle(0f, 0f, 1.65f, solid);
        }

        void orbit(Canvas c, float angle, float t) {
            float p = pulse(t);
            float ry = 5.25f - 2.6f * p * p;
            c.save();
            c.rotate((float) Math.toDegrees(angle));
            oval.set(-11.2f, -ry, 11.2f, ry);
            c.drawOval(oval, line);
            c.restore();
        }

        void globe(Canvas c, int color, float phase) {
            line.setColor(color);
            c.drawCircle(0f, 0f, 9.5f, line);
            c.drawLine(-9.5f, 0f, 9.5f, 0f, line);
            float p = easeGlobe(phase);
            meridian(c, 8f * p - 4f);
            meridian(c, 4f + 5.5f * p);
            meridian(c, -9.5f + 5.5f * p);
        }

        void meridian(Canvas c, float x) {
            path.reset();
            path.moveTo(0f, -9.5f);
            path.cubicTo(0.5523f * x, -9.5f, x, -5.25f, x, 0f);
            path.cubicTo(x, 5.25f, 0.5523f * x, 9.5f, 0f, 9.5f);
            c.drawPath(path, line);
        }
    }
}
