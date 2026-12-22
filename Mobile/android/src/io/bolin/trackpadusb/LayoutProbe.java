package io.bolin.trackpadusb;

import android.app.Activity;
import android.graphics.Rect;
import android.os.Build;
import android.view.*;
import java.lang.reflect.Method;
import java.util.List;
import java.util.Locale;
import java.util.function.Consumer;
import org.json.JSONArray;
import org.json.JSONObject;

final class LayoutProbe {
    private final Activity activity;
    private final View web;
    private final Runnable changed;
    private final boolean duo;
    private Rect crease;
    private boolean half;
    private Consumer<Object> callback;
    private Object component;
    private Method remove;

    LayoutProbe(Activity a, View web, Runnable changed) {
        activity = a; this.web = web; this.changed = changed;
        duo = a.getPackageManager().hasSystemFeature("com.microsoft.device.display.displaymask") ||
                Build.MODEL.toLowerCase(Locale.ROOT).contains("surface duo");
    }

    // Optional Android Window Extensions are supplied by the device. The old
    // Activity + java.util.function.Consumer entry point also works on version 1.
    void observe() {
        if (component != null) return;
        try {
            String prefix = "androidx.window.extensions.";
            Class<?> provider = Class.forName(prefix + "WindowExtensionsProvider");
            Object extensions = provider.getMethod("getWindowExtensions").invoke(null);
            component = Class.forName(prefix + "WindowExtensions")
                    .getMethod("getWindowLayoutComponent").invoke(extensions);
            if (component == null) return;
            Class<?> c = Class.forName(prefix + "layout.WindowLayoutComponent");
            remove = c.getMethod("removeWindowLayoutInfoListener", Consumer.class);
            callback = info -> activity.runOnUiThread(() -> geometry(info));
            c.getMethod("addWindowLayoutInfoListener", Activity.class, Consumer.class)
                    .invoke(component, activity, callback);
        } catch (ReflectiveOperationException | RuntimeException | LinkageError unavailable) { detach(); }
    }
    void detach() {
        try {
            if (component != null && remove != null && callback != null) remove.invoke(component, callback);
        } catch (ReflectiveOperationException | RuntimeException | LinkageError ignored) {}
        component = null;
        callback = null;
        remove = null;
        crease = null;
    }
    private void geometry(Object info) {
        if (component == null) return;
        Rect feature = null;
        boolean bent = false;
        try {
            String pkg = "androidx.window.extensions.layout.";
            Class<?> fold = Class.forName(pkg + "FoldingFeature");
            Object items = Class.forName(pkg + "WindowLayoutInfo").getMethod("getDisplayFeatures").invoke(info);
            for (Object item : (List<?>) items) {
                if (!fold.isInstance(item)) continue;
                Rect bounds = (Rect) fold.getMethod("getBounds").invoke(item);
                if (bounds == null || (bounds.width() <= 0 && bounds.height() <= 0)) continue;
                feature = new Rect(bounds);
                bent = ((Integer)fold.getMethod("getState").invoke(item)) == 2;
                break;
            }
        } catch (ReflectiveOperationException | RuntimeException | LinkageError ignored) {}
        crease = feature; half = bent; changed.run();
    }
    private JSONObject box(Rect r, float density) {
        return PadActivity.obj("x", r.left/density, "y", r.top/density, "width", r.width()/density, "height", r.height()/density);
    }
    private Rect division(int width, int height) {
        if (crease != null) {
            Rect b = new Rect(crease);
            int[] loc = new int[2]; web.getLocationInWindow(loc); b.offset(-loc[0],-loc[1]);
            if (b.width() > b.height() && b.width() >= width * .8 && b.top > 0 && b.bottom < height) return b;
            if (b.height() > b.width() && b.height() >= height * .8 && b.left > 0 && b.right < width) return b;
        }
        if (!duo) return null;
        int span = Math.max(width, height);
        if (span < 2200) return null; // Legacy Duo, one panel is at most 1892 px long.
        int panel = Build.MODEL.contains("2") ? 1344 : 1350;
        int gap = Math.min(100, Math.max(0, span - 2 * panel));
        int edge = (span - gap) / 2;
        return width > height ? new Rect(edge, 0, edge + gap, height) : new Rect(0, edge, width, edge + gap);
    }
    JSONObject describe(boolean completed) {
        int w = web.getWidth(), h = web.getHeight();
        float scale = activity.getResources().getDisplayMetrics().density;
        Rect fold = division(w, h);
        boolean tablet = !duo && fold == null && Math.min(w,h) / scale >= 600;
        String state = fold != null ? (half ? "half" : "flat") : duo ? "closed" : "none";
        JSONArray occlusions = new JSONArray();
        int l = 0, t = 0, r = 0, b = 0;
        WindowInsets insets = web.getRootWindowInsets();
        if (insets != null && Build.VERSION.SDK_INT >= 28) {
            DisplayCutout d = insets.getDisplayCutout();
            if (d != null) {
                l = d.getSafeInsetLeft(); t = d.getSafeInsetTop();
                r = d.getSafeInsetRight(); b = d.getSafeInsetBottom();
                for (Rect c : d.getBoundingRects()) occlusions.put(box(c, scale));
            }
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets edge = insets.getInsets(WindowInsets.Type.mandatorySystemGestures());
                b = Math.max(b, edge.bottom);
            }
        }
        return PadActivity.obj("type","device","platform","android","width",w/scale,"height",h/scale,
                "tablet",tablet,"fold",state,"division",fold == null ? JSONObject.NULL : box(fold,scale),
                "insets", PadActivity.obj("left",l/scale,"top",t/scale,"right",r/scale,"bottom",b/scale),
                "occlusions",occlusions,"completed",completed);
    }
}
