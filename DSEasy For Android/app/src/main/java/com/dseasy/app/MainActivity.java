package com.dseasy.app;

import static android.view.Gravity.*;

import static com.dseasy.app.Store.*;

import android.animation.*;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.text.*;
import android.view.*;
import android.webkit.*;
import android.widget.*;

import androidx.activity.OnBackPressedCallback;
import androidx.core.view.*;

import io.noties.markwon.*;

import org.json.*;

import java.io.*;
import java.util.*;

public final class MainActivity extends Ui {
    final ArrayList<Chat> chats = new ArrayList<>();
    Chat current = new Chat();
    FrameLayout page, screen, drawer, overlay;
    View blocker, drawerShade;
    View top, home, jump;
    TextView title;
    LinearLayout titlePill, titleList;
    View titleBackdrop;
    boolean titleExpanded;
    android.animation.ValueAnimator titleAnim;
    int titleExtra, titleAnimTicket;
    static final int SPLASH_BLUE = 0xff3155cf;
    FrameLayout splash;
    WebView splashWeb;
    ImageView splashLogo;
    final Handler splashHandler = new Handler(Looper.getMainLooper());
    boolean splashWebReady, splashAppReady, splashReadySent, splashFinishing, splashRevealed;
    ListView list;
    Conversation messages;
    Composer composer;
    Media media;
    Voice voice;
    Settings settings;
    Markwon markdown, quietMarkdown;
    final java.util.concurrent.ExecutorService markdownWorker =
            java.util.concurrent.Executors.newSingleThreadExecutor();
    int drawerWidth, topInset, bottomInset;
    ChatMotion motion;
    View topFade, menu;
    Sidebar sidebarView;
    boolean stick = true, keyboard, ready, wide, textSelecting;
    ActionMode textActionMode;
    float offset;
    Runnable dismiss;

    // 双击收/放上下栏：只跟踪 tap，长按与滑动原样交给 TextView/列表。
    long tapDownAt, lastTapAt, secondDownAt;
    float tapDownX, tapDownY, lastTapX, lastTapY, secondDownX, secondDownY;
    boolean tapCandidate, secondTap, secondMoved;

    Markwon createMarkdown() {
        return buildMarkdown(false);
    }

    Markwon createQuietMarkdown() {
        return buildMarkdown(true);
    }

    Markwon buildMarkdown(boolean quiet) {
        Markwon.Builder builder =
                Markwon.builder(this)
                        .usePlugin(io.noties.markwon.ext.tables.TablePlugin.create(this))
                        .usePlugin(io.noties.markwon.ext.strikethrough.StrikethroughPlugin.create())
                        .usePlugin(io.noties.markwon.linkify.LinkifyPlugin.create())
                        .usePlugin(Citations.markdownPlugin(soft, accent));
        if (quiet) {
            builder.usePlugin(
                    new AbstractMarkwonPlugin() {
                        @Override
                        public void configureTheme(
                                io.noties.markwon.core.MarkwonTheme.Builder theme) {
                            theme.blockMargin(dp(8))
                                    .headingTextSizeMultipliers(
                                            new float[] {1.28f, 1.14f, 1.07f, 1f, 1f, 1f})
                                    .headingBreakHeight(0)
                                    .isLinkUnderlined(false);
                        }
                    });
        }
        return builder.build();
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        store = new Store(this);
        pref = store.prefs;
        colors();
        markdown = createMarkdown();
        quietMarkdown = createQuietMarkdown();
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        root = new FrameLayout(this);
        setContentView(root);
        root.setBackgroundColor(bg);
        showSplash();
        media = new Media(this);
        voice = new Voice(this);
        settings = new Settings(this);
        ViewCompat.setOnApplyWindowInsetsListener(
                root,
                (v, insets) -> {
                    var sys =
                            insets.getInsets(
                                    WindowInsetsCompat.Type.systemBars()
                                            | WindowInsetsCompat.Type.displayCutout());
                    int ime = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom;
                    topInset = sys.top;
                    bottomInset = sys.bottom;
                    keyboard = ime > sys.bottom;
                    root.setPadding(sys.left, sys.top, sys.right, Math.max(ime, sys.bottom));
                    if (composer != null) {
                        composer.ime(keyboard);
                        if (keyboard) showBars(true);
                    }
                    return insets;
                });
        getOnBackPressedDispatcher()
                .addCallback(
                        this,
                        new OnBackPressedCallback(true) {
                            public void handleOnBackPressed() {
                                if (splash != null) return;
                                if (voice.active) {
                                    voice.cancel();
                                    return;
                                }
                                if (dismiss != null) {
                                    dismiss.run();
                                    return;
                                }
                                if (settings.back()) return;
                                if (titleExpanded) {
                                    collapseTitle();
                                    return;
                                }
                                if (offset > 0) {
                                    drawer(false);
                                    return;
                                }
                                if (composer != null && composer.back()) return;
                                moveTaskToBack(true);
                            }
                        });
        store.disk.execute(
                () -> {
                    try {
                        store.unlock();
                    } catch (Exception e) {
                        ui.post(() -> toast("密钥无法解锁，请重新填写"));
                    }
                    List<Chat> restored = store.index();
                    ui.post(
                            () -> {
                                if (isDestroyed()) return;
                                chats.addAll(restored);
                                ready = true;
                                build();
                                // 个性化 · 重开应用后：0 新对话 / 1 上次对话（默认保持旧行为）。
                                // 只有进程冷启动会走到这里；后台未杀时恢复 Activity 不会清掉当前会话。
                                if (pref.getInt("startup", 1) == 1) {
                                    String last = pref.getString("last", "");
                                    for (Chat c : chats)
                                        if (c.deleted == 0 && c.id.equals(last)) {
                                            open(c);
                                            break;
                                        }
                                }
                                splashReady();
                            });
                });
    }

    @Override
    public void onConfigurationChanged(Configuration cfg) {
        super.onConfigurationChanged(cfg);
        if (ready) {
            voice.cancel();
            media.stopCamera();
            closeLayer();
            settings.reset();
            build();
        }
    }

    @Override
    protected void onPause() {
        voice.cancel();
        super.onPause();
    }

    @Override
    protected void onStop() {
        media.stopCamera();
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        splashHandler.removeCallbacksAndMessages(null);
        if (splashWeb != null) {
            splashWeb.removeAllViews();
            splashWeb.destroy();
        }
        for (Chat s : chats) if (s.job != null) s.job.cancel();
        dragVelocity.recycle();
        if (motion != null) motion.cancel();
        if (slide != null) slide.cancel();
        if (serviceStarted) stopService(new Intent(this, GenerationService.class));
        voice.release();
        markdownWorker.shutdownNow();
        store.disk.execute(store::close);
        store.disk.shutdown();
        super.onDestroy();
    }

    void syncSound(Glyph sound) {
        boolean reading = voice.isReading();
        boolean auto = pref.getBoolean("speak", false);
        sound.set(reading ? "pause" : "speaker", (reading || auto) ? accent : ink);
        sound.setContentDescription(tr(reading ? "停止朗读" : "自动朗读"));
    }

    void build() {
        if (slide != null) slide.cancel();
        pendingFollow = null;
        if (titleAnim != null) {
            titleAnim.cancel();
            titleAnim = null;
        }
        titleExpanded = false;
        titleBackdrop = null;
        titlePill = null;
        titleList = null;
        titleExtra = 0;
        colors();
        root.removeAllViews();
        root.setBackgroundColor(bg);
        offset = 0;
        if (motion != null) motion.cancel();
        sidebarView = null;
        topFade = null;
        motion = new ChatMotion(this);
        stick = true;
        screen = new FrameLayout(this);
        root.addView(screen, f(MATCH, MATCH, TOP));
        wide = isLandscape();
        int windowW = getResources().getDisplayMetrics().widthPixels;
        drawerWidth =
                isLandscape()
                        ? Math.max(dp(220), Math.min(dp(340), windowW / 3))
                        : Math.min(dp(400), (int) (windowW * (modern ? .85f : .80f)));
        drawer = new FrameLayout(this);
        drawer.setBackgroundColor(gray);
        screen.addView(drawer, new FrameLayout.LayoutParams(drawerWidth, MATCH, START));
        drawer.setTranslationX(-drawerWidth);
        drawer.setVisibility(View.INVISIBLE);
        drawerShade = new View(this);
        drawerShade.setBackground(
                new android.graphics.drawable.GradientDrawable(
                        android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT,
                        new int[] {Color.TRANSPARENT, dark ? 0x44000000 : 0x10000000}));
        screen.addView(drawerShade, f(28, MATCH, START));
        drawerShade.setTranslationX(-dp(28));
        page = new FrameLayout(this);
        // root 已经铺满画布，推挤侧栏与聊天页没有重叠区域。
        screen.addView(page, f(MATCH, MATCH, TOP));
        glass = glass && Build.VERSION.SDK_INT >= 31 && root.isHardwareAccelerated();
        list = glass && Build.VERSION.SDK_INT >= 31 ? new GlassChatList(this) : new ListView(this);
        list.setDivider(null);
        list.setVerticalScrollBarEnabled(false);
        list.setClipToPadding(false);
        list.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);
        list.setSelector(android.R.color.transparent);
        page.addView(list, f(MATCH, MATCH, TOP));
        messages = new Conversation(this);
        list.setAdapter(messages);
        LinearLayout greeting = col();
        greeting.setGravity(CENTER);
        TextView logo = txt("EASYTOME", 26, accent);
        logo.setTypeface(Typeface.DEFAULT_BOLD);
        logo.setLetterSpacing(.045f);
        logo.setGravity(CENTER);
        greeting.addView(logo);
        gap(greeting, 14);
        TextView welcome = txt(tr("你好，让我们开始聊天吧"), 18, ink);
        welcome.setTypeface(Typeface.DEFAULT_BOLD);
        welcome.setGravity(CENTER);
        greeting.addView(welcome);
        home = greeting;
        page.addView(home, f(MATCH, WRAP, CENTER, 0, 0, 0, 72));
        if (!glass) {
            topFade = new View(this);
            topFade.setBackground(chatFade(true));
            page.addView(topFade, f(MATCH, 72, TOP));
        }
        FrameLayout bar = new FrameLayout(this);
        top = bar;
        page.addView(bar, f(MATCH, 60, TOP));
        Glyph menuKey =
                icon(
                        "menu",
                        "打开侧栏",
                        ink,
                        22,
                        () -> {
                            collapseTitle();
                            drawer(offset < drawerWidth * .5f);
                        });
        lens(menuKey, 24);
        menu = menuKey;
        bar.addView(menuKey, f(48, 48, START | TOP, 12, 6, 0, 0));
        bar.setClipChildren(false);
        titlePill = new LinearLayout(this);
        titlePill.setOrientation(LinearLayout.VERTICAL);
        titlePill.setClipChildren(true);
        titlePill.setClipToOutline(true);
        titlePill.setClickable(true);
        surface(titlePill, 24, true);
        title = single(current.rows.isEmpty() ? tr(current.label()) : current.label(), 16, ink);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setGravity(CENTER);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setPadding(dp(14), 0, dp(14), 0);
        titlePill.addView(title, l(MATCH, 48));
        titleList = new LinearLayout(this);
        titleList.setOrientation(LinearLayout.VERTICAL);
        titleList.setVisibility(View.GONE);
        titlePill.addView(titleList, l(MATCH, WRAP));
        titlePill.setOnClickListener(
                v -> {
                    haptic(v);
                    toggleTitle();
                });
        titlePill.setOnLongClickListener(
                v -> {
                    haptic(v);
                    collapseTitle();
                    if (chats.contains(current)) rename(current);
                    return true;
                });
        press(titlePill);
        bar.addView(titlePill, f(WRAP, 48, TOP | CENTER_HORIZONTAL, 0, 6, 0, 0));
        LinearLayout actions = row();
        lens(actions, 24);
        Glyph sound =
                icon("speaker", "自动朗读", pref.getBoolean("speak", false) ? accent : ink, 19, null);
        voice.setStateListener(on -> syncSound(sound));
        click(
                sound,
                () -> {
                    collapseTitle();
                    if (voice.isReading()) {
                        boolean auto = pref.getBoolean("speak", false);
                        if (auto) pref.edit().putBoolean("speak", false).apply();
                        voice.stopReading();
                        syncSound(sound);
                        toast(auto ? "已关闭自动朗读" : "已停止朗读");
                        return;
                    }
                    boolean enabled = !pref.getBoolean("speak", false);
                    pref.edit().putBoolean("speak", enabled).apply();
                    if (!enabled) voice.stopReading();
                    syncSound(sound);
                    toast(enabled ? "已开启自动朗读" : "已关闭自动朗读");
                });
        actions.addView(sound, l(48, 48));
        actions.addView(icon("plus", "新建对话", ink, 22, this::fresh), l(48, 48));
        bar.addView(actions, f(WRAP, 48, END | TOP, 0, 6, 12, 0));
        jump = icon("down", "回到底部", ink, 22, this::bottom);
        lens(jump, 24);
        jump.setVisibility(View.INVISIBLE);
        page.addView(jump, f(48, 48, END | BOTTOM, 0, 0, 16, 145));
        final float[] jumpBase = new float[4];
        final boolean[] jumpDragged = {false};
        jump.setOnTouchListener(
                (v, e) -> {
                    switch (e.getActionMasked()) {
                        case MotionEvent.ACTION_DOWN -> {
                            eligible = false;
                            jumpBase[0] = v.getTranslationX();
                            jumpBase[1] = v.getTranslationY();
                            jumpBase[2] = e.getRawX();
                            jumpBase[3] = e.getRawY();
                            jumpDragged[0] = false;
                            v.animate().cancel();
                            v.animate()
                                    .scaleX(.90f)
                                    .scaleY(.90f)
                                    .setDuration(90)
                                    .setInterpolator(OUT)
                                    .start();
                            return true;
                        }
                        case MotionEvent.ACTION_MOVE -> {
                            float dx = e.getRawX() - jumpBase[2];
                            float dy = e.getRawY() - jumpBase[3];
                            if (!jumpDragged[0] && Math.abs(dx) + Math.abs(dy) > dp(6))
                                jumpDragged[0] = true;
                            if (jumpDragged[0]) {
                                float minX = dp(10) - v.getLeft();
                                float minY = dp(10) - v.getTop();
                                v.setTranslationX(Math.max(minX, Math.min(0f, jumpBase[0] + dx)));
                                v.setTranslationY(Math.max(minY, Math.min(0f, jumpBase[1] + dy)));
                                if (glass) list.invalidate();
                            }
                            return true;
                        }
                        case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                            v.animate().cancel();
                            v.animate()
                                    .scaleX(1f)
                                    .scaleY(1f)
                                    .setDuration(220)
                                    .setInterpolator(
                                            new android.view.animation.OvershootInterpolator(1.4f))
                                    .start();
                            if (!jumpDragged[0] && e.getActionMasked() == MotionEvent.ACTION_UP)
                                v.performClick();
                            return true;
                        }
                    }
                    return true;
                });
        composer = new Composer(this);
        page.addView(composer.box, f(MATCH, WRAP, BOTTOM));
        list.setOnScrollListener(motion);
        composer.box.addOnLayoutChangeListener(
                (v, a, b, c, d, e, h, i, j) -> {
                    if (d - b == j - h) return;
                    if (motion.hidden != 0) motion.apply(motion.hidden);
                    int height = d - b + dp(composer.tools && !modern ? 108 : 12);
                    list.setPadding(0, dp(72), 0, height);
                    ((FrameLayout.LayoutParams) jump.getLayoutParams()).bottomMargin = height;
                    jump.requestLayout();
                    if (stick) bottom();
                });
        blocker = new View(this);
        blocker.setVisibility(View.INVISIBLE);
        blocker.setOnClickListener(v -> drawer(false));
        page.addView(blocker, f(MATCH, MATCH, TOP));
        page.addOnLayoutChangeListener(
                (v, l, t, r, b, ol, ot, or, ob) -> {
                    if ((r - l) != (or - ol) && !titleExpanded) applyTitleLayout(false);
                });
        refresh();
        bar.post(() -> applyTitleLayout(false));
        // 首屏稳定后准备不可见的抽屉，首次手势不必同步搭建整棵视图树。
        FrameLayout host = drawer;
        host.postDelayed(
                () -> {
                    if (host == drawer && sidebarView == null && !isDestroyed() && !motion.moving)
                        sidebar();
                },
                320);
        bottom();
        root.requestApplyInsets();
    }

    void showSplash() {
        if (splash != null) return;
        splash = new FrameLayout(this);
        splash.setBackgroundColor(SPLASH_BLUE);
        splash.setClickable(true);
        splash.setOnClickListener(v -> {});
        int size = Math.round(getResources().getDisplayMetrics().widthPixels * .75f);
        splashLogo = new ImageView(this);
        splashLogo.setImageResource(R.drawable.splash_logo);
        splashLogo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        splashLogo.setTranslationY(dp(6));
        splash.addView(splashLogo, new FrameLayout.LayoutParams(size, size, CENTER));
        splashWeb = new WebView(this);
        splashWeb.setBackgroundColor(SPLASH_BLUE);
        WebSettings ws = splashWeb.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(false);
        ws.setAllowFileAccess(false);
        ws.setMediaPlaybackRequiresUserGesture(false);
        ws.setSupportZoom(false);
        splashWeb.setAlpha(0f);
        splashWeb.setWebViewClient(
                new WebViewClient() {
                    public WebResourceResponse shouldInterceptRequest(
                            WebView view, WebResourceRequest request) {
                        return splashAsset(request.getUrl());
                    }
                });
        splashWeb.setWebChromeClient(
                new WebChromeClient() {
                    public void onReceivedTitle(WebView view, String title) {
                        handleSplashTitle(title);
                    }
                });
        splash.addView(splashWeb, new FrameLayout.LayoutParams(MATCH, MATCH));
        ViewGroup content = findViewById(android.R.id.content);
        content.addView(splash, new FrameLayout.LayoutParams(MATCH, MATCH));
        setSplashBars();
        splashWeb.loadUrl("https://splash.local/splash/index.html");
        splashHandler.postDelayed(this::pollSplash, 160);
        splashHandler.postDelayed(
                () -> {
                    if (splash != null && !splashFinishing) finishSplash();
                },
                9000);
    }

    void splashReady() {
        if (splash == null) return;
        splashAppReady = true;
        setSplashBars();
        syncSplashReady();
    }

    WebResourceResponse splashAsset(Uri url) {
        if (url == null || !"splash.local".equals(url.getHost())) return null;
        String path = url.getPath();
        if (path == null) return null;
        String asset = path.startsWith("/") ? path.substring(1) : path;
        if (!asset.startsWith("splash/")) return null;
        try {
            InputStream in = getAssets().open(asset);
            String mime;
            if (asset.endsWith(".html")) mime = "text/html";
            else if (asset.endsWith(".js")) mime = "application/javascript";
            else if (asset.endsWith(".css")) mime = "text/css";
            else if (asset.endsWith(".json")) mime = "application/json";
            else if (asset.endsWith(".png")) mime = "image/png";
            else if (asset.endsWith(".jpg") || asset.endsWith(".jpeg")) mime = "image/jpeg";
            else if (asset.endsWith(".svg")) mime = "image/svg+xml";
            else if (asset.endsWith(".woff2")) mime = "font/woff2";
            else if (asset.endsWith(".woff")) mime = "font/woff";
            else mime = "application/octet-stream";
            boolean text =
                    mime.startsWith("text/")
                            || mime.contains("json")
                            || mime.contains("javascript")
                            || mime.contains("svg");
            WebResourceResponse r = new WebResourceResponse(mime, text ? "utf-8" : null, in);
            Map<String, String> headers = new HashMap<>();
            headers.put("Access-Control-Allow-Origin", "*");
            headers.put("Cache-Control", "no-store");
            r.setResponseHeaders(headers);
            return r;
        } catch (Exception e) {
            return null;
        }
    }

    void pollSplash() {
        if (splash == null || splashWeb == null || splashFinishing) return;
        splashWeb.evaluateJavascript(
                "document.title",
                value -> {
                    if (value == null) return;
                    String t = value;
                    if (t.length() >= 2 && t.charAt(0) == '"' && t.charAt(t.length() - 1) == '"') {
                        try {
                            t = new JSONArray("[" + value + "]").optString(0);
                        } catch (Exception e) {
                            t = t.substring(1, t.length() - 1);
                        }
                    }
                    handleSplashTitle(t);
                });
        splashHandler.postDelayed(this::pollSplash, 120);
    }

    void handleSplashTitle(String title) {
        if (splash == null || title == null) return;
        boolean web =
                title.equals("DSEASY_READY")
                        || title.startsWith("DSEASY_CYCLE_")
                        || title.equals("DSEASY_FINISH");
        if (!web) return;
        if (!splashWebReady) {
            splashWebReady = true;
            splashHandler.postDelayed(this::revealSplashWeb, 160);
        }
        if (title.equals("DSEASY_FINISH")) finishSplash();
        else syncSplashReady();
    }

    void revealSplashWeb() {
        if (splash == null || splashWeb == null || splashFinishing || splashRevealed) return;
        splashRevealed = true;
        splashWeb.animate().alpha(1f).setDuration(300).start();
        if (splashLogo != null) splashLogo.animate().alpha(0f).setDuration(300).start();
    }

    void syncSplashReady() {
        if (!splashAppReady || !splashWebReady || splashReadySent || splashWeb == null) return;
        splashWeb.evaluateJavascript(
                "window.dseasySetAppReady && window.dseasySetAppReady(true);", null);
        splashReadySent = true;
    }

    void finishSplash() {
        if (splash == null || splashFinishing || !splashAppReady) return;
        splashFinishing = true;
        splashHandler.removeCallbacksAndMessages(null);
        splash.animate().alpha(0f).setDuration(300).withEndAction(this::removeSplash).start();
    }

    void removeSplash() {
        if (splash != null) {
            ViewGroup parent = (ViewGroup) splash.getParent();
            if (parent != null) parent.removeView(splash);
        }
        if (splashWeb != null) {
            splashWeb.removeAllViews();
            splashWeb.destroy();
        }
        splash = null;
        splashWeb = null;
        splashLogo = null;
        splashFinishing = false;
        splashRevealed = false;
        splashReadySent = false;
        splashWebReady = false;
        splashAppReady = false;
        colors();
        glass = glass && root.isHardwareAccelerated();
    }

    void setSplashBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null)
                c.setSystemBarsAppearance(
                        0,
                        WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                                | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS);
        }
    }

    void showBars(boolean value) {
        motion.settle(!value);
    }

    float textScale() {
        if (pref.getBoolean("fontFollow", true)) return 1f;
        return Math.max(.85f, Math.min(1.3f, pref.getFloat("fontScale", 1f)));
    }

    void applyFontScale() {
        if (messages != null) {
            messages.cache.evictAll();
            for (int i = 0; i < list.getChildCount(); i++) list.getChildAt(i).setTag(null);
            messages.notifyDataSetChanged();
        }
        if (composer != null && composer.input != null)
            composer.input.setTextSize(16 * textScale());
    }

    // ---------- 顶栏会话胶囊：原位展开（鸿蒙 ChatTopBar 的等价） ----------

    void setTitle(String t) {
        if (title == null || TextUtils.equals(title.getText(), t)) return;
        title.setText(t);
        applyTitleLayout(top != null && top.getWidth() > 0);
    }

    void recentList() {
        titleList.removeAllViews();
        titleList.setPadding(dp(6), dp(6), dp(6), dp(6));
        ArrayList<Chat> recents = new ArrayList<>();
        for (Chat c : chats) if (c != current && c.deleted == 0) recents.add(c);
        recents.sort((a, b) -> Long.compare(b.time, a.time));
        int listH = dp(12);
        if (recents.isEmpty()) {
            TextView empty = txt(tr("暂无历史对话"), 13, sub);
            empty.setGravity(CENTER);
            titleList.addView(empty, l(MATCH, 40));
            listH += dp(40);
        } else {
            int n = Math.min(3, recents.size());
            for (int i = 0; i < n; i++) {
                Chat s = recents.get(i);
                TextView row = single(s.label(), 14, ink);
                row.setGravity(CENTER);
                row.setPadding(dp(12), 0, dp(12), 0);
                click(
                        row,
                        () -> {
                            collapseTitle();
                            open(s);
                        });
                titleList.addView(row, l(MATCH, 42));
                if (i < n - 1) gap(titleList, 2);
            }
            listH += n * dp(42) + (n - 1) * dp(2);
        }
        titleExtra = listH;
    }

    void toggleTitle() {
        if (titleExpanded) collapseTitle();
        else expandTitle();
    }

    void expandTitle() {
        if (titleExpanded) return;
        titleExpanded = true;
        recentList();
        titleList.setVisibility(View.VISIBLE);
        showTitleBackdrop();
        applyTitleLayout(true);
    }

    void collapseTitle() {
        if (!titleExpanded) return;
        titleExpanded = false;
        hideTitleBackdrop();
        applyTitleLayout(true);
    }

    void showTitleBackdrop() {
        if (titleBackdrop != null || page == null) return;
        View v = new View(this);
        v.setBackgroundColor(Color.TRANSPARENT);
        v.setOnClickListener(x -> collapseTitle());
        titleBackdrop = v;
        page.addView(v, f(MATCH, MATCH, TOP));
        page.bringChildToFront(top);
    }

    void hideTitleBackdrop() {
        if (titleBackdrop == null) return;
        page.removeView(titleBackdrop);
        titleBackdrop = null;
    }

    void applyTitleLayout(boolean animate) {
        if (titlePill == null) return;
        int barW =
                top != null && top.getWidth() > 0
                        ? top.getWidth()
                        : getResources().getDisplayMetrics().widthPixels;
        int maxW = Math.max(dp(64), barW - dp(232));
        int preferred =
                (int) Math.ceil(title.getPaint().measureText(title.getText().toString())) + dp(28);
        int collapsed = Math.min(maxW, Math.max(dp(96), preferred));
        int targetW = titleExpanded ? maxW : collapsed;
        int targetH = dp(48) + (titleExpanded ? titleExtra : 0);
        int targetTopH = dp(6) + targetH + dp(6);
        int ticket = ++titleAnimTicket;
        if (titleAnim != null) titleAnim.cancel();
        android.view.ViewGroup.LayoutParams pl = titlePill.getLayoutParams();
        int startW = pl.width > 0 ? pl.width : titlePill.getWidth();
        int startH = pl.height > 0 ? pl.height : titlePill.getHeight();
        int startTop = top != null && top.getHeight() > 0 ? top.getHeight() : dp(60);
        if (!animate || (startW == targetW && startH == targetH && startTop == targetTopH)) {
            setTitlePill(targetW, targetH);
            setTopBarHeight(targetTopH);
            if (!titleExpanded) titleList.setVisibility(View.GONE);
            return;
        }
        titleAnim = android.animation.ValueAnimator.ofFloat(0f, 1f);
        titleAnim.setDuration(280);
        titleAnim.setInterpolator(OUT);
        titleAnim.addUpdateListener(
                anim -> {
                    if (ticket != titleAnimTicket) return;
                    float t = (float) anim.getAnimatedValue();
                    setTitlePill(
                            Math.round(startW + (targetW - startW) * t),
                            Math.round(startH + (targetH - startH) * t));
                    setTopBarHeight(Math.round(startTop + (targetTopH - startTop) * t));
                });
        titleAnim.addListener(
                new AnimatorListenerAdapter() {
                    public void onAnimationEnd(android.animation.Animator a) {
                        if (ticket != titleAnimTicket) return;
                        titleAnim = null;
                        if (!titleExpanded) titleList.setVisibility(View.GONE);
                    }
                });
        titleAnim.start();
    }

    void setTitlePill(int w, int h) {
        if (titlePill == null) return;
        android.view.ViewGroup.LayoutParams lp = titlePill.getLayoutParams();
        if (lp.width == w && lp.height == h) return;
        lp.width = w;
        lp.height = h;
        titlePill.setLayoutParams(lp);
    }

    void setTopBarHeight(int h) {
        if (top == null) return;
        android.view.ViewGroup.LayoutParams lp = top.getLayoutParams();
        if (lp.height == h) return;
        lp.height = h;
        top.setLayoutParams(lp);
    }

    void refresh() {
        if (!ready) return;
        setTitle(current.rows.isEmpty() ? tr(current.label()) : current.label());
        boolean empty = current.rows.isEmpty() && !current.running();
        home.setVisibility(empty && current.loaded ? View.VISIBLE : View.GONE);
        messages.notifyDataSetChanged();
        composer.update();
        if (stick) bottom();
    }

    // 等最后一行完成排版再对齐。多次增量更新只注册一次，回看时立刻让出滚动控制权。
    ListView pendingFollow;

    void followLive() {
        final ListView target = list;
        if (!stick || pendingFollow == target) return;
        pendingFollow = target;
        androidx.core.view.OneShotPreDrawListener.add(
                target,
                () -> {
                    if (target != list) return;
                    pendingFollow = null;
                    if (!stick || target.getChildCount() == 0) return;
                    int end = messages.getCount() - 1;
                    if (target.getLastVisiblePosition() != end) {
                        target.setSelection(end);
                        followLive();
                        return;
                    }
                    View last = target.getChildAt(target.getChildCount() - 1);
                    int overflow =
                            last.getBottom() - target.getHeight() + target.getPaddingBottom();
                    if (overflow <= 0) return;
                    if (overflow >= target.getHeight() - 1) {
                        target.setSelectionFromTop(
                                end,
                                target.getHeight()
                                        - target.getPaddingTop()
                                        - target.getPaddingBottom()
                                        - last.getHeight());
                    } else {
                        target.scrollListBy(overflow);
                    }
                });
        if (!target.isLayoutRequested()) target.invalidate();
    }

    void bottom() {
        stick = true;
        jump.setVisibility(View.INVISIBLE);
        int end = messages.getCount() - 1;
        if (end < 0) return;
        if (list.getLastVisiblePosition() != end) list.setSelection(end);
        followLive();
    }

    void fresh() {
        open(new Chat());
    }

    void open(Chat s) {
        collapseTitle();
        if (dismiss != null) closeLayer();
        voice.cancel();
        voice.stopReading();
        hideKeyboard();
        composer.close();
        drawer(false);
        messages.cache.evictAll();
        current = s;
        pref.edit().putString("last", s.id).apply();
        s.unread = false;
        stick = true;
        showBars(true);
        composer.bind();
        refresh();
        if (!s.loaded) {
            store.disk.execute(
                    () -> {
                        var data = store.rows(s.id);
                        ui.post(
                                () -> {
                                    if (!s.loaded) {
                                        s.rows.addAll(data);
                                        s.loaded = true;
                                    }
                                    if (current == s) refresh();
                                });
                    });
        }
        if (chats.contains(s)) store.save(s, -1);
    }

    void recent() {
        ArrayList<Chat> recents = new ArrayList<>();
        for (Chat c : chats) if (c != current && c.deleted == 0) recents.add(c);
        recents.sort((a, b) -> Long.compare(b.time, a.time));
        LinearLayout panel = col();
        surface(panel, 24, true);
        pad(panel, 8, 6);
        for (Chat s : recents.subList(0, Math.min(3, recents.size()))) {
            TextView label = single(s.label(), 15, ink);
            label.setGravity(CENTER);
            panel.addView(click(label, () -> open(s)), l(MATCH, 48));
        }
        if (recents.isEmpty())
            panel.addView(button("暂无历史对话", hint, this::closeLayer), l(MATCH, 46));
        if (chats.contains(current))
            panel.addView(
                    button(
                            "重命名",
                            accent,
                            () -> {
                                closeLayer();
                                rename(current);
                            }),
                    l(MATCH, 44));
        popup(panel, f(260, WRAP, TOP | CENTER_HORIZONTAL, 0, 58, 0, 0));
    }

    void popup(View v, FrameLayout.LayoutParams params) {
        closeLayer();
        overlay = new FrameLayout(this);
        root.addView(overlay, f(MATCH, MATCH, TOP));
        overlay.setOnClickListener(x -> closeLayer());
        v.setClickable(true);
        overlay.addView(v, params);
        dismiss = this::closeLayer;
        v.setAlpha(0);
        v.setTranslationY(dp(10));
        v.animate().alpha(1).translationY(0).setDuration(185).start();
    }

    void closeLayer() {
        root.setBackgroundColor(bg);
        if (overlay != null) root.removeView(overlay);
        overlay = null;
        dismiss = null;
    }

    void rename(Chat c) {
        edit(
                "重命名",
                c.title,
                t -> {
                    c.title = t;
                    c.locked = true;
                    store.save(c, -1);
                    if (c == current) setTitle(t);
                    if (offset > 0) sidebar();
                });
    }

    void archive(Chat s, boolean deleted) {
        if (s.running()) stop(s);
        s.deleted = deleted ? System.currentTimeMillis() : 0;
        store.save(s, -1);
        if (s == current) fresh();
        else if (offset > 0) sidebar();
    }

    float startX, startY, baseOffset;
    boolean dragging, eligible;
    final VelocityTracker dragVelocity = VelocityTracker.obtain();

    boolean canToggleBars() {
        return ready
                && splash == null
                && overlay == null
                && !settings.showing()
                && !voice.active
                && !keyboard
                && !composer.input.hasFocus()
                && !composer.tools
                && !titleExpanded
                && (current == null || !current.running())
                && offset == 0f
                && !dragging;
    }

    boolean selectionLocked() {
        if (textSelecting) return true;
        View focus = getCurrentFocus();
        if (focus instanceof TextView && !(focus instanceof EditText)) {
            TextView t = (TextView) focus;
            int start = t.getSelectionStart(), end = t.getSelectionEnd();
            return t.isTextSelectable() && start >= 0 && end > start;
        }
        return false;
    }

    void toggleBarsFromDoubleTap() {
        if (!canToggleBars()) return;
        boolean hide = motion.barsVisible;
        boolean atEnd = !list.canScrollVertically(1);
        motion.settle(hide);
        // 鸿蒙：收起状态下双击展开时，如果原本就在底部，补一次到底。
        if (!hide && atEnd) {
            ui.postDelayed(
                    () -> {
                        if (ready && motion.barsVisible && !motion.moving) bottom();
                    },
                    80);
        }
    }

    // 双击的第二下在 ACTION_DOWN 就吞掉，避免可选中 TextView 的双击选词；
    // 第一下和长按仍完整交给消息文本。
    boolean handleDoubleTapBars(MotionEvent ev) {
        int action = ev.getActionMasked();
        ViewConfiguration vc = ViewConfiguration.get(this);
        int doubleTimeout = ViewConfiguration.getDoubleTapTimeout();
        int longPress = ViewConfiguration.getLongPressTimeout();
        float slop = vc.getScaledTouchSlop();
        float doubleSlop = vc.getScaledDoubleTapSlop();
        if (action == MotionEvent.ACTION_DOWN && ev.getPointerCount() > 1) {
            secondTap = false;
            tapCandidate = false;
            lastTapAt = 0;
            return false;
        }
        if (secondTap) {
            if (action == MotionEvent.ACTION_MOVE
                    || action == MotionEvent.ACTION_POINTER_DOWN
                    || action == MotionEvent.ACTION_POINTER_UP) {
                if (ev.getPointerCount() > 1
                        || Math.hypot(ev.getX() - secondDownX, ev.getY() - secondDownY)
                                > slop)
                    secondMoved = true;
            } else if (action == MotionEvent.ACTION_UP) {
                boolean toggle =
                        !secondMoved
                                && ev.getPointerCount() == 1
                                && ev.getEventTime() - secondDownAt < longPress;
                secondTap = false;
                lastTapAt = 0;
                if (toggle) toggleBarsFromDoubleTap();
                return true;
            } else if (action == MotionEvent.ACTION_CANCEL) {
                secondTap = false;
                lastTapAt = 0;
                return true;
            }
            return true;
        }
        switch (action) {
            case MotionEvent.ACTION_DOWN -> {
                if (lastTapAt != 0
                        && ev.getEventTime() - lastTapAt <= doubleTimeout
                        && Math.hypot(ev.getX() - lastTapX, ev.getY() - lastTapY) <= doubleSlop
                        && doubleTapAllowedAt(ev.getX(), ev.getY())) {
                    secondTap = true;
                    secondMoved = false;
                    secondDownAt = ev.getEventTime();
                    secondDownX = ev.getX();
                    secondDownY = ev.getY();
                    tapCandidate = false;
                    lastTapAt = 0;
                    return true;
                }
                lastTapAt = 0;
                tapDownAt = ev.getEventTime();
                tapDownX = ev.getX();
                tapDownY = ev.getY();
                tapCandidate = doubleTapAllowedAt(ev.getX(), ev.getY());
            }
            case MotionEvent.ACTION_MOVE -> {
                if (tapCandidate
                        && (ev.getPointerCount() > 1
                                || Math.hypot(ev.getX() - tapDownX, ev.getY() - tapDownY) > slop))
                    tapCandidate = false;
            }
            case MotionEvent.ACTION_UP -> {
                if (tapCandidate
                        && ev.getPointerCount() == 1
                        && ev.getEventTime() - tapDownAt < longPress
                        && ev.getEventTime() - tapDownAt >= 0) {
                    lastTapAt = ev.getEventTime();
                    lastTapX = ev.getX();
                    lastTapY = ev.getY();
                } else {
                    lastTapAt = 0;
                }
                tapCandidate = false;
            }
            case MotionEvent.ACTION_CANCEL -> {
                tapCandidate = false;
                lastTapAt = 0;
            }
            default -> {}
        }
        return false;
    }

    boolean doubleTapAllowedAt(float x, float y) {
        if (!canToggleBars()) return false;
        int[] origin = new int[2];
        list.getLocationInWindow(origin);
        if (x < origin[0]
                || y < origin[1]
                || x >= origin[0] + list.getWidth()
                || y >= origin[1] + list.getHeight()) return false;
        View hit = hitView(list, x - origin[0], y - origin[1]);
        View selectable = null;
        for (View v = hit; v != null && v != list; ) {
            if (selectable == null && v instanceof TextView && ((TextView) v).isTextSelectable())
                selectable = v;
            // 操作行、来源胶囊、CoT 头部等可点控件不参与双击收栏；可选文本例外。
            if (v != selectable && v.isClickable()) return false;
            ViewParent parent = v.getParent();
            v = parent instanceof View ? (View) parent : null;
        }
        return true;
    }

    View hitView(ViewGroup parent, float x, float y) {
        for (int i = parent.getChildCount() - 1; i >= 0; i--) {
            View child = parent.getChildAt(i);
            if (child.getVisibility() != View.VISIBLE) continue;
            float left = child.getX(), top = child.getY();
            if (x < left || y < top || x >= left + child.getWidth() || y >= top + child.getHeight())
                continue;
            if (child instanceof ViewGroup) {
                View deeper = hitView((ViewGroup) child, x - left, y - top);
                return deeper != null ? deeper : child;
            }
            return child;
        }
        return null;
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent ev) {
        if (ready && voice.active && voice.hold && voice.recording) {
            switch (ev.getActionMasked()) {
                case MotionEvent.ACTION_MOVE -> voice.mark(ev.getRawY() < composer.downY - dp(66));
                case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (voice.abort || ev.getActionMasked() == MotionEvent.ACTION_CANCEL)
                        voice.cancel();
                    else voice.finish(true);
                    composer.input.cancelLongPress();
                    composer.held = false;
                }
            }
            return true;
        }
        if (ready
                && ev.getActionMasked() == MotionEvent.ACTION_DOWN
                && composer.tools
                && !modern
                && ev.getRawY()
                        < page.getY()
                                + topInset
                                + page.getHeight()
                                - composer.box.getHeight()
                                - dp(96)
                && offset == 0) {
            composer.close();
            return true;
        }
        if (!ready || overlay != null || settings.showing() || voice.active)
            return super.dispatchTouchEvent(ev);
        if (handleDoubleTapBars(ev)) return true;
        float x = ev.getX(), dx = x - startX, dy = ev.getY() - startY;
        switch (ev.getActionMasked()) {
            case MotionEvent.ACTION_DOWN -> {
                dragging = false;
                startX = x;
                startY = ev.getY();
                baseOffset = offset;
                dragVelocity.clear();
                dragVelocity.addMovement(ev);
                eligible =
                        offset > 0
                                || (!keyboard
                                        && startY
                                                < page.getHeight()
                                                        + topInset
                                                        - composer.box.getHeight());
                // 长按/拖选区不能被当成右滑开抽屉；选区结束后恢复。
                if (selectionLocked()) eligible = false;
            }
            case MotionEvent.ACTION_MOVE -> {
                dragVelocity.addMovement(ev);
                if (!dragging && selectionLocked()) eligible = false;
                if (!dragging && Math.abs(dy) > dp(10)) eligible = false;
                if (eligible
                        && !dragging
                        && Math.abs(dx) > dp(8)
                        && Math.abs(dx) > Math.abs(dy) * 1.6
                        && (offset > 0 || dx > 0)) {
                    dragging = true;
                    if (slide != null && slide.isRunning()) {
                        slide.cancel();
                        baseOffset = offset;
                    }
                    MotionEvent cancel = MotionEvent.obtain(ev);
                    cancel.setAction(MotionEvent.ACTION_CANCEL);
                    super.dispatchTouchEvent(cancel);
                    cancel.recycle();
                    prepareDrawer();
                }
                if (dragging) {
                    shift(baseOffset + dx);
                    return true;
                }
            }
            case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (dragging) {
                    dragging = false;
                    dragVelocity.addMovement(ev);
                    dragVelocity.computeCurrentVelocity(1000);
                    float vx = dragVelocity.getXVelocity();
                    boolean opened = baseOffset > drawerWidth * .5f;
                    boolean open =
                            Math.abs(vx) > dp(500)
                                    ? vx > 0
                                    : opened
                                            ? dx >= -dp(7)
                                            : dx > dp(14) || offset > drawerWidth * .35f;
                    drawer(ev.getActionMasked() == MotionEvent.ACTION_CANCEL ? opened : open);
                    return true;
                }
            }
        }
        return super.dispatchTouchEvent(ev);
    }

    android.animation.ValueAnimator slide;

    void shift(float x) {
        offset = Math.max(0, Math.min(drawerWidth, x));
        drawer.setTranslationX(offset - drawerWidth);
        page.setTranslationX(offset);
        drawerShade.setTranslationX(offset - dp(28));
        if (wide) {
            // 鸿蒙横屏/宽屏：聊天页宽度随抽屉收窄并重新排版，而不是整页被推出屏幕。
            int full =
                    screen != null && screen.getWidth() > 0
                            ? screen.getWidth()
                            : getResources().getDisplayMetrics().widthPixels;
            int target = Math.max(1, full - Math.round(offset));
            ViewGroup.LayoutParams lp = page.getLayoutParams();
            if (lp.width != target) {
                lp.width = target;
                page.setLayoutParams(lp);
            }
            if (blocker != null) blocker.setVisibility(View.GONE);
        } else {
            ViewGroup.LayoutParams lp = page.getLayoutParams();
            if (lp.width != MATCH) {
                lp.width = MATCH;
                page.setLayoutParams(lp);
            }
            if (blocker != null) blocker.setVisibility(offset > 0 ? View.VISIBLE : View.INVISIBLE);
        }
    }

    boolean isLandscape() {
        int r = getWindowManager().getDefaultDisplay().getRotation();
        return r == android.view.Surface.ROTATION_90 || r == android.view.Surface.ROTATION_270;
    }

    void prepareDrawer() {
        collapseTitle();
        if (drawer.getVisibility() != View.VISIBLE) {
            if (keyboard) hideKeyboard();
            composer.close();
            if (sidebarView == null || !sidebarView.reuse()) sidebar();
            drawer.setVisibility(View.VISIBLE);
        }
    }

    void drawer(boolean open) {
        if (open) collapseTitle();
        if (slide != null) slide.cancel();
        if (open) prepareDrawer();
        if (open && offset == drawerWidth) {
            haptic(drawer);
            return;
        }
        if (!open && offset == 0) {
            drawer.setVisibility(View.INVISIBLE);
            return;
        }

        slide = android.animation.ValueAnimator.ofFloat(offset, open ? drawerWidth : 0);
        slide.setDuration(
                120 + Math.round(110 * Math.abs((open ? 1f : 0f) - offset / drawerWidth)));
        slide.setInterpolator(OUT);
        slide.addUpdateListener(a -> shift((float) a.getAnimatedValue()));
        slide.addListener(
                new android.animation.AnimatorListenerAdapter() {
                    public void onAnimationEnd(android.animation.Animator a) {
                        if (offset == 0) {
                            drawer.setVisibility(View.INVISIBLE);
                        } else if (offset == drawerWidth) haptic(drawer);
                    }
                });
        slide.start();
    }

    void sidebar() {
        sidebarView = new Sidebar(this);
        sidebarView.show();
    }

    void send() {
        if (!current.loaded) return;
        if (store.token.isEmpty()) {
            settings.api();
            return;
        }
        if (current.draft.trim().isEmpty() && current.files.isEmpty() && current.quotes.isEmpty())
            return;
        JSONObject q =
                obj(
                        "role",
                        "user",
                        "text",
                        current.draft.trim(),
                        "files",
                        new JSONArray(current.files),
                        "quotes",
                        new JSONArray(current.quotes),
                        "time",
                        System.currentTimeMillis());
        current.files.clear();
        current.quotes.clear();
        current.draft = "";
        composer.bind();
        hideKeyboard();
        composer.close();
        if (current.running()) {
            if (pref.getBoolean("interrupt", false)) stop(current);
            else {
                current.queue.add(q);
                composer.update();
                return;
            }
        }
        start(current, q, null);
    }

    boolean serviceStarted, askedNotify;

    void keepAlive(boolean active) {
        if (!active) for (Chat c : chats) if (c.running()) return;
        if (active == serviceStarted) return;
        Intent service = new Intent(this, GenerationService.class);
        try {
            if (active) {
                startForegroundService(service);
                if (!askedNotify
                        && Build.VERSION.SDK_INT >= 33
                        && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)
                                != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                    askedNotify = true;
                    requestPermissions(new String[] {"android.permission.POST_NOTIFICATIONS"}, 82);
                }
            } else stopService(service);
            serviceStarted = active;
        } catch (IllegalStateException | SecurityException unavailable) {
            serviceStarted = false;
        }
    }

    void start(Chat s, JSONObject q, JSONArray alternatives) {
        keepAlive(true);
        int start = s.rows.size();
        if (q != null) s.rows.add(q);
        if (!chats.contains(s)) {
            chats.add(s);
            String text = q.optString("text").replace('\n', ' ');
            s.title = text.isEmpty() ? "附件与引用" : text.substring(0, Math.min(22, text.length()));
        }
        s.time = System.currentTimeMillis();
        store.save(s, start);
        if (s == current) pref.edit().putString("last", s.id).apply();
        List<JSONObject> history = new ArrayList<>(s.rows);
        DeepSeek job = new DeepSeek(store);
        job.cotOpen = pref.getInt("cot", 1) == 2;
        job.cotManual = false;
        s.job = job;
        s.partial = job.snapshot();
        boolean think = pref.getBoolean("think", false), search = pref.getBoolean("web", false);
        String prompt = store.prompt(s);
        if (s == current) {
            stick = true;
            refresh();
        }
        IO.execute(
                () -> {
                    String problem = null;
                    try {
                        job.generate(
                                history,
                                prompt,
                                think,
                                search,
                                part ->
                                        ui.post(
                                                () -> {
                                                    if (s.job != job || isDestroyed()) return;
                                                    s.partial = part;
                                                    if (s == current) messages.stream(part);
                                                }));
                    } catch (Exception e) {
                        problem =
                                e instanceof java.io.IOException ? e.getMessage() : "请求无法完成，请检查设置";
                    }
                    job.finish();
                    job.cotOpen = pref.getInt("cot", 1) == 2;
                    JSONObject result = job.snapshot();
                    if (problem != null) {
                        // 保留已生成正文、来源和用量；错误信息单独存，不再拼进正文。
                        // 旧数据里 error=true 且正文末尾拼了错误行，前端仍按旧格式兼容。
                        try {
                            result.put("error", true);
                            result.put("errorText", problem);
                        } catch (JSONException ignored) {
                        }
                    }
                    if (alternatives != null)
                        try {
                            result.put("branches", alternatives);
                        } catch (JSONException ignored) {
                        }
                    JSONObject finished = result;
                    ui.post(
                            () -> {
                                if (isDestroyed() || s.job != job) return;
                                s.job = null;
                                s.partial = null;
                                s.rows.add(finished);
                                if (!s.locked && !job.title.isEmpty()) s.title = job.title;
                                s.unread = current != s;
                                store.save(s, s.rows.size() - 1);
                                pref.edit()
                                        .putLong("tokens", pref.getLong("tokens", 0) + job.usage)
                                        .putLong("hit", pref.getLong("hit", 0) + job.hit)
                                        .putLong("miss", pref.getLong("miss", 0) + job.miss)
                                        .putLong("out", pref.getLong("out", 0) + job.output)
                                        .apply();
                                if (!s.locked
                                        && history.size() == 1
                                        && job.title.isEmpty()
                                        && !finished.optBoolean("error")
                                        && !history.get(0).optString("text").isEmpty())
                                    autoTitle(s, history.get(0).optString("text"));
                                if (s == current) {
                                    refresh();
                                    if (!finished.optBoolean("error")
                                            && pref.getBoolean("speak", false))
                                        voice.read(Citations.strip(finished.optString("text")));
                                }
                                if (offset > 0) sidebar();
                                if (!s.queue.isEmpty()) start(s, s.queue.remove(), null);
                                else keepAlive(false);
                            });
                });
    }

    void autoTitle(Chat s, String first) {
        DeepSeek titleJob = new DeepSeek(store);
        IO.execute(
                () -> {
                    try {
                        var body =
                                titleJob.request(
                                        Collections.singletonList(
                                                obj(
                                                        "role",
                                                        "user",
                                                        "text",
                                                        first.substring(
                                                                0, Math.min(600, first.length())))),
                                        "只输出用户提问的简短标题，不超过十二个字。",
                                        false,
                                        false);
                        titleJob.stream(body, m -> {});
                        String label = titleJob.answer.toString().trim().split("\n")[0];
                        ui.post(
                                () -> {
                                    if (isDestroyed()
                                            || s.locked
                                            || label.isEmpty()
                                            || s.deleted > 0) return;
                                    s.title = label.substring(0, Math.min(label.length(), 20));
                                    store.save(s, -1);
                                    if (current == s) setTitle(s.title);
                                    if (offset > 0) sidebar();
                                });
                    } catch (Exception ignored) {
                        /* 首句标题可继续使用。 */
                    }
                });
    }

    void stop(Chat s) {
        if (s.job == null) return;
        DeepSeek job = s.job;
        job.cancel();
        s.job = null;
        // 用主线程已经收到的最后快照，避免与网络线程写 cotSteps 竞争。
        JSONObject stopped = s.partial;
        if (stopped != null
                && (!stopped.optString("text").isEmpty()
                        || !stopped.optString("think").isEmpty()
                        || (stopped.optJSONArray("cotSteps") != null
                                && stopped.optJSONArray("cotSteps").length() > 0))) {
            s.rows.add(stopped);
            store.save(s, s.rows.size() - 1);
        }
        s.partial = null;
        s.queue.clear();
        keepAlive(false);
        if (s == current) refresh();
    }

    void redo(int pos, String edited) {
        Chat s = current;
        if (s.running() || pos >= s.rows.size()) return;
        if (store.token.isEmpty()) {
            settings.api();
            return;
        }
        try {
            JSONObject old = s.rows.get(pos);
            JSONArray branches = old.optJSONArray("branches");
            if (branches == null) branches = new JSONArray();
            JSONObject previous = new JSONObject(old.toString());
            previous.remove("branches");
            ArrayList<JSONObject> tail = new ArrayList<>(s.rows.subList(pos, s.rows.size()));
            tail.set(0, previous);
            branches.put(new JSONArray(tail));
            s.rows.subList(pos, s.rows.size()).clear();
            if (edited != null) {
                JSONObject q = new JSONObject(old.toString());
                q.put("text", edited).put("branches", branches);
                start(s, q, null);
            } else {
                store.save(s, pos);
                start(s, null, branches);
            }
        } catch (JSONException e) {
            toast("无法恢复分支");
        }
    }

    void withdraw(int pos) {
        Chat s = current;
        if (s.running()) {
            toast("正在生成，完成后再撤回");
            return;
        }
        if (pos < 0 || pos >= s.rows.size()) return;
        if (!s.rows.get(pos).optString("role").equals("user")) return;
        int end = pos + 1;
        while (end < s.rows.size()
                && s.rows.get(end).optString("role").equals("assistant")) end++;
        s.rows.subList(pos, end).clear();
        s.time = System.currentTimeMillis();
        // 从 pos 开始整段重存：既删掉这一轮 user + assistant，也把后续行重新编号。
        store.save(s, pos);
        if (voice.isReading()) voice.stopReading();
        if (s == current) refresh();
        else if (offset > 0) sidebar();
        toast("已撤回");
    }

    void branch(int pos, int direction) {
        if (current.running()) return;
        try {
            var rows = current.rows;
            JSONObject m = rows.get(pos);
            JSONArray versions = m.getJSONArray("branches");
            JSONArray next = (JSONArray) versions.remove(direction < 0 ? versions.length() - 1 : 0);
            m.remove("branches");
            JSONArray now = new JSONArray(rows.subList(pos, rows.size()));
            rows.subList(pos, rows.size()).clear();
            JSONArray ordered = new JSONArray();
            if (direction < 0) ordered.put(now);
            for (int i = 0; i < versions.length(); i++) ordered.put(versions.get(i));
            if (direction > 0) ordered.put(now);
            for (int j = 0; j < next.length(); j++) rows.add(next.getJSONObject(j));
            rows.get(pos).put("branches", ordered);
            store.save(current, pos);
            refresh();
        } catch (Exception e) {
            toast("分支不可用");
        }
    }

    @Override
    public void onRequestPermissionsResult(int request, String[] names, int[] results) {
        super.onRequestPermissionsResult(request, names, results);
        if (results.length == 0 || results[0] != 0) {
            toast("未获得权限，可在系统设置中开启");
            return;
        }
        if (request == 80) media.pick(1);
        if (request == 81) toast("已获得麦克风权限，请重新开始录音");
    }

    @Override
    public void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (result != RESULT_OK) return;
        if (request == 93 && data != null) settings.importCard(data.getData());
        else if (request == 91 || request == 92 || request == 94)
            settings.backup.result(request, data);
        else media.result(request, data);
    }
}
