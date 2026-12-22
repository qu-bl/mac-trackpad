package io.bolin.trackpadusb;

import android.annotation.SuppressLint;
import android.app.Dialog;
import android.content.Context;
import android.graphics.*;
import android.hardware.camera2.*;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.media.*;
import android.os.*;
import android.util.Size;
import android.view.*;
import android.widget.*;
import com.google.zxing.*;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.List;

/** Scanner never records an image or gives WebView access to the camera or ticket. */
final class ScanDialog extends Dialog implements TextureView.SurfaceTextureListener {
    private final PadActivity activity;
    private final TextureView view;
    private final TextView message;
    private final HandlerThread worker = new HandlerThread("PadPair");
    private final Handler background;
    private CameraDevice camera;
    private ImageReader reader;
    private Surface preview;
    private volatile boolean ended;
    private long last;
    private Size size;
    private int sensor;

    ScanDialog(PadActivity a) {
        super(a, android.R.style.Theme_Material_NoActionBar_Fullscreen);
        activity = a;
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE | WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        worker.start(); background = new Handler(worker.getLooper());
        FrameLayout root = new FrameLayout(a);
        root.setBackgroundColor(Color.BLACK);
        view = new TextureView(a);
        view.setSurfaceTextureListener(this);
        root.addView(view, -1, -1);
        message = label("扫描 Mac 配套端的配对码", 18);
        root.addView(message, new FrameLayout.LayoutParams(-1, -2, Gravity.TOP));
        TextView cancel = label("取消", 17);
        cancel.setOnClickListener(v -> dismiss());
        root.addView(cancel, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));
        setContentView(root);
    }
    private TextView label(String text, int font) {
        TextView t = new TextView(activity);
        t.setText(text); t.setTextSize(font); t.setGravity(Gravity.CENTER);
        t.setTextColor(Color.WHITE); t.setBackgroundColor(0xBC000000);
        int pad = Math.round(28 * activity.getResources().getDisplayMetrics().density);
        t.setPadding(16, pad, 16, pad);
        return t;
    }
    @Override protected void onStop() {
        ended = true;
        background.post(() -> {
            if (camera != null) camera.close();
            if (reader != null) reader.close();
            if (preview != null) preview.release();
            worker.quitSafely();
        });
        super.onStop();
    }
    private void fail() {
        activity.runOnUiThread(() -> {
            if (ended) return;
            dismiss();
            activity.notice("无法使用相机，可以通过数据线连接 Mac。");
        });
    }

    @Override public void onSurfaceTextureAvailable(SurfaceTexture texture, int w, int h) {
        background.post(() -> open(texture));
    }
    @Override public void onSurfaceTextureSizeChanged(SurfaceTexture texture, int w, int h) { transform(); }
    @Override public void onSurfaceTextureUpdated(SurfaceTexture t) {}
    @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture t) { return true; }

    @SuppressLint("MissingPermission")
    private void open(SurfaceTexture texture) {
        if (ended) return;
        CameraManager service = activity.getSystemService(CameraManager.class);
        try {
            for (String id : service.getCameraIdList()) {
                CameraCharacteristics c = service.getCameraCharacteristics(id);
                if (!Objects.equals(c.get(CameraCharacteristics.LENS_FACING), CameraCharacteristics.LENS_FACING_BACK)) continue;
                StreamConfigurationMap outputs = c.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
                if (outputs == null) continue;
                List<Size> choices = new ArrayList<>(Arrays.asList(outputs.getOutputSizes(ImageFormat.YUV_420_888)));
                choices.retainAll(Arrays.asList(outputs.getOutputSizes(SurfaceTexture.class)));
                if (choices.isEmpty()) continue;
                size = Collections.min(choices, Comparator.comparingInt(s ->
                        Math.abs(s.getWidth() - 1280) + Math.abs(s.getHeight() - 720)));
                sensor = c.get(CameraCharacteristics.SENSOR_ORIENTATION);
                int w = size.getWidth(), h = size.getHeight();
                texture.setDefaultBufferSize(w, h);
                preview = new Surface(texture);
                activity.runOnUiThread(this::transform);
                reader = ImageReader.newInstance(w,h,ImageFormat.YUV_420_888,2);
                reader.setOnImageAvailableListener(this::decode,background);
                service.openCamera(id, new CameraDevice.StateCallback() {
                    @Override public void onError(CameraDevice c, int reason) { c.close(); fail(); }
                    @Override public void onDisconnected(CameraDevice c) { c.close(); fail(); }
                    @Override public void onOpened(CameraDevice c) {
                        if (ended) { c.close(); return; }
                        camera = c;
                        try {
                            List<Surface> targets = Arrays.asList(preview, reader.getSurface());
                            CaptureRequest.Builder request = c.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
                            for (Surface t : targets) request.addTarget(t);
                            c.createCaptureSession(targets, new CameraCaptureSession.StateCallback() {
                                @Override public void onConfigureFailed(CameraCaptureSession session) { fail(); }
                                @Override public void onConfigured(CameraCaptureSession session) {
                                    if (ended) { session.close(); return; }
                                    try { session.setRepeatingRequest(request.build(), null, background); }
                                    catch (CameraAccessException | RuntimeException e) { fail(); }
                                }
                            }, background);
                        } catch (CameraAccessException | RuntimeException e) { fail(); }
                    }
                }, background);
                return;
            }
            fail();
        } catch (CameraAccessException | RuntimeException e) { fail(); }
    }
    private void transform() {
        if (size == null || ended || view.getWidth() < 1 || view.getHeight() < 1) return;
        float w = view.getWidth(), h = view.getHeight();
        int rot = activity.getWindowManager().getDefaultDisplay().getRotation() * 90;
        // TextureView has already applied the sensor orientation.
        int degrees = -rot;
        float sw = sensor % 180 == 0 ? size.getWidth() : size.getHeight();
        float sh = sensor % 180 == 0 ? size.getHeight() : size.getWidth();
        float scale = degrees % 180 == 0 ? Math.max(w/sw, h/sh) : Math.max(w/sh, h/sw);
        Matrix m = new Matrix();
        m.setScale(scale*sw/w, scale*sh/h, w/2, h/2); m.postRotate(degrees,w/2,h/2);
        view.setTransform(m);
    }
    private void decode(ImageReader sender) {
        if (ended) return;
        try (Image image = sender.acquireLatestImage()) {
            if (image == null || SystemClock.elapsedRealtime() - last < 150) return;
            last = SystemClock.elapsedRealtime();
            Image.Plane y = image.getPlanes()[0];
            ByteBuffer data = y.getBuffer();
            byte[] bytes = new byte[data.remaining()]; data.get(bytes);
            PlanarYUVLuminanceSource src = new PlanarYUVLuminanceSource(
                    bytes,y.getRowStride(),image.getHeight(),0,0,image.getWidth(),image.getHeight(),false);
            Result result = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(src)));
            byte[] ticket = Wire.ticket(result.getText());
            activity.runOnUiThread(() -> {
                if (ended) return;
                if (ticket == null) { message.setText("请扫描极简触控板 Mac 配套端的配对码"); return; }
                dismiss(); activity.scanned(ticket);
            });
        } catch (ReaderException | RuntimeException ignored) {}
    }
}
