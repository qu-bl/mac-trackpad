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
        return REPO.equals(url) || (REPO + "/issues").equals(url) ||
                (REPO + "/blob/main/docs/privacy.md").equals(url);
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
        if (p.endsWith(".mp4")) return "video/mp4";
        if (p.endsWith(".webm")) return "video/webm";
        if (p.endsWith(".jpg") || p.endsWith(".jpeg")) return "image/jpeg";
        if (p.endsWith(".png")) return "image/png";
        if (p.endsWith(".svg")) return "image/svg+xml";
        if (p.endsWith(".json")) return "application/json";
        if (p.endsWith(".webp")) return "image/webp";
        if (p.endsWith(".woff2")) return "font/woff2";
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
            boolean video = type.startsWith("video/");
            input = assets.open(path, video ? AssetManager.ACCESS_RANDOM : AssetManager.ACCESS_STREAMING);
            Map<String, String> headers = new HashMap<>();
            headers.put("Cache-Control", "no-store");
            headers.put("X-Content-Type-Options", "nosniff");
            headers.put("Content-Security-Policy", "default-src 'none'; script-src 'self'; " +
                    "style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'self' blob:; " +
                    "font-src 'self'; connect-src 'self'; frame-src 'none'; frame-ancestors 'none'; " +
                    "worker-src 'none'; base-uri 'none'; form-action 'none'");
            int code = 200;
            if (video) {
                long size = input.available();
                headers.put("Accept-Ranges", "bytes");
                headers.put("Content-Length", Long.toString(size));
                for (Map.Entry<String,String> h : request.getRequestHeaders().entrySet()) {
                    if (!"range".equalsIgnoreCase(h.getKey())) continue;
                    long[] r = Wire.range(h.getValue(), size);
                    if (r == null) { input.close(); return deny(416, "Range Not Satisfiable"); }
                    long length = r[1] - r[0] + 1;
                    for (long position = 0; position < r[0];) {
                        long count = input.skip(r[0] - position);
                        if (count <= 0) throw new EOFException();
                        position += count;
                    }
                    input = new Slice(input, length);
                    headers.put("Content-Length", Long.toString(length));
                    headers.put("Content-Range", "bytes " + r[0] + "-" + r[1] + "/" + size);
                    code = 206;
                    break;
                }
            }
            String charset = type.startsWith("text") || type.startsWith("application") ? "UTF-8" : null;
            return new WebResourceResponse(type, charset, code, code == 206 ? "Partial Content" : "OK", headers, input);
        } catch (IOException | RuntimeException missing) {
            if (input != null) try { input.close(); } catch (IOException ignored) {}
            return deny(404, "Not Found");
        }
    }

    private static final class Slice extends FilterInputStream {
        private long left;
        Slice(InputStream in, long length) { super(in); left = length; }
        @Override public int read() throws IOException {
            if (left == 0) return -1;
            int n = super.read();
            if (n >= 0) left--;
            return n;
        }
        @Override public int read(byte[] b, int start, int length) throws IOException {
            if (length == 0) return 0;
            if (left == 0) return -1;
            int read = super.read(b, start, (int)Math.min(left, length));
            if (read > 0) left -= read;
            return read;
        }
        @Override public int available() throws IOException { return (int)Math.min(left, super.available()); }
        @Override public long skip(long n) throws IOException {
            long result = super.skip(Math.min(left, n));
            if (result > 0) left -= result;
            return result;
        }
    }
}
