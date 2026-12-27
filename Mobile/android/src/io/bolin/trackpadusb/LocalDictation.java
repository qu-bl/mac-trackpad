package io.bolin.trackpadusb;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.*;
import android.speech.*;
import java.util.ArrayList;

// UI thread only. Never instantiate the network-capable default recognizer.
final class LocalDictation {
    static final int PERMISSION = 741;
    private final PadActivity owner;
    private final Connections links;
    private final Handler main = new Handler(Looper.getMainLooper());
    private Session current;
    LocalDictation(PadActivity activity, Connections connections) {
        owner = activity;
        links = connections;
    }

    void cancel() {
        Session old = current;
        if (old == null) return;
        current = null;
        main.removeCallbacks(old.timeout);
        old.dispose();
        owner.voiceStatus("", false);
    }
    void checkRoute() {
        if (current != null && current.route != links.activeTransport()) cancel();
    }
    void handle(String phase) {
        if ("cancel".equals(phase)) { cancel(); return; }
        if ("finish".equals(phase)) { if (current != null) current.finish(); return; }
        if (!"start".equals(phase)) return;
        cancel();
        Transport target = links.activeTransport();
        if (target == null || !target.full) { failed("请先连接支持文字输入的接收端"); return; }
        try {
            if (Build.VERSION.SDK_INT < 31 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(owner)) {
                failed("本机没有可用的离线语音识别服务"); return;
            }
            if (owner.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                failed("授权后请重新五指按住说话");
                owner.requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO}, PERMISSION);
                return;
            }
            current = new Session(target, SpeechRecognizer.createOnDeviceSpeechRecognizer(owner));
            current.start();
        } catch (RuntimeException e) { failed("无法启动本机离线语音识别"); }
    }
    private void failed(String message) {
        if (current == null) owner.voiceStatus("", false);
        cancel();
        owner.notice(message);
    }
    private final class Session implements RecognitionListener {
        final Transport route;
        SpeechRecognizer engine;
        boolean released, started;
        String result;
        final Runnable timeout = () -> { if (this == current) failed("语音输入超时，请重试"); };
        Session(Transport route, SpeechRecognizer engine) { this.route = route; this.engine = engine; }
        void start() {
            owner.voiceStatus("正在准备离线听写…", false);
            main.postDelayed(timeout, 60000);
            engine.setRecognitionListener(this);
            Intent request = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                    .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false);
            if (Build.VERSION.SDK_INT < 33) { listen(request, "zh-CN"); return; }
            try {
                // Some services reject zh-CN even with the Mandarin model installed.
                engine.checkRecognitionSupport(request, owner.getMainExecutor(), new RecognitionSupportCallback() {
                    public void onSupportResult(RecognitionSupport support) {
                        if (current != Session.this || released) return;
                        String lang = Mandarin.select(support.getInstalledOnDeviceLanguages());
                        if (lang != null) listen(request, lang);
                        else if (Mandarin.select(support.getPendingOnDeviceLanguages()) != null)
                            failed("中文离线语音包正在下载，请稍后重试");
                        else if (Mandarin.select(support.getSupportedOnDeviceLanguages()) != null)
                            failed("请先安装中文离线语音包");
                        else listen(request, "zh-CN");
                    }
                    public void onError(int error) { listen(request, "zh-CN"); }
                });
            } catch (RuntimeException ignored) { listen(request, "zh-CN"); }
        }
        void listen(Intent request, String language) {
            if (current != this || started || released || engine == null) return;
            if (!owner.canDictate() || route != links.activeTransport()) { cancel(); return; }
            started = true;
            try { engine.startListening(request.putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)); }
            catch (RuntimeException e) { failed("无法启动本机离线语音识别"); }
        }
        void dispose() {
            SpeechRecognizer old = engine;
            engine = null;
            if (old != null) try { old.destroy(); } catch (RuntimeException ignored) {}
        }
        void finish() {
            if (released) return;
            released = true;
            if (!started) { cancel(); return; }
            if (result != null) { commit(); return; }
            owner.voiceStatus("正在识别…", false);
            main.removeCallbacks(timeout);
            main.postDelayed(timeout, 6000);
            try { engine.stopListening(); } catch (RuntimeException e) { failed("语音输入已取消"); }
        }
        void commit() {
            if (current != this || !released) return;
            cancel();
            if (!owner.canDictate() || route != links.activeTransport()) return;
            byte[][] frames = Wire.dictation(result);
            if (frames == null) owner.notice("请缩短语句后再试");
            else if (!route.sendText(frames)) owner.notice("连接繁忙，未发送文字");
        }
        public void onResults(Bundle data) {
            if (current != this || engine == null) return;
            ArrayList<String> list = data == null ? null : data.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
            if (list == null || list.isEmpty() || list.get(0) == null || list.get(0).trim().isEmpty()) {
                failed("没有听清，请重试"); return;
            }
            result = list.get(0).trim();
            dispose();
            if (released) commit(); else owner.voiceStatus("已识别，松手输入", false);
        }
        public void onReadyForSpeech(Bundle info) {
            if (current == this && !released && engine != null) owner.voiceStatus("正在听写 · 松手输入", true);
        }
        public void onError(int code) {
            if (current == this && engine != null)
                failed(code == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED ? "本机离线服务不支持当前中文语言设置" :
                       code == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ? "请先安装中文离线语音包" :
                       code == SpeechRecognizer.ERROR_NO_MATCH || code == SpeechRecognizer.ERROR_SPEECH_TIMEOUT ?
                       "没有听清，请重试" : "本机听写失败，请重试");
        }
        public void onBeginningOfSpeech() {}
        public void onEndOfSpeech() {}
        public void onPartialResults(Bundle ignored) {}
        public void onRmsChanged(float rms) {}
        public void onBufferReceived(byte[] ignored) {}
        public void onEvent(int code, Bundle data) {}
    }
}
