package com.dseasy.app;

import static android.view.Gravity.*;

import android.animation.*;
import android.app.*;
import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.os.*;
import android.text.*;
import android.view.*;
import android.view.animation.*;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

import androidx.activity.ComponentActivity;
import androidx.core.graphics.PathParser;

import java.util.*;
import java.util.concurrent.*;
import java.util.function.*;

abstract class Ui extends ComponentActivity {
    static final int MATCH = -1, WRAP = -2, BLUE = 0xff4866ff;
    static final ExecutorService IO = Executors.newFixedThreadPool(6);
    final Handler ui = new Handler(Looper.getMainLooper());
    int bg, ink, sub, hint, gray, card, edge, soft, accent;
    boolean dark, modern, glass;
    Store store;
    SharedPreferences pref;
    FrameLayout root;

    String tr(String key) {
        return pref.getInt("lang", 0) == 1 ? Labels.english(key) : key;
    }

    int dp(float v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    int size(int v) {
        return v < 0 ? v : dp(v);
    }

    void colors() {
        int mode = pref.getInt("theme", 0);
        dark = mode == 2 || mode == 0 && (getResources().getConfiguration().uiMode & 48) == 32;
        modern = pref.getBoolean("modern", false);
        glass = Build.VERSION.SDK_INT >= 31 && pref.getBoolean("glass", false);
        bg = dark ? 0xff14161a : Color.WHITE;
        ink = dark ? 0xfff3f4fa : 0xff191a1e;
        sub = dark ? 0xffb5bac7 : 0xff62656d;
        hint = dark ? 0xff989da9 : 0xff90949f;
        card = dark ? 0xff26292f : Color.WHITE;
        gray = dark ? 0xff1b1d21 : 0xfff5f5f5;
        soft = dark ? 0xff26345b : 0xffeaf0ff;
        edge = dark ? 0xff3a3c43 : 0xffe8e9ed;
        accent = dark ? 0xff96aaff : BLUE;
        if (Build.VERSION.SDK_INT >= 30) {
            int flags =
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                            | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
            // colors() 在 setContentView 之前也会被调用；此时 getInsetsController() 内部会解引用空的 DecorView 直接抛
            // NPE。
            if (getWindow().peekDecorView() != null) {
                WindowInsetsController bars = getWindow().getInsetsController();
                if (bars != null) bars.setSystemBarsAppearance(dark ? 0 : flags, flags);
            }
        }
    }

    FrameLayout.LayoutParams f(int w, int h, int g) {
        return new FrameLayout.LayoutParams(size(w), size(h), g);
    }

    FrameLayout.LayoutParams f(int w, int h, int g, int l, int t, int r, int b) {
        var p = f(w, h, g);
        p.setMargins(dp(l), dp(t), dp(r), dp(b));
        return p;
    }

    LinearLayout.LayoutParams l(int w, int h) {
        return new LinearLayout.LayoutParams(size(w), size(h));
    }

    LinearLayout.LayoutParams weight() {
        return new LinearLayout.LayoutParams(0, MATCH, 1);
    }

    LinearLayout row() {
        LinearLayout v = new LinearLayout(this);
        v.setGravity(CENTER_VERTICAL);
        return v;
    }

    LinearLayout col() {
        LinearLayout v = row();
        v.setOrientation(LinearLayout.VERTICAL);
        v.setGravity(START);
        return v;
    }

    void pad(View v, int x, int y) {
        v.setPadding(dp(x), dp(y), dp(x), dp(y));
    }

    void gap(LinearLayout v, int d) {
        v.addView(new Space(this), l(d, d));
    }

    GradientDrawable round(int color, float radius) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(radius));
        return d;
    }

    GradientDrawable border(int color, float radius, int stroke) {
        GradientDrawable d = round(color, radius);
        d.setStroke(Math.max(1, dp(.8f)), stroke);
        return d;
    }

    // 标准模式只绘制画布色的透明度过渡，正文和图标不做离屏采样。
    GradientDrawable chatFade(boolean top) {
        return new GradientDrawable(
                top
                        ? GradientDrawable.Orientation.TOP_BOTTOM
                        : GradientDrawable.Orientation.BOTTOM_TOP,
                new int[] {bg, bg, bg, bg, (bg & 0xffffff) | 0xd0000000, bg & 0xffffff});
    }

    // 白边内侧留出 2.1dp 透光带，中心降低下层文字对比，图标在上层独立绘制。
    void lens(View v, int radius) {
        surface(v, radius, true);
        if (!glass) return;
        int inset = dp(2.9f);
        GradientDrawable outer =
                border(dark ? 0x162a2e38 : 0x0df5f7fb, radius, dark ? 0x76ffffff : 0xfcffffff);
        GradientDrawable core = round(dark ? 0x8f24272e : 0x69f1f3f6, radius - 2.9f);
        LayerDrawable material = new LayerDrawable(new Drawable[] {outer, core});
        material.setLayerInset(1, inset, inset, inset, inset);
        v.setBackground(material);
    }

    void surface(View v, int radius, boolean experimental) {
        boolean clear = experimental && glass;
        v.setBackground(
                border(
                        clear ? (dark ? 0x9521242c : 0x87f3f5f8) : card,
                        radius,
                        dark ? (clear ? 0x76ffffff : 0x55ffffff) : Color.WHITE));
        if (clear) {
            v.setOutlineProvider(
                    new ViewOutlineProvider() {
                        @Override
                        public void getOutline(View view, Outline outline) {
                            outline.setRoundRect(
                                    0, 0, view.getWidth(), view.getHeight(), dp(radius));
                            outline.setAlpha(.76f);
                        }
                    });
        }
        v.setElevation(dp(clear ? 6 : 4));
        v.setOutlineSpotShadowColor(0x80202b3d);
        v.setOutlineAmbientShadowColor(0x60202b3d);
        v.setClipToOutline(true);
    }

    TextView txt(CharSequence t, float size, int color) {
        TextView v = new TextView(this);
        v.setText(t);
        v.setTextSize(size);
        v.setTextColor(color);
        v.setIncludeFontPadding(false);
        v.setGravity(START | CENTER_VERTICAL);
        return v;
    }

    TextView single(String s, int size, int color) {
        TextView v = txt(s, size, color);
        v.setSingleLine();
        v.setEllipsize(TextUtils.TruncateAt.END);
        return v;
    }

    EditText field(String hintText) {
        EditText v = new EditText(this);
        v.setHint(tr(hintText));
        v.setHintTextColor(hint);
        v.setTextColor(ink);
        v.setBackground(null);
        v.setTextSize(16);
        v.setGravity(CENTER_VERTICAL | START);
        pad(v, 0, 0);
        return v;
    }

    void haptic(View v) {
        if (pref.getBoolean("haptic", true))
            v.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
    }

    <T extends View> T click(T v, Runnable r) {
        v.setOnClickListener(
                x -> {
                    haptic(x);
                    r.run();
                });
        press(v);
        return v;
    }

    // 鸿蒙 ClickEffectLevel.LIGHT 的等价：按下缩到 0.9，松开带一点回弹，
    // 不再用 RippleDrawable 盖一层半透明阴影。
    void press(View v) {
        v.setOnTouchListener(
                (x, e) -> {
                    switch (e.getActionMasked()) {
                        case MotionEvent.ACTION_DOWN -> {
                            x.animate().cancel();
                            x.animate()
                                    .scaleX(.90f)
                                    .scaleY(.90f)
                                    .setDuration(90)
                                    .setInterpolator(OUT)
                                    .start();
                        }
                        case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                            x.animate().cancel();
                            x.animate()
                                    .scaleX(1f)
                                    .scaleY(1f)
                                    .setDuration(220)
                                    .setInterpolator(new OvershootInterpolator(1.4f))
                                    .start();
                        }
                    }
                    return false;
                });
    }

    // 锚定某个 View 的弹出菜单；鸿蒙侧栏/消息的 bindPopup 都贴着触发点，不用全局 AlertDialog
    void popupMenu(View anchor, String[] labels, Runnable[] actions) {
        LinearLayout panel = col();
        pad(panel, 6, 6);
        panel.setBackground(round(card, 14));
        final PopupWindow[] holder = new PopupWindow[1];
        for (int i = 0; i < labels.length; i++) {
            final int n = i;
            LinearLayout row = row();
            pad(row, 14, 0);
            row.addView(txt(tr(labels[i]), 15, ink), weight());
            click(
                    row,
                    () -> {
                        if (holder[0] != null) holder[0].dismiss();
                        actions[n].run();
                    });
            panel.addView(row, l(170, 46));
        }
        PopupWindow popup = new PopupWindow(panel, dp(170), WRAP, true);
        popup.setBackgroundDrawable(null);
        popup.setOutsideTouchable(true);
        popup.setElevation(dp(8));
        holder[0] = popup;
        popup.showAsDropDown(anchor, 0, dp(4));
    }

    TextView button(String title, int color, Runnable r) {
        TextView v = txt(tr(title), 15, color);
        v.setGravity(CENTER);
        pad(v, 12, 6);
        return click(v, r);
    }

    void change(EditText e, Consumer<String> cb) {
        e.addTextChangedListener(
                new TextWatcher() {
                    public void beforeTextChanged(CharSequence s, int a, int b, int c) {}

                    public void onTextChanged(CharSequence s, int a, int b, int c) {}

                    public void afterTextChanged(Editable s) {
                        cb.accept(s.toString());
                    }
                });
    }

    void hideKeyboard() {
        if (getCurrentFocus() != null) getCurrentFocus().clearFocus();
        getSystemService(InputMethodManager.class)
                .hideSoftInputFromWindow(root.getWindowToken(), 0);
    }

    void focus(EditText e) {
        e.requestFocus();
        e.post(() -> getSystemService(InputMethodManager.class).showSoftInput(e, 0));
    }

    void toast(String s) {
        Toast.makeText(this, tr(s), Toast.LENGTH_SHORT).show();
    }

    void copy(String s) {
        getSystemService(android.content.ClipboardManager.class)
                .setPrimaryClip(ClipData.newPlainText("DSEasy", s));
        if (Build.VERSION.SDK_INT < 33) toast("已复制");
    }

    AlertDialog.Builder dialog() {
        return new AlertDialog.Builder(
                this,
                dark
                        ? android.R.style.Theme_Material_Dialog_Alert
                        : android.R.style.Theme_Material_Light_Dialog_Alert);
    }

    void confirm(String title, String detail, String yes, Runnable action) {
        dialog().setTitle(tr(title))
                .setMessage(tr(detail))
                .setNegativeButton(tr("取消"), null)
                .setPositiveButton(tr(yes), (d, i) -> action.run())
                .show();
    }

    Dialog bottomSheetWrap(View v) {
        Dialog d = new Dialog(this);
        d.requestWindowFeature(Window.FEATURE_NO_TITLE);
        d.setContentView(v);
        d.setCanceledOnTouchOutside(true);
        Window w = d.getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.setLayout(MATCH, ViewGroup.LayoutParams.WRAP_CONTENT);
            w.setGravity(BOTTOM);
            w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setDimAmount(0.4f);
        }
        d.show();
        if (w != null) w.setLayout(MATCH, ViewGroup.LayoutParams.WRAP_CONTENT);
        return d;
    }

    Dialog bottomSheet(View v, float fraction) {
        Dialog d = new Dialog(this);
        d.requestWindowFeature(Window.FEATURE_NO_TITLE);
        d.setContentView(v);
        d.setCanceledOnTouchOutside(true);
        Window w = d.getWindow();
        if (w != null) {
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.setLayout(MATCH, (int) (getResources().getDisplayMetrics().heightPixels * fraction));
            w.setGravity(BOTTOM);
            w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            w.setDimAmount(0.4f);
        }
        d.show();
        return d;
    }

    // 鸿蒙 TextPickerDialog 的等价：标题 + 滚轮 + 取消/确定。
    void wheel(String title, String[] items, int selected, IntConsumer pick) {
        NumberPicker picker = new NumberPicker(this);
        picker.setMinValue(0);
        picker.setMaxValue(Math.max(0, items.length - 1));
        picker.setDisplayedValues(items);
        picker.setWrapSelectorWheel(false);
        picker.setValue(Math.max(0, Math.min(items.length - 1, selected)));
        picker.setDescendantFocusability(ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        LinearLayout box = new LinearLayout(this);
        box.setGravity(CENTER);
        box.setPadding(dp(24), dp(16), dp(24), dp(4));
        box.addView(picker, new LinearLayout.LayoutParams(MATCH, dp(180)));
        dialog().setTitle(title)
                .setView(box)
                .setNegativeButton(tr("取消"), null)
                .setPositiveButton("确定", (d, i) -> pick.accept(picker.getValue()))
                .show();
    }

    void edit(String title, String old, Consumer<String> save) {
        EditText input = field(title);
        input.setText(old);
        input.setSelection(old.length());
        input.setMaxLines(12);
        pad(input, 24, 18);
        dialog().setTitle(tr(title))
                .setView(input)
                .setNegativeButton(tr("取消"), null)
                .setPositiveButton(
                        tr("保存"),
                        (d, i) -> {
                            String s = input.getText().toString().trim();
                            if (!s.isEmpty()) save.accept(s);
                        })
                .show();
    }

    void menu(String title, String[] items, IntConsumer cb) {
        String[] shown = new String[items.length];
        for (int i = 0; i < items.length; i++) shown[i] = tr(items[i]);
        var b = dialog().setItems(shown, (d, i) -> cb.accept(i));
        if (!title.isEmpty()) b.setTitle(tr(title));
        b.show();
    }

    static final android.view.animation.Interpolator OUT = new PathInterpolator(.0f, 0, .58f, 1),
            INOUT = new PathInterpolator(.42f, 0, .58f, 1);

    // §4.13. Keep transforms independent of layout and support reversing mid-flight.
    void wave(View v, boolean open, int index, int count, int travel) {
        v.animate().cancel();
        v.setEnabled(open);
        v.setImportantForAccessibility(
                open
                        ? View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
                        : View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        v.animate()
                .translationY(open ? 0 : dp(travel))
                .alpha(open ? 1 : 0)
                .setDuration(300)
                .setStartDelay(48L * (open ? index : count - 1 - index))
                .setInterpolator(open ? OUT : INOUT)
                .start();
    }

    static String path(String k) {
        return switch (k) {
            case "menu" -> "M4 6H20M4 12H20M4 18H20";
            case "plus" -> "M12 4V20M4 12H20";
            case "close" -> "M5 5L19 19M19 5L5 19";
            case "back" -> "M15 5L8 12L15 19";
            case "next" -> "M9 5L16 12L9 19";
            case "down" -> "M5 9L12 16L19 9";
            case "go" -> "M12 20V4M5 11L12 4L19 11";
            case "stop" -> "M7 7H17V17H7Z";
            case "audio" -> "M4 10V14M8 7V17M12 3V21M16 6V18M20 10V14";
            case "speaker" -> "M3 9H7L12 5V19L7 15H3ZM16 8Q20 12 16 16M19 5Q25 12 19 19";
            case "search" -> "M17 10.5A6.5 6.5 0 1 1 4 10.5A6.5 6.5 0 1 1 17 10.5M15.5 15.5L21 21";
            case "wifi" -> "M2 8Q12 -1 22 8M5 11.5Q12 5 19 11.5M8.4 15Q12 12 15.6 15M12 19h.1";
            case "think" ->
                    "M5 19A9 9 0 1 1 19 19M13 11L17 6M14 13A2 2 0 1 1 10 13A2 2 0 1 1 14 13";
            case "atom" ->
                    "M5 5C12 -2 28 15 19 19C12 26 -4 9 5 5ZM5 19C-2 12 15 -4 19 5C26 12 9 28 5"
                            + " 19ZM12 12h.1";
            case "camera" ->
                    "M5 6H8L10 3H14L16 6H19Q22 6 22 9V17Q22 20 19 20H5Q2 20 2 17V9Q2 6 5 6ZM16 13A4"
                            + " 4 0 1 1 8 13A4 4 0 1 1 16 13";
            case "photo" ->
                    "M6 3H18Q21 3 21 6V18Q21 21 18 21H6Q3 21 3 18V6Q3 3 6 3ZM3 17L10 10L15 15L18"
                            + " 12L21 15M16 8h.1";
            case "file" -> "M3 6Q3 4 5 4H10L13 7H19Q21 7 21 9V18Q21 20 19 20H5Q3 20 3 18Z";
            case "doc" -> "M6 3H14L19 8V21H6ZM14 3V8H19M9 12H16M9 16H16";
            case "up" -> "M6 15L12 9L18 15";
            case "clock" -> "M12 22A10 10 0 1 1 12 2A10 10 0 1 1 12 22M12 7V12L16 14";
            case "archive" -> "M3 4H21V8H3ZM4 8V19Q4 21 6 21H18Q20 21 20 19V8M9 12H15";
            case "clip" ->
                    "M20.5 11.5L11.6 20.4A5.2 5.2 0 0 1 4.2 13L14.1 3.1A3.4 3.4 0 0 1 18.9 7.9L9.4"
                            + " 17.4A1.7 1.7 0 0 1 7 15L15.4 6.6";
            case "plugin" -> "M3 4H10V11H3ZM14 4H21V11H14ZM3 15H10V22H3ZM14 18H21M17.5 14.5V21.5";
            case "copy" -> "M8 8H20V21H8ZM4 16V3H16";
            case "retry" -> "M20 9A8 8 0 1 0 20 15M20 4V9H15";
            case "flip" -> "M3 10A9 9 0 0 1 20 8M20 3V8H15M21 14A9 9 0 0 1 4 16M4 21V16H9";
            case "flash" -> "M14 2L4 14H11L10 22L20 10H13Z";
            case "share" -> "M5 11V21H19V11M12 15V3M7 8L12 3L17 8";
            case "edit" -> "M3 21L4 16L17 3L21 7L8 20ZM14 6L18 10";
            case "check" -> "M3 12L9 18L21 5";
            case "like", "dislike" ->
                    "M3 10H7V20H3ZM7 10Q11 6 11 3Q16 2 14 9H19Q22 9 21 12L19 19Q18 21 15 21L7 20";
            case "key" -> "M2 5H22V19H2ZM6 9h.1M10 9h.1M14 9h.1M18 9h.1M7 14H17";
            case "settings" ->
                    "M4 7H8M14 7H20M4 17H12M18 17H20M14 7A3 3 0 1 1 8 7A3 3 0 1 1 14 7M18 17A3 3 0"
                            + " 1 1 12 17A3 3 0 1 1 18 17";
            case "prompt" -> "M4 5H20V17H10L5 21V17H4ZM8 9H16M8 13H13";
            case "dots" -> "M5 12h.1M12 12h.1M19 12h.1";
            case "expand" -> "M4 10V4H10M14 4H20V10M20 14V20H14M10 20H4V14";
            case "translate" ->
                    "M4 6H12M8 3V6M11 6C10 11 7 14 4 15M6 9C8 12 11 14 14 15M15 19L18 11L21 19M16.2"
                            + " 16.5H19.8";
            case "sun" ->
                    "M12 7A5 5 0 1 1 12 17A5 5 0 1 1 12 7ZM12 2V4M12 20V22M2 12H4M20 12H22M4.9"
                        + " 4.9L6.3 6.3M17.7 17.7L19.1 19.1M19.1 4.9L17.7 6.3M6.3 17.7L4.9 19.1";
            case "font" -> "M4 18L8 6L12 18M5.5 14.5H10.5M14 18L17 8L20 18M15.3 15.5H18.7";
            case "vibrate" -> "M8 5H16V19H8ZM5 8V16M19 8V16M2.5 10V14M21.5 10V14";
            case "pin" -> "M9 4H15M12 4V9M8 9H16L17 15H7L8 9ZM12 15V21";
            case "trash" -> "M5 7H19M9 7V4H15V7M7 7L8 20H16L17 7M10 11V17M14 11V17";
            case "drop" -> "M12 3C8 7.5 5 11 5 14A7 7 0 0 0 19 14C19 11 16 7.5 12 3Z";
            case "link" -> "M8 8H6A4 4 0 0 0 6 16H8M16 8H18A4 4 0 0 1 18 16H16M9 12H15";
            case "quote" ->
                    "M9 7C6 8 5 10 5 13V17H10V12H7C7 10 8 8 10 7ZM18 7C15 8 14 10 14"
                            + " 13V17H19V12H16C16 10 17 8 19 7Z";
            case "coins" ->
                    "M5 7C5 5.4 19 5.4 19 7C19 8.6 5 8.6 5 7M5 7V11M19 7V11M5 11C5 12.6 19 12.6 19"
                            + " 11M5 11V15M19 11V15M5 15C5 16.6 19 16.6 19 15";
            case "pause" -> "M8 5V19M16 5V19";
            default -> "M12 5h.1M12 12h.1M12 19h.1";
        };
    }

    // 同一 Activity 的线性图标只解析一次，绘制时用 Canvas 变换，不修改共享 Path。
    private final Map<String, Path> glyphPaths = new HashMap<>();

    class Glyph extends View {
        String name;
        Path shape;
        int color, side;
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        boolean circle, solid;

        Glyph(String k, int c, int n) {
            super(Ui.this);
            side = n;
            set(k, c);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
        }

        void set(String k, int c) {
            name = k;
            color = c;
            shape =
                    glyphPaths.computeIfAbsent(
                            k, key -> PathParser.createPathFromPathData(path(key)));
            invalidate();
        }

        protected void onDraw(Canvas canvas) {
            float s = dp(side) / 24f;
            canvas.translate(getWidth() / 2f, getHeight() / 2f);
            canvas.scale(s, s);
            if (name.equals("dislike")) canvas.rotate(180);
            canvas.translate(-12, -12);
            paint.setColor(color);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(1.65f);
            if (circle) {
                canvas.drawCircle(12, 12, 10.9f, paint);
                canvas.scale(.69f, .69f, 12, 12);
            }
            if (name.equals("stop") || solid) paint.setStyle(Paint.Style.FILL);
            if (name.equals("pause")) paint.setStrokeWidth(2.6f);
            if (name.equals("more") || name.equals("dots")) paint.setStrokeWidth(3.3f);
            canvas.drawPath(shape, paint);
        }
    }

    View toolGlyph(String glyph, boolean active, int size, int activeColor, int idleColor) {
        ImageView v = new ImageView(this);
        v.setImageDrawable(new ToolGlyphDrawable(glyph, active, activeColor, idleColor));
        v.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        v.setLayoutParams(l(size, size));
        return v;
    }

    Glyph icon(String key, String desc, int color, int n, Runnable action) {
        Glyph v = new Glyph(key, color, n);
        v.setContentDescription(tr(desc));
        if (action != null) click(v, action);
        return v;
    }
}
