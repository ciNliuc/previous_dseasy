package com.dseasy.app;

import android.graphics.*;
import android.view.View;
import android.widget.ListView;

import androidx.annotation.RequiresApi;

// 实验性玻璃只复用消息列表的绘制指令，绝不采到工具栏自身。滤镜只作用于边缘和回底键。
@RequiresApi(31)
final class GlassChatList extends ListView {
    private final MainActivity a;
    private final RenderNode messages = new RenderNode("Chat messages");
    private final Region top = new Region("Top mist", 8, 1, 4);
    private final Region bottom = new Region("Input frost", 13, -1, 4);
    private final Region jump = new Region("Jump lens", 7, 0, 4);
    // P3：仅顶栏菜单圆键的独立局部采样。外带细采样、中心粗磨砂；白边和 2.1dp 带由 Ui.lens 提供。
    private final Region menuBand = new Region("Menu band", 2, 0, 2);
    private final Region menuCore = new Region("Menu frost", 10, 0, 4);
    private final Path circle = new Path();
    private final Path menuOuter = new Path(), menuInner = new Path();

    GlassChatList(MainActivity activity) {
        super(activity);
        a = activity;
    }

    @Override
    protected void dispatchDraw(Canvas canvas) {
        if (!canvas.isHardwareAccelerated() || getChildCount() == 0) {
            super.dispatchDraw(canvas);
            return;
        }
        int width = getWidth(), height = getHeight();
        int topH = a.dp(82), bottomH = getPaddingBottom() + a.dp(14);
        int topY = Math.round(-topH * a.motion.hidden);
        int bottomY = height - bottomH + Math.round(bottomH * a.motion.hidden);
        boolean showTop = topY + topH > 0 && getChildAt(0).getTop() < topY + getPaddingTop();
        boolean showBottom =
                bottomY < height
                        && getChildAt(getChildCount() - 1).getBottom() > bottomY + a.dp(14);
        View button = a.jump;
        boolean showJump =
                button != null && button.getVisibility() == VISIBLE && button.getWidth() > 0;
        View menu = a.menu;
        int menuX = 0, menuY = 0, menuW = 0, menuH = 0;
        boolean showMenu = false;
        if (menu != null && menu.getVisibility() == VISIBLE && menu.getWidth() > 0
                && a.top != null && a.top.getVisibility() == VISIBLE) {
            menuX = Math.round(menu.getX() + a.top.getX() - getX());
            menuY = Math.round(menu.getY() + a.top.getY() + a.top.getTranslationY() - getY());
            menuW = menu.getWidth();
            menuH = menu.getHeight();
            showMenu = menuY + menuH > 0 && menuY < height && menu.isShown();
        }
        if (!showTop && !showBottom && !showJump && !showMenu) {
            super.dispatchDraw(canvas);
            return;
        }
        messages.setPosition(0, 0, width, height);
        RecordingCanvas list = messages.beginRecording();
        try {
            super.dispatchDraw(list);
        } finally {
            messages.endRecording();
        }
        // 完全被磨砂覆盖的部分只在小尺寸节点绘制一次，渐隐区仍保留原文。
        int saveBody = canvas.save();
        canvas.clipRect(
                0,
                showTop ? Math.max(0, topY + topH * .68f) : 0,
                width,
                showBottom ? Math.min(height, bottomY + a.dp(32)) : height);
        canvas.drawRenderNode(messages);
        canvas.restoreToCount(saveBody);
        if (showTop) top.draw(canvas, 0, topY, width, topH);
        if (showBottom) bottom.draw(canvas, 0, bottomY, width, bottomH);
        if (showJump) {
            float x = button.getX(), y = button.getY(), r = button.getWidth() * .5f;
            circle.rewind();
            circle.addCircle(x + r, y + r, r, Path.Direction.CW);
            int save = canvas.save();
            canvas.clipPath(circle);
            jump.draw(canvas, Math.round(x), Math.round(y), button.getWidth(), button.getHeight());
            canvas.restoreToCount(save);
        }
        if (showMenu) {
            float cx = menuX + menuW * .5f, cy = menuY + menuH * .5f;
            float r = Math.min(menuW, menuH) * .5f;
            menuOuter.rewind();
            menuOuter.addCircle(cx, cy, r, Path.Direction.CW);
            menuInner.rewind();
            menuInner.addCircle(cx, cy, Math.max(0f, r - a.dp(2.9f)), Path.Direction.CW);
            menuOuter.op(menuInner, Path.Op.DIFFERENCE);
            int save = canvas.save();
            canvas.clipPath(menuOuter);
            menuBand.draw(canvas, menuX, menuY, menuW, menuH);
            canvas.restoreToCount(save);
            save = canvas.save();
            canvas.clipPath(menuInner);
            menuCore.draw(canvas, menuX, menuY, menuW, menuH);
            canvas.restoreToCount(save);
        }
    }

    // 采样长宽各为原来的 1/down。节点和滤镜随控件尺寸复用，滚动不分配 Bitmap。
    private final class Region {
        private final RenderNode node;
        private final int radius, edge, down;
        private int left, topY;

        Region(String name, int radius, int edge, int down) {
            this.radius = radius;
            this.edge = edge;
            this.down = down;
            node = new RenderNode(name);
        }

        void draw(Canvas c, int x, int y, int w, int h) {
            int sw = (w + down - 1) / down, sh = (h + down - 1) / down;
            if (sw == 0 || sh == 0) return;
            boolean resized = node.getWidth() != sw || node.getHeight() != sh;
            if (resized) {
                node.setPosition(0, 0, sw, sh);
                float r = a.dp(radius) / (float) down;
                RenderEffect effect = RenderEffect.createBlurEffect(r, r, Shader.TileMode.CLAMP);
                if (edge != 0) {
                    LinearGradient fade =
                            new LinearGradient(
                                    0,
                                    edge > 0 ? 0 : sh,
                                    0,
                                    edge > 0 ? sh : 0,
                                    new int[] {Color.WHITE, Color.WHITE, 0x00ffffff},
                                    new float[] {
                                        0f,
                                        edge > 0 ? .70f : Math.max(.1f, 1f - a.dp(30) / (down * (float) sh)),
                                        1f
                                    },
                                    Shader.TileMode.CLAMP);
                    effect =
                            RenderEffect.createBlendModeEffect(
                                    effect,
                                    RenderEffect.createShaderEffect(fade),
                                    BlendMode.DST_IN);
                }
                node.setRenderEffect(effect);
            }
            if (resized || x != left || y != topY || !node.hasDisplayList()) {
                left = x;
                topY = y;
                RecordingCanvas layer = node.beginRecording();
                layer.drawColor(a.bg);
                layer.scale(sw / (float) w, sh / (float) h);
                layer.translate(-x, -y);
                layer.drawRenderNode(messages);
                node.endRecording();
            }
            int save = c.save();
            c.translate(x, y);
            c.scale(w / (float) sw, h / (float) sh);
            c.drawRenderNode(node);
            c.restoreToCount(save);
        }

        void release() {
            node.discardDisplayList();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        top.release();
        bottom.release();
        jump.release();
        menuBand.release();
        menuCore.release();
        messages.discardDisplayList();
        super.onDetachedFromWindow();
    }
}
