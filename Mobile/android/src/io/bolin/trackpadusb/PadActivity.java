package io.bolin.trackpadusb;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Rect;
import java.util.ArrayList;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import org.json.*;

public final class PadActivity extends Activity implements Connections.Listener {
    private static final String INTRO = "didFinishPhoneOnboarding_v1";
    private final Handler ui = new Handler(Looper.getMainLooper());
    private WebView web;
    private LayoutProbe layout;
    private Connections links;
    private LocalDictation dictation;
    boolean canDictate() { return canSend && ready && resumed && connected && guardRequested; }
    void voiceStatus(String message, boolean listening) {
        event(obj("type","voice","message",message,"listening",listening));
    }
    @Override public void onRequestPermissionsResult(int id, String[] names, int[] results) {
        super.onRequestPermissionsResult(id, names, results);
        if (id == LocalDictation.PERMISSION) notice(results.length > 0 && results[0] == 0
                ? "请重新五指按住说话" : "请在设置中允许麦克风权限");
    }
    private boolean resumed, ready, connected, guardRequested;
    // A system permission sheet may pause the activity without ending the visit.
    private boolean newVisit = true;
    private volatile boolean canSend;
    private String lastDevice = "";

    @SuppressLint("SetJavaScriptEnabled")
    @SuppressWarnings("deprecation")
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        web = new WebView(this);
        links = new Connections(this, this);
        dictation = new LocalDictation(this, links);
        layout = new LayoutProbe(this, web, this::device);
        setContentView(web);
        fitWindow();
        web.setBackgroundColor(Color.BLACK);
        web.setVerticalScrollBarEnabled(false);
        web.setHorizontalScrollBarEnabled(false);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.setLongClickable(false); web.setOnLongClickListener(v -> true);
        web.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        web.setOnApplyWindowInsetsListener((v, insets) -> { ui.post(this::device); return insets; });
        web.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> device());
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setTextZoom(100);
        settings.setUseWideViewPort(true);
        settings.setSupportZoom(false);
        settings.setAllowContentAccess(false);
        settings.setAllowFileAccess(false);
        settings.setAllowFileAccessFromFileURLs(false);
        settings.setAllowUniversalAccessFromFileURLs(false);
        settings.setGeolocationEnabled(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
        web.setWebViewClient(new LocalPage(this));
        web.addJavascriptInterface(new Bridge(), "PadNative");
        web.loadUrl(LocalPage.HOME);
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::dispatchBack);
        }
    }

    @SuppressWarnings("deprecation")
    private void fitWindow() {
        Window w = getWindow();
        WindowManager.LayoutParams a = w.getAttributes();
        if (Build.VERSION.SDK_INT >= 28) a.layoutInDisplayCutoutMode = Build.VERSION.SDK_INT >= 30 ?
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS :
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        Display d = getWindowManager().getDefaultDisplay();
        Display.Mode mode = d.getMode();
        for (Display.Mode m : d.getSupportedModes()) {
            if (m.getPhysicalWidth() == mode.getPhysicalWidth() && m.getPhysicalHeight() == mode.getPhysicalHeight()
                    && m.getRefreshRate() <= 120.5f && m.getRefreshRate() > mode.getRefreshRate()) mode = m;
        }
        if (a.preferredDisplayModeId != mode.getModeId()) a.preferredDisplayModeId = mode.getModeId();
        w.setAttributes(a);
        if (Build.VERSION.SDK_INT >= 30) {
            w.setDecorFitsSystemWindows(false);
            WindowInsetsController controller = w.getInsetsController();
            if (controller != null) {
                controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                controller.hide(WindowInsets.Type.systemBars());
            }
        } else {
            w.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE |
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION |
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN);
        }
    }

    @Override protected void onResume() {
        super.onResume(); resumed = true;
        web.onResume(); fitWindow();
        layout.observe(); device();
        links.resume(); links.publish();
        active(true);
    }
    @Override protected void onPause() {
        resumed = false;
        dictation.cancel();
        active(false);
        links.pause();
        layout.detach();
        web.onPause();
        super.onPause();
    }
    @Override protected void onStop() {
        newVisit = true;
        super.onStop();
    }
    @Override protected void onDestroy() {
        ready = false; canSend = false;
        dictation.cancel();
        links.destroy();
        ui.removeCallbacksAndMessages(null);
        web.removeJavascriptInterface("PadNative");
        if (web.getParent() instanceof ViewGroup) ((ViewGroup)web.getParent()).removeView(web);
        web.destroy();
        super.onDestroy();
    }
    @Override public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        if (web == null || links == null) return;
        if (focus) { fitWindow(); device(); }
        canSend = resumed && focus;
        updateGuard();
        if (!focus) dictation.cancel();
        if (!focus && resumed) {
            links.send(Wire.CLEAR); links.send(Wire.HIDE); links.send(Wire.RELEASE);
        }
    }
    @Override public void onConfigurationChanged(Configuration c) {
        super.onConfigurationChanged(c);
        fitWindow(); web.post(this::device);
    }
    private void active(boolean isActive) {
        canSend = isActive && hasWindowFocus();
        updateGuard();
        event(obj("type","active","active",isActive,"newVisit",newVisit));
        if (isActive && ready) newVisit = false;
    }

    static JSONObject obj(Object... values) {
        JSONObject o = new JSONObject();
        try {
            for (int i = 0; i < values.length; i += 2) o.put((String) values[i], values[i+1]);
            return o;
        } catch (JSONException e) { throw new IllegalArgumentException(e); }
    }
    private void event(JSONObject json) {
        if (!ready || isDestroyed()) return;
        web.evaluateJavascript("if(window.padEvent)window.padEvent(" + json.toString() + ")", null);
    }
    @SuppressWarnings("deprecation")
    private void updateGuard() {
        if (Build.VERSION.SDK_INT < 29 || isDestroyed()) return;
        ArrayList<Rect> edges = new ArrayList<>(2);
        WindowInsets insets = web.getRootWindowInsets();
        if (canSend && connected && guardRequested && insets != null) {
            Insets gestures = Build.VERSION.SDK_INT >= 30
                    ? insets.getInsets(WindowInsets.Type.systemGestures()) : insets.getSystemGestureInsets();
            Insets reserved = Build.VERSION.SDK_INT >= 30
                    ? insets.getInsets(WindowInsets.Type.mandatorySystemGestures()) : insets.getMandatorySystemGestureInsets();
            int width = web.getWidth(), height = web.getHeight();
            // Keep Home, system shade and corners reachable even in sticky immersive mode.
            int top = Math.max(reserved.top, gestures.top);
            int bottom = height - Math.max(reserved.bottom, gestures.bottom);
            if (width > 0 && bottom > top) {
                if (gestures.left > reserved.left)
                    edges.add(new Rect(reserved.left, top, Math.min(width, gestures.left), bottom));
                if (gestures.right > reserved.right)
                    edges.add(new Rect(Math.max(0, width - gestures.right), top, width - reserved.right, bottom));
            }
        }
        if (!web.getSystemGestureExclusionRects().equals(edges)) web.setSystemGestureExclusionRects(edges);
    }

    private void device() {
        updateGuard();
        if (!ready || isDestroyed() || web.getWidth() == 0 || web.getHeight() == 0) return;
        JSONObject description = layout.describe(getPreferences(MODE_PRIVATE).getBoolean(INTRO, false));
        String signature = description.toString();
        if (signature.equals(lastDevice)) return;
        lastDevice = signature;
        event(description);
    }
    private void startPage() {
        ready = true;
        lastDevice = "";
        device(); links.publish(); active(resumed);
    }
    @Override public void changed(String route, boolean paired, String host) {
        if (dictation != null) dictation.checkRoute();
        connected = paired && !"offline".equals(route);
        updateGuard();
        web.setKeepScreenOn(resumed && connected);
        event(obj("type","connection","connected",connected,"paired",paired,"route",route,"host",host));
    }
    @Override public void notice(String message) { event(obj("type","notice","message",message)); }

    private static final String QIANJI = "com.bolin.one";
    private void openQianji() {
        if (!resumed) return;
        // Use the launcher registered by Qianji. Never take an intent or package from JS.
        try {
            Intent app = getPackageManager().getLaunchIntentForPackage(QIANJI);
            if (app != null) { startActivity(app); return; }
        } catch (ActivityNotFoundException | SecurityException ignored) {}
        try {
            startActivity(new Intent(Intent.ACTION_VIEW,
                    Uri.parse("https://play.google.com/store/apps/details?id=" + QIANJI))
                    .addCategory(Intent.CATEGORY_BROWSABLE));
        } catch (ActivityNotFoundException | SecurityException missing) {
            notice("暂时无法打开，请在应用商店搜索「千机百变」。");
        }
    }
    void link(String url) {
        if (!resumed || !LocalPage.allowed(url)) return;
        try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)); }
        catch (ActivityNotFoundException | SecurityException missing) { notice("没有找到可打开链接的浏览器。"); }
    }
    private void copy(String text) {
        if (!resumed || !"https://qu-bl.github.io/mac-trackpad/downloads/TouchMac-1.0-136.dmg".equals(text)) return;
        getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("极简触控板", text));
    }
    @SuppressWarnings("deprecation")
    @Override public void onBackPressed() { dispatchBack(); }
    private void dispatchBack() {
        if (!ready) { moveTaskToBack(true); return; }
        web.evaluateJavascript("!!(window.padEvent && window.padEvent({type:'back'}))", answer -> {
            if (resumed && !isDestroyed() && !"true".equals(answer)) moveTaskToBack(true);
        });
    }

    public final class Bridge {
        @JavascriptInterface public void post(String raw) {
            if (raw == null || raw.length() > 4096) return;
            try {
                JSONObject msg = new JSONObject(raw);
                String type = msg.getString("type");
                if ("send".equals(type)) {
                    if (canSend) links.send(Wire.frame(msg.getString("key"),
                            msg.has("x") ? msg.getDouble("x") : 0, msg.has("y") ? msg.getDouble("y") : 0));
                } else if ("contacts".equals(type)) {
                    if (!canSend) return;
                    JSONArray points = msg.getJSONArray("points");
                    if (points.length() > 5) return;
                    double[] coords = new double[2 * points.length()];
                    for (int i = 0; i < points.length(); ++i) {
                        coords[2*i] = points.getJSONObject(i).getDouble("x");
                        coords[2*i+1] = points.getJSONObject(i).getDouble("y");
                    }
                    links.send(Wire.contacts(coords));
                } else ui.post(() -> {
                    if (isDestroyed()) return;
                    if ("ready".equals(type)) { startPage(); return; }
                    if (!ready || !resumed) return;
                    switch (type) {
                        case "copy": copy(msg.optString("text")); break;
                        case "link": link(msg.optString("url")); break;
                        case "haptic": web.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); break;
                        case "completed": getPreferences(MODE_PRIVATE).edit().putBoolean(INTRO,true).apply(); break;
                        case "voice":
                            if (canDictate()) dictation.handle(msg.optString("phase"));
                            else dictation.cancel();
                            break;
                        case "gestureGuard":
                            guardRequested = msg.optBoolean("enabled", false);
                            if (!guardRequested) dictation.cancel();
                            updateGuard();
                            break;
                        case "qianji": openQianji(); break;
                    }
                });
            } catch (JSONException ignored) {}
        }
    }
}
