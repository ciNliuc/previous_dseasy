package com.dseasy.app;

import android.animation.ValueAnimator;
import android.view.View;
import android.widget.AbsListView;

// 上下栏只共享一个隐藏比例。跨行时选取前后两帧都可见的行，避免把换行误判为反向滑动。
final class ChatMotion implements AbsListView.OnScrollListener {
    final MainActivity a;
    final int distance;
    int first = -1, last, firstY, lastY;
    boolean moving;
    float hidden;
    boolean barsVisible = true;
    ValueAnimator snap;

    ChatMotion(MainActivity activity) {
        a = activity;
        distance = a.dp(72);
    }

    boolean locked() {
        return a.keyboard
                || a.current.running()
                || a.composer.tools
                || a.composer.tray.getVisibility() == View.VISIBLE && !a.modern
                || a.titleExpanded
                || a.voice.active
                || a.offset != 0
                || a.dragging;
    }

    public void onScrollStateChanged(AbsListView v, int state) {
        if (v != a.list) return;
        moving = state != SCROLL_STATE_IDLE;
        if (moving) {
            if (!locked()) cancel();
        } else {
            if (hidden > 0 && hidden < 1 && !locked()) settle(hidden > (a.modern ? .5f : .35f));
        }
    }

    public void onScroll(AbsListView v, int start, int count, int total) {
        if (v != a.list || count == 0 || v.getChildCount() == 0) {
            first = -1;
            return;
        }
        int end = start + v.getChildCount() - 1;
        int y = v.getChildAt(0).getTop();
        int delta = 0;
        if (first >= 0) {
            if (first >= start && first <= end)
                delta = firstY - v.getChildAt(first - start).getTop();
            else if (last >= start && last <= end)
                delta = lastY - v.getChildAt(last - start).getTop();
            else delta = start > last ? distance : -distance;
        }
        first = start;
        firstY = y;
        last = end;
        lastY = v.getChildAt(end - start).getTop();
        if (moving) {
            a.stick = !v.canScrollVertically(1);
            a.jump.setVisibility(a.stick ? View.INVISIBLE : View.VISIBLE);
            if (!locked() && !a.stick && delta != 0) {
                cancel();
                float next = Math.max(0f, Math.min(1f, hidden + delta / (float) distance));
                if (hidden != next) apply(next);
            }
        }
    }

    void cancel() {
        if (snap != null) {
            snap.cancel();
            snap = null;
        }
    }

    void settle(boolean hide) {
        cancel();
        barsVisible = !hide;
        float goal = hide ? 1 : 0;
        if (hidden == goal) return;
        snap = ValueAnimator.ofFloat(hidden, goal);
        snap.setDuration(220);
        snap.setInterpolator(Ui.OUT);
        snap.addUpdateListener(v -> apply((float) v.getAnimatedValue()));
        snap.start();
    }

    void apply(float ratio) {
        hidden = ratio;
        float up = -(a.dp(60) + a.dp(12)) * ratio;
        float down = a.composer.box.getHeight() * ratio;
        a.top.setTranslationY(up);
        a.composer.box.setTranslationY(down);
        if (a.topFade != null) a.topFade.setTranslationY(up);
        else a.list.invalidate();
    }
}
