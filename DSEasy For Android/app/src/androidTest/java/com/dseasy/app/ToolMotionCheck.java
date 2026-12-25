package com.dseasy.app;

import static com.dseasy.app.Store.*;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.os.*;
import android.view.*;
import android.widget.*;

import org.json.*;

import java.io.*;
import java.util.concurrent.*;

// 固定合成状态，验证 19:20 工具动效：后开启者居前、先开启者后退羽化、480/520ms 入场和 tool_front 持久化。
public final class ToolMotionCheck extends Instrumentation {
    MainActivity a;
    final Bundle result = new Bundle();
    final StringBuilder log = new StringBuilder();

    @Override
    public void onCreate(Bundle b) {
        start();
    }

    void check(boolean good, String name) {
        if (!good) throw new AssertionError(name);
        log.append(name + " OK\n");
    }

    void capture(String label) throws Exception {
        Thread.sleep(500);
        View decor = a.getWindow().getDecorView();
        Bitmap b = Bitmap.createBitmap(decor.getWidth(), decor.getHeight(), Bitmap.Config.ARGB_8888);
        CountDownLatch copy = new CountDownLatch(1);
        PixelCopy.request(a.getWindow(), b, code -> {
            if (code == PixelCopy.SUCCESS) copy.countDown();
        }, a.ui);
        check(copy.await(3, TimeUnit.SECONDS), label);
        try (OutputStream out = new FileOutputStream(new File(a.getCacheDir(), "tool-" + label + ".png"))) {
            b.compress(Bitmap.CompressFormat.PNG, 95, out);
        }
        b.recycle();
    }

    boolean hasText(CharSequence needle) {
        final boolean[] found = new boolean[1];
        runOnMainSync(() -> found[0] = findText(a.getWindow().getDecorView(), needle));
        return found[0];
    }

    static boolean findText(View v, CharSequence needle) {
        if (v instanceof TextView && ((TextView) v).getText() != null
                && ((TextView) v).getText().toString().contains(needle)) return true;
        if (v instanceof ViewGroup) {
            ViewGroup g = (ViewGroup) v;
            for (int i = 0; i < g.getChildCount(); i++) if (findText(g.getChildAt(i), needle)) return true;
        }
        return false;
    }

    Chat chat = new Chat();

    void setup(boolean modern, boolean think, boolean web, String front) {
        a.pref = a.getSharedPreferences("toolanim-test", 0);
        SharedPreferences.Editor e = a.pref.edit().clear()
                .putBoolean("modern", modern)
                .putBoolean("think", think)
                .putBoolean("web", web)
                .putInt("theme", 1)
                .putBoolean("glass", false)
                .putBoolean("fontFollow", true)
                .putInt("lang", 0);
        if (front != null) e.putString("tool_front", front);
        e.apply();
        a.current = chat;
        a.chats.clear();
        a.chats.add(chat);
        a.build();
    }

    float atomPhase() {
        return a.composer.activeTools == null ? -1 : a.composer.activeTools.atomPhase;
    }

    float globePhase() {
        return a.composer.activeTools == null ? -1 : a.composer.activeTools.globePhase;
    }

    float backStep() {
        return a.composer.activeTools == null ? -1 : a.composer.activeTools.backStep;
    }

    boolean frontAtom() {
        return a.composer.activeTools != null && a.composer.activeTools.frontAtom;
    }

    @Override
    public void onStart() {
        try {
            chat.title = "工具动画";
            a = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            for (int i = 0; i < 130 && (!a.ready || a.splash != null); i++) Thread.sleep(100);
            check(a.ready && a.splash == null, "launch");
            runOnMainSync(() -> a.setRequestedOrientation(
                    android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
            Thread.sleep(800);

            // 简档：两个独立 chip 各自随开关播放/反向。
            runOnMainSync(() -> setup(false, false, false, null));
            Thread.sleep(500);
            check(a.composer.thinkGlyph != null && !a.composer.thinkGlyph.active(), "legacy idle");
            capture("legacy-idle");
            runOnMainSync(() -> a.composer.flip("think"));
            Thread.sleep(120);
            check(a.composer.thinkGlyph.phase() > 0.05f && a.composer.thinkGlyph.phase() < 0.95f,
                    "legacy atom running");
            Thread.sleep(500);
            check(a.composer.thinkGlyph.phase() > 0.99f, "legacy atom done");
            check("atom".equals(a.pref.getString("tool_front", "")), "legacy front pref");
            capture("legacy-think");
            runOnMainSync(() -> a.composer.flip("web"));
            Thread.sleep(600);
            check(a.composer.webGlyph.phase() > 0.99f, "legacy globe done");
            check(a.composer.thinkGlyph.phase() > 0.99f, "legacy atom kept");
            capture("legacy-both");
            runOnMainSync(() -> a.composer.flip("think"));
            Thread.sleep(120);
            check(a.composer.thinkGlyph.phase() < 0.95f, "legacy atom reversing");
            Thread.sleep(500);
            check(a.composer.thinkGlyph.phase() < 0.01f, "legacy atom off");
            check(a.composer.webGlyph.phase() > 0.99f, "legacy globe kept");
            capture("legacy-web");

            // 崭新：原子单开入场，后开搜索成为主体，思考后退到右后方。
            runOnMainSync(() -> setup(true, false, false, "atom"));
            Thread.sleep(500);
            check(a.composer.activeTools == null, "modern idle");
            check(
                    ActiveToolsIconView.FRONT_SHIFT == 0f
                            && ActiveToolsIconView.BACK_DX == 6f,
                    "modern final-B spacing");
            runOnMainSync(() -> a.composer.flip("think"));
            Thread.sleep(120);
            check(a.composer.activeTools != null && a.composer.activeTools.thinking, "modern atom created");
            check(atomPhase() > 0.05f && atomPhase() < 0.95f, "modern atom running");
            Thread.sleep(500);
            check(atomPhase() > 0.99f, "modern atom done");
            capture("modern-atom");
            runOnMainSync(() -> a.composer.flip("web"));
            check(!frontAtom(), "modern search front");
            check(backStep() < 0.5f && globePhase() < 0.2f, "modern back start");
            runOnMainSync(() -> {});
            Thread.sleep(300);
            check(backStep() > 0.9f, "modern back done");
            check(atomPhase() > 0.99f, "modern rear atom static");
            check(globePhase() > 0.02f && globePhase() < 0.95f, "modern globe delayed");
            capture("modern-both-mid");
            Thread.sleep(600);
            check(globePhase() > 0.99f, "modern globe done");
            capture("modern-search-front");
            check("globe".equals(a.pref.getString("tool_front", "")), "modern front pref globe");

            // 重建输入区模拟重启：双开时 front 从 tool_front 恢复。
            runOnMainSync(() -> a.build());
            Thread.sleep(500);
            check(a.composer.activeTools != null && !frontAtom(), "modern front restored");
            check(atomPhase() > 0.99f && globePhase() > 0.99f, "modern restored settled");
            capture("modern-restored");

            // 后开思考：思考回到中心，搜索后退。
            runOnMainSync(() -> a.composer.flip("think"));
            Thread.sleep(550);
            runOnMainSync(() -> a.composer.flip("think"));
            check(frontAtom(), "modern atom front");
            check(backStep() < 0.5f && atomPhase() < 0.2f, "modern atom start");
            Thread.sleep(300);
            check(backStep() > 0.9f, "modern atom back done");
            Thread.sleep(550);
            check(atomPhase() > 0.99f && globePhase() > 0.99f, "modern atom front settled");
            check("atom".equals(a.pref.getString("tool_front", "")), "modern front pref atom");
            capture("modern-atom-front");
            runOnMainSync(() -> a.build());
            Thread.sleep(500);
            check(frontAtom(), "modern atom restored");

            // 工具菜单中的原子/地球也更新为同一套绘制。
            runOnMainSync(() -> a.composer.toggle());
            Thread.sleep(600);
            capture("modern-menu");
            check(hasText("深度思考") && hasText("联网搜索"), "modern menu labels");
            runOnMainSync(() -> a.composer.close());

            // 系统布局预览里的工具图标也换成新绘制（静态 active）。
            runOnMainSync(() -> setup(false, false, false, null));
            runOnMainSync(() -> a.settings.page("个性化"));
            Thread.sleep(600);
            capture("layout-preview");
            check(hasText("远古布局") && hasText("深度思考"), "layout preview");
            runOnMainSync(() -> a.settings.reset());
            result.putString("measure", log.toString());
        } catch (Throwable e) {
            result.putString("failure", log + android.util.Log.getStackTraceString(e));
        } finally {
            finish(result.containsKey("failure") ? 0 : -1, result);
        }
    }
}
