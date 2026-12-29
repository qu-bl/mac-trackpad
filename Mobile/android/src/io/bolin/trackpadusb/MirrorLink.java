package io.bolin.trackpadusb;

import android.content.Intent;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.Handler;
import android.os.Looper;
import java.io.IOException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * A private, ephemeral, Android-local channel through an already authorized adb transport.
 * The phone never opens a TCP listener, grants debugging rights or starts scrcpy by itself.
 */
final class MirrorLink {
    private PadActivity activity;
    private final Connections links;
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile Session session;
    private Session opening, active;
    private MirrorService service;

    MirrorLink(PadActivity activity, Connections links) {
        this.activity = activity;
        this.links = links;
    }

    Connections reattach(PadActivity next) {
        activity = next;
        links.reattach(next, next);
        return links;
    }

    boolean sharing() { return active != null; }

    void refresh(boolean visible) {
        visible = visible && activity.mayMirror();
        Transport link = links.activeTransport();
        if (session != null && (session.link != link || (!visible && !sharing()))) {
            stop();
            link = links.activeTransport();
        }
        if (session != null || link == null || !link.full || !visible || activity.isFinishing()
                || activity.isDestroyed() || MirrorService.owner != null) return;
        try {
            Session s = new Session(link);
            session = s;
            link.mirrorTicket = s.ticket;
            Thread worker = new Thread(s, "PadMirror");
            worker.setDaemon(true);
            worker.start();
        } catch (IOException unavailable) {
            // A local socket failure must never block normal trackpad usage.
        }
    }

    private void request(Session s) {
        if (session != s || opening != null || active != null || MirrorService.owner != null
                || !activity.mayMirror() || links.activeTransport() != s.link) {
            s.ready.countDown();
            return;
        }
        MirrorService.owner = this;
        opening = s;
        try {
            activity.startForegroundService(new Intent(activity, MirrorService.class));
        } catch (RuntimeException unavailable) {
            stop();
        }
    }

    boolean started(MirrorService foreground) {
        Session s = opening;
        if (s == null || s != session || s.link != links.activeTransport() || !activity.mayMirror()) {
            stop();
            return false;
        }
        service = foreground;
        opening = null;
        active = s;
        activity.mirrorChanged(true);
        s.accepted = true;
        s.ready.countDown();
        return true;
    }

    void serviceEnded(MirrorService ended) {
        if (service == ended) {
            service = null;
            stop();
        }
    }

    void stop() {
        Session s = session;
        if (s == null) return;
        session = null;
        s.link.mirrorTicket = null;
        opening = null;
        boolean wasSharing = sharing();
        active = null;
        if (MirrorService.owner == this) MirrorService.owner = null;
        s.cancel();
        if (service != null) {
            service.stopSelf();
            service = null;
        }
        if (wasSharing) activity.mirrorChanged(false);
        // A new ticket permits a future explicit click, never a reconnect.
        if (activity.mayMirror()) main.post(() -> { if (activity.mayMirror()) refresh(true); });
    }

    private final class Session implements Runnable {
        final Transport link;
        final MirrorTicket ticket = new MirrorTicket();
        final LocalServerSocket listener;
        final CountDownLatch ready = new CountDownLatch(1);
        volatile LocalSocket client;
        volatile boolean accepted;

        Session(Transport link) throws IOException {
            this.link = link;
            listener = new LocalServerSocket(ticket.name);
        }

        void cancel() {
            ready.countDown();
            try { android.system.Os.shutdown(listener.getFileDescriptor(), android.system.OsConstants.SHUT_RDWR); }
            catch (android.system.ErrnoException | RuntimeException ignored) {}
            try { listener.close(); } catch (IOException ignored) {}
            close(client);
        }

        private void close(LocalSocket socket) {
            if (socket != null) {
                try { socket.shutdownOutput(); } catch (IOException | RuntimeException ignored) {}
                try { socket.close(); } catch (IOException ignored) {}
            }
        }

        @Override public void run() {
            boolean requested = false;
            try {
                while (session == this) {
                    LocalSocket peer;
                    try { peer = listener.accept(); } catch (IOException closed) { break; }
                    try (LocalSocket socket = peer) {
                        client = socket;
                        if (session != this) break;
                        int uid = socket.getPeerCredentials().getUid();
                        if (uid != 2000 && uid != 0) continue; // adbd shell / userdebug adbd
                        socket.setSoTimeout(3000);
                        if (socket.getInputStream().read() != 'P') continue;
                        socket.getOutputStream().write('R');
                        if (socket.getInputStream().read() != 'M') continue;
                        requested = true;
                        main.post(() -> request(this));
                        if (!ready.await(4, TimeUnit.SECONDS) || !accepted || session != this) break;
                        socket.getOutputStream().write('Y');
                        boolean first = true;
                        while (session == this && !link.closed && link.ready &&
                                socket.getInputStream().read() == '?') {
                            socket.getOutputStream().write('!');
                            // The desktop only sends its first ping after launching scrcpy.
                            if (first) {
                                first = false;
                                main.post(() -> {
                                    if (active == this && session == this && links.activeTransport() == link)
                                        activity.backgroundForMirror();
                                });
                            }
                        }
                        break;
                    } catch (IOException lost) {
                        if (requested || session != this) break;
                        // A local caller disconnected during the handshake.
                    } finally { client = null; }
                }
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            } finally {
                main.post(() -> {
                    if (session != this) return;
                    stop();
                    if (activity.mayMirror() && links.activeTransport() == link) refresh(true);
                });
            }
        }
    }
}
