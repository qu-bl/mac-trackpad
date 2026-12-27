package io.bolin.trackpadusb;

import android.content.res.AssetManager;
import android.net.Uri;
import android.webkit.*;
import java.io.*;
import java.util.*;

/** A private, read-only HTTPS origin for packaged content. No response can fall back to the network. */
final class LocalPage extends WebViewClient {
    static final String ORIGIN = "https://appassets.androidplatform.net";
    static final String HOME = ORIGIN + "/index.html";
    static final String REPO = "https://github.com/qu-bl/mac-trackpad";
    private final AssetManager assets;
    private final PadActivity activity;

    LocalPage(PadActivity activity) { this.activity = activity; assets = activity.getAssets(); }

    static boolean allowed(String url) {
        return REPO.equals(url) || (REPO + "/blob/main/docs/privacy.md").equals(url);
    }
    @Override public boolean shouldOverrideUrlLoading(WebView w, WebResourceRequest request) {
        if (request.isForMainFrame() && request.hasGesture()) activity.link(request.getUrl().toString());
        return true;
    }
    @Override public boolean onRenderProcessGone(WebView w, RenderProcessGoneDetail detail) {
        activity.recreate();
        return true;
    }

    private static WebResourceResponse deny(int code, String reason) {
        return new WebResourceResponse("text/plain", "UTF-8", code, reason,
                Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
    }
    private static String mime(String p) {
        if (p.equals("index.html")) return "text/html";
        if (p.endsWith(".js")) return "application/javascript";
        if (p.endsWith(".css")) return "text/css";
        if (p.endsWith(".png")) return "image/png";
        return null;
    }
    @Override public WebResourceResponse shouldInterceptRequest(WebView w, WebResourceRequest request) {
        Uri uri = request.getUrl();
        String path = uri.getPath();
        if (!"GET".equals(request.getMethod()) || !"https".equals(uri.getScheme()) ||
                !"appassets.androidplatform.net".equals(uri.getAuthority()) ||
                path == null || !path.startsWith("/") || path.contains("..") || path.contains("//") ||
                path.indexOf('\\') >= 0 || path.indexOf('\0') >= 0) return deny(403, "Forbidden");
        path = path.substring(1);
        if (request.isForMainFrame() && !"index.html".equals(path)) return deny(403, "Forbidden");
        String type = mime(path);
        if (type == null) return deny(404, "Not Found");
        InputStream input = null;
        try {
            input = assets.open(path, AssetManager.ACCESS_STREAMING);
            Map<String, String> headers = new HashMap<>();
            headers.put("Cache-Control", "no-store");
            headers.put("X-Content-Type-Options", "nosniff");
            headers.put("Content-Security-Policy", "default-src 'none'; script-src 'self'; " +
                    "style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'none'; " +
                    "font-src 'self'; connect-src 'none'; frame-src 'none'; frame-ancestors 'none'; " +
                    "worker-src 'none'; base-uri 'none'; form-action 'none'");
            String charset = type.startsWith("text") || type.startsWith("application") ? "UTF-8" : null;
            return new WebResourceResponse(type, charset, 200, "OK", headers, input);
        } catch (IOException | RuntimeException missing) {
            if (input != null) try { input.close(); } catch (IOException ignored) {}
            return deny(404, "Not Found");
        }
    }
}
