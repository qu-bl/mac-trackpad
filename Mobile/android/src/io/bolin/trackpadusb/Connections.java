package io.bolin.trackpadusb;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.*;
import android.hardware.usb.*;
import android.net.*;
import android.net.nsd.*;
import android.os.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

/** Main-thread route ownership with one peer at a time. Successful USB always wins. */
final class Connections implements Transport.Observer {
    interface Listener {
        void changed(String route, boolean paired, String host);
        void notice(String message);
    }

    private static final String PERMIT = "io.bolin.trackpadusb.USB_PERMISSION";
    private final Activity activity;
    private final Listener listener;
    private final UsbManager manager;
    private final NsdManager nsd;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService vault = Executors.newSingleThreadExecutor();
    private final PairingStore store;
    private final List<byte[]> known = new ArrayList<>();
    private final Queue<NsdServiceInfo> pending = new ArrayDeque<>();
    private final LinkedHashMap<String, Peer> peers = new LinkedHashMap<>();
    private Discovery discovery;
    private boolean running, destroyed, asked, resolving;
    private Transport.Usb usb;
    private Transport.Wifi wifi;
    private volatile Transport current;
    private byte[] ticket;
    private long expires, nextWifi, nextUsb, discoveryBegan, usbBegan, wifiBegan;
    private int cursor;

    private static final class Peer {
        final String service;
        final InetSocketAddress endpoint;
        final boolean full;
        Peer(String service, InetAddress ip, int port, boolean full) {
            this.service = service; this.endpoint = new InetSocketAddress(ip, port); this.full = full;
        }
    }

    Connections(Activity activity, Listener listener) {
        this.activity = activity; this.listener = listener;
        store = new PairingStore(activity.getPreferences(Context.MODE_PRIVATE));
        manager = activity.getSystemService(UsbManager.class);
        nsd = activity.getSystemService(NsdManager.class);
        IntentFilter f = new IntentFilter();
        f.addAction(PERMIT);
        f.addAction(UsbManager.ACTION_USB_ACCESSORY_DETACHED);
        if (Build.VERSION.SDK_INT >= 33) activity.registerReceiver(receiver, f, Context.RECEIVER_NOT_EXPORTED);
        else activity.registerReceiver(receiver, f);
        vault.execute(() -> {
            List<byte[]> saved = store.read();
            ui.post(() -> {
                if (destroyed) return;
                for (byte[] p : saved) if (known.size() < 8 &&
                        known.stream().noneMatch(k -> Arrays.equals(Arrays.copyOf(p, 32), Arrays.copyOf(k, 32)))) {
                    known.add(p);
                }
                publish(); if (running) startDiscovery();
            });
        });
    }

    void publish() {
        Transport t = current;
        String route = t == null || !t.ready ? "offline" : t == usb ? "usb" : "wifi";
        // The Bonjour service instance is supplied by the network. Never display it as trusted identity.
        listener.changed(route, !known.isEmpty(), known.isEmpty() ? "" : "Mac");
    }
    void resume() {
        running = true;
        ui.removeCallbacks(tick);
        tick.run();
    }
    void pause() {
        running = false;
        ui.removeCallbacks(tick);
        stopDiscovery(); closeWifi(); closeUsb();
        publish();
    }
    void destroy() {
        if (running) pause();
        destroyed = true;
        activity.unregisterReceiver(receiver);
        vault.shutdown();
        ticket = null;
    }
    void send(byte[] frame) {
        Transport t = current;
        if (t != null) t.send(frame);
    }

    void pair(byte[] enrollment) {
        if (!Wire.validPair(enrollment)) {
            listener.notice("二维码无效，请扫描 Mac 配套端的配对码。"); return;
        }
        if (usb != null && usb.ready) { listener.notice("已经通过数据线连接。"); return; }
        ticket = enrollment;
        expires = now() + 120000;
        closeWifi(); stopDiscovery();
        nextWifi = 0;
        publish();
        listener.notice("已识别配对码，正在查找 Mac…");
        if (running) startDiscovery();
    }

    private static long now() { return TimeUnit.NANOSECONDS.toMillis(System.nanoTime()); }
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (!running) return;
            long ts = now();
            if (ticket != null && ts >= expires) {
                ticket = null; closeWifi(); publish();
                listener.notice("配对码已过期，请在 Mac 上重新打开配对码。");
            }
            if (usb != null && !usb.ready && ts - usbBegan > 6500) closeUsb();
            if (wifi != null && !wifi.ready && ts - wifiBegan > 7000) closeWifi();
            Transport t = current;
            if (t != null && t.ready && ts - t.lastWrite > 3000) t.abort();
            if (usb == null && ts >= nextUsb) scanUsb();
            if (wifi == null && now() - discoveryBegan > 18000 && discovery != null && current == null)
                stopDiscovery();
            startDiscovery(); tryWifi();
            ui.postDelayed(this, 500);
        }
    };

    private final BroadcastReceiver receiver = new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
            if (UsbManager.ACTION_USB_ACCESSORY_DETACHED.equals(i.getAction())) {
                asked = false; closeUsb(); publish(); tryWifi();
            } else if (PERMIT.equals(i.getAction()) && running) scanUsb();
        }
    };

    private void scanUsb() {
        if (!running || usb != null || manager == null) return;
        nextUsb = now() + 850;
        try {
            UsbAccessory[] found = manager.getAccessoryList();
            if (found == null || found.length == 0) { asked = false; return; }
            for (UsbAccessory a : found) {
                if (!"BolinLab".equals(a.getManufacturer()) || !"MacTrackpadUSBProbe".equals(a.getModel())
                        || !"1".equals(a.getVersion())) continue;
                // Never trust extras from an intent. The active accessory and its permission
                // are checked with UsbManager on every connection attempt.
                if (!manager.hasPermission(a)) {
                    if (!asked) {
                        asked = true;
                        Intent reply = new Intent(PERMIT).setPackage(activity.getPackageName());
                        manager.requestPermission(a, PendingIntent.getBroadcast(activity, 1, reply,
                                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
                    }
                    return;
                }
                ParcelFileDescriptor fd = manager.openAccessory(a);
                if (fd == null) return;
                usbBegan = now();
                usb = new Transport.Usb(this, fd);
                usb.start();
                return;
            }
        } catch (RuntimeException e) { nextUsb = now() + 1800; }
    }

    private void startDiscovery() {
        if (!running || nsd == null || discovery != null || (ticket == null && known.isEmpty())) return;
        discoveryBegan = now();
        Discovery d = new Discovery();
        discovery = d;
        try { nsd.discoverServices("_bolinpad._tcp.", NsdManager.PROTOCOL_DNS_SD, d); }
        catch (RuntimeException unavailable) { discovery = null; }
    }

    private void stopDiscovery() {
        Discovery old = discovery;
        discovery = null; pending.clear(); peers.clear(); resolving = false; cursor = 0;
        if (old != null) {
            try { nsd.stopServiceDiscovery(old); } catch (RuntimeException ignored) {}
        }
    }

    private final class Discovery implements NsdManager.DiscoveryListener {
        public void onDiscoveryStarted(String type) {}
        public void onDiscoveryStopped(String type) { ui.post(() -> { if (discovery == this) stopDiscovery(); }); }
        public void onStartDiscoveryFailed(String type, int error) { onDiscoveryStopped(type); }
        public void onStopDiscoveryFailed(String type, int error) {}
        public void onServiceFound(NsdServiceInfo info) {
            ui.post(() -> {
                if (discovery != this || pending.size() >= 24 || info.getServiceName() == null) return;
                pending.offer(info); resolveNext();
            });
        }
        public void onServiceLost(NsdServiceInfo info) {
            ui.post(() -> {
                if (discovery != this) return;
                String service = info.getServiceName();
                peers.values().removeIf(p -> p.service.equals(service));
                pending.removeIf(x -> Objects.equals(service, x.getServiceName()));
                // Keep an authenticated TCP channel during transient mDNS advertisement gaps.
            });
        }
        @SuppressWarnings("deprecation")
        void resolveNext() {
            if (discovery != this || resolving || pending.isEmpty()) return;
            resolving = true;
            try {
                nsd.resolveService(pending.poll(), new NsdManager.ResolveListener() {
                    public void onResolveFailed(NsdServiceInfo x, int error) { finish(null); }
                    public void onServiceResolved(NsdServiceInfo x) { finish(x); }
                    void finish(NsdServiceInfo info) {
                        ui.post(() -> {
                            if (discovery != Discovery.this) return;
                            resolving = false;
                            if (info != null && info.getPort() > 0 && info.getPort() <= 65535
                                    && info.getServiceName() != null) {
                                String name = info.getServiceName();
                                byte[] version = info.getAttributes().get("v");
                                boolean full = Arrays.equals(version, "3".getBytes(StandardCharsets.US_ASCII));
                                List<InetAddress> ips = Build.VERSION.SDK_INT >= 34 ?
                                        info.getHostAddresses() : Collections.singletonList(info.getHost());
                                for (InetAddress ip : ips) {
                                    if (ip == null || ip.isAnyLocalAddress() || ip.isMulticastAddress()
                                            || ip.isLoopbackAddress() || peers.size() >= 32) continue;
                                    peers.put(name + ":" + ip.getHostAddress(), new Peer(name, ip, info.getPort(), full));
                                }
                            }
                            tryWifi(); resolveNext();
                        });
                    }
                });
            } catch (RuntimeException e) { resolving = false; ui.post(this::resolveNext); }
        }
    }

    private void tryWifi() {
        if (!running || current != null || wifi != null || peers.isEmpty() || now() < nextWifi
                || (ticket == null && known.isEmpty())) return;
        List<Peer> choices = new ArrayList<>(peers.values());
        for (int i = 0; i < choices.size(); i++) {
            cursor %= choices.size();
            Peer p = choices.get(cursor++);
            if (ticket != null && !p.full) continue;
            wifiBegan = now();
            wifi = new Transport.Wifi(this, p.full, p.service, p.endpoint, known, ticket);
            wifi.start();
            return;
        }
    }

    private void stop(Transport t) {
        if (t == null) return;
        if (current == t) current = null;
        t.finish();
        ui.postDelayed(t::abort, 500);
    }
    private void closeUsb() { stop(usb); usb = null; }
    private void closeWifi() { stop(wifi); wifi = null; }

    @Override public void up(Transport t, byte[] enrollment) {
        ui.post(() -> {
            if (!running || (t != usb && t != wifi)) { stop(t); return; }
            if (t == usb) closeWifi();
            if (enrollment != null) {
                ticket = null;
                byte[] pin = Arrays.copyOf(enrollment, 32);
                known.removeIf(p -> Arrays.equals(pin, Arrays.copyOf(p, 32)));
                known.add(0, enrollment);
                while (known.size() > 8) known.remove(known.size() - 1);
                vault.execute(() -> {
                    if (!store.add(enrollment)) ui.post(() -> {
                        if (!destroyed) listener.notice("此设备暂时无法保存配对，请稍后重新连接。");
                    });
                });
            }
            current = t;
            publish();
            if (!t.full) listener.notice("此 Mac 接收端仅支持基础触控，请更新多平台配套端。");
            startDiscovery();
        });
    }
    @Override public void down(Transport t) {
        ui.post(() -> {
            if (t != usb && t != wifi) return;
            if (current == t) current = null;
            if (usb == t) { usb = null; nextUsb = now() + 500; }
            if (wifi == t) { wifi = null; nextWifi = now() + 650; }
            publish(); tryWifi();
        });
    }
}
