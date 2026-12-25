package com.dseasy.app;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ValueAnimator;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.view.View;
import android.view.animation.LinearInterpolator;
import android.view.animation.PathInterpolator;

// 崭新布局激活工具标记：后开启的图标居中作主体，先开启的同尺寸图标向右错位并被径向羽化遮罩。
// 原子 480ms、地球 520ms；后开启主体延迟 240ms；后退错位 260ms ease-out。只重绘本视图。
final class ActiveToolsIconView extends View {
    // 鸿蒙最终 B：主体居中，后置图标水平间距 6dp。
    static final float FRONT_SHIFT = 0f;
    static final float BACK_DX = 6f;

    final MainActivity a;
    final ToolMotion.Pen pen = new ToolMotion.Pen(true);
    final Paint erase = new Paint(Paint.ANTI_ALIAS_FLAG);

    boolean thinking, webSearch, frontAtom = true, ready;
    final boolean animateOnMount;
    float atomPhase, globePhase, backStep = 1f;
    ValueAnimator atomMotion, globeMotion, backMotion;
    int atomToken, globeToken, backToken;

    ActiveToolsIconView(
            MainActivity a, boolean thinking, boolean webSearch, boolean animateOnMount) {
        super(a);
        this.a = a;
        this.thinking = thinking;
        this.webSearch = webSearch;
        this.animateOnMount = animateOnMount;
        erase.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.DST_OUT));
        setWillNotDraw(false);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        ready = true;
        if (thinking && webSearch) {
            frontAtom = !"globe".equals(a.pref.getString("tool_front", "atom"));
            atomPhase = 1f;
            globePhase = 1f;
            backStep = 1f;
        } else if (thinking) {
            frontAtom = true;
            atomPhase = animateOnMount ? 0f : 1f;
            globePhase = 0f;
            if (animateOnMount) startAtom(0, false);
        } else if (webSearch) {
            frontAtom = false;
            atomPhase = 0f;
            globePhase = animateOnMount ? 0f : 1f;
            if (animateOnMount) startGlobe(0, false);
        }
        updateDescription();
        invalidate();
    }

    @Override
    protected void onDetachedFromWindow() {
        stopAtom();
        stopGlobe();
        stopBack();
        ready = false;
        super.onDetachedFromWindow();
    }

    void setState(boolean t, boolean s) {
        if (!ready) {
            thinking = t;
            webSearch = s;
            return;
        }
        if (t == thinking && s == webSearch) return;
        boolean oldThink = thinking, oldSearch = webSearch;
        thinking = t;
        webSearch = s;
        if (t != oldThink) {
            if (t) {
                if (webSearch) {
                    frontAtom = true;
                    stopGlobe();
                    globePhase = 1f;
                    startBack();
                    startAtom(240, true);
                } else {
                    frontAtom = true;
                    startAtom(0, false);
                }
            } else {
                stopAtom();
                atomPhase = 0f;
                if (webSearch) frontAtom = false;
                stopBack();
                backStep = 1f;
            }
        }
        if (s != oldSearch) {
            if (s) {
                if (thinking) {
                    frontAtom = false;
                    stopAtom();
                    atomPhase = 1f;
                    startBack();
                    startGlobe(240, true);
                } else {
                    frontAtom = false;
                    startGlobe(0, false);
                }
            } else {
                stopGlobe();
                globePhase = 0f;
                if (thinking) frontAtom = true;
                stopBack();
                backStep = 1f;
            }
        }
        updateDescription();
        invalidate();
    }

    void updateDescription() {
        StringBuilder label = new StringBuilder();
        if (thinking) label.append(a.tr("深度思考"));
        if (webSearch) {
            if (label.length() > 0) label.append(' ');
            label.append(a.tr("智能搜索"));
        }
        setContentDescription(label.length() == 0 ? null : label.toString());
    }

    void startAtom(int delay, boolean restart) {
        stopAtom();
        if (!thinking) return;
        if (restart) atomPhase = 0f;
        float start = atomPhase;
        if (start >= 0.9999f) {
            atomPhase = 1f;
            invalidate();
            return;
        }
        int token = ++atomToken;
        ValueAnimator v = ValueAnimator.ofFloat(start, 1f);
        v.setDuration(Math.max(1, Math.round(480f * (1f - start))));
        v.setStartDelay(delay);
        v.setInterpolator(new LinearInterpolator());
        atomMotion = v;
        v.addUpdateListener(
                value -> {
                    if (token != atomToken) return;
                    atomPhase = (float) value.getAnimatedValue();
                    invalidate();
                });
        v.addListener(
                new AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(Animator animation) {
                        if (token != atomToken) return;
                        atomMotion = null;
                        atomPhase = 1f;
                        invalidate();
                    }
                });
        v.start();
    }

    void startGlobe(int delay, boolean restart) {
        stopGlobe();
        if (!webSearch) return;
        if (restart) globePhase = 0f;
        float start = globePhase;
        if (start >= 0.9999f) {
            globePhase = 1f;
            invalidate();
            return;
        }
        int token = ++globeToken;
        ValueAnimator v = ValueAnimator.ofFloat(start, 1f);
        v.setDuration(Math.max(1, Math.round(520f * (1f - start))));
        v.setStartDelay(delay);
        v.setInterpolator(new LinearInterpolator());
        globeMotion = v;
        v.addUpdateListener(
                value -> {
                    if (token != globeToken) return;
                    globePhase = (float) value.getAnimatedValue();
                    invalidate();
                });
        v.addListener(
                new AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(Animator animation) {
                        if (token != globeToken) return;
                        globeMotion = null;
                        globePhase = 1f;
                        invalidate();
                    }
                });
        v.start();
    }

    void startBack() {
        stopBack();
        backStep = 0f;
        int token = ++backToken;
        ValueAnimator v = ValueAnimator.ofFloat(0f, 1f);
        v.setDuration(260);
        v.setInterpolator(new PathInterpolator(0f, 0f, 0.58f, 1f));
        backMotion = v;
        v.addUpdateListener(
                value -> {
                    if (token != backToken) return;
                    backStep = (float) value.getAnimatedValue();
                    invalidate();
                });
        v.addListener(
                new AnimatorListenerAdapter() {
                    @Override
                    public void onAnimationEnd(Animator animation) {
                        if (token != backToken) return;
                        backMotion = null;
                        backStep = 1f;
                        invalidate();
                    }
                });
        v.start();
    }

    void stopAtom() {
        atomToken++;
        ValueAnimator previous = atomMotion;
        atomMotion = null;
        if (previous != null) previous.cancel();
    }

    void stopGlobe() {
        globeToken++;
        ValueAnimator previous = globeMotion;
        globeMotion = null;
        if (previous != null) previous.cancel();
    }

    void stopBack() {
        backToken++;
        ValueAnimator previous = backMotion;
        backMotion = null;
        if (previous != null) previous.cancel();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        if (!ready || (!thinking && !webSearch)) return;
        float density = getResources().getDisplayMetrics().density;
        canvas.save();
        canvas.translate(getWidth() / 2f, getHeight() / 2f);
        canvas.scale(density, density);
        canvas.saveLayer(-22f, -22f, 22f, 22f, null);
        int color = a.accent;
        if (thinking && webSearch) {
            float frontX = -FRONT_SHIFT;
            float backX = BACK_DX * backStep;
            if (frontAtom) {
                drawGlobe(canvas, backX, color);
                clearHalo(canvas, frontX);
                drawAtom(canvas, frontX, color);
            } else {
                drawAtom(canvas, backX, color);
                clearHalo(canvas, frontX);
                drawGlobe(canvas, frontX, color);
            }
        } else if (thinking) {
            drawAtom(canvas, 0f, color);
        } else {
            drawGlobe(canvas, 0f, color);
        }
        canvas.restore();
        canvas.restore();
    }

    void drawAtom(Canvas canvas, float x, int color) {
        canvas.save();
        canvas.translate(x, 0f);
        pen.atom(canvas, color, atomPhase, false);
        canvas.restore();
    }

    void drawGlobe(Canvas canvas, float x, int color) {
        canvas.save();
        canvas.translate(x, 0f);
        pen.globe(canvas, color, globePhase);
        canvas.restore();
    }

    void clearHalo(Canvas canvas, float centerX) {
        if (backStep <= 0.001f) return;
        float inner = 9.5f * backStep, outer = 12.5f * backStep;
        erase.setShader(null);
        erase.setColor(0xff000000);
        canvas.drawCircle(centerX, 0f, inner, erase);
        float ratio = inner / outer;
        erase.setShader(
                new RadialGradient(
                        centerX,
                        0f,
                        outer,
                        new int[] {
                            0xff000000,
                            0xff000000,
                            0xd6000000,
                            0x80000000,
                            0x29000000,
                            0x00000000
                        },
                        new float[] {
                            0f,
                            ratio,
                            ratio + (1f - ratio) * 0.25f,
                            ratio + (1f - ratio) * 0.5f,
                            ratio + (1f - ratio) * 0.75f,
                            1f
                        },
                        Shader.TileMode.CLAMP));
        canvas.drawRect(-22f, -22f, 22f, 22f, erase);
    }
}
