package io.bolin.trackpadusb;

import android.os.ParcelFileDescriptor;
import java.io.*;
import java.net.*;
import java.security.*;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.*;

/** One ordered writer per route. No socket or USB operations run on the main or WebView thread. */
abstract class Transport extends Thread {
    interface Observer {
        void up(Transport t, byte[] enrollment);
        void down(Transport t);
    }
    private final Observer observer;
    private final ArrayBlockingQueue<byte[]> queue = new ArrayBlockingQueue<>(64);
    final boolean full;
    volatile boolean ready;
    volatile MirrorTicket mirrorTicket;
    volatile long lastWrite;
    private volatile boolean stopping;
    volatile boolean closed;

    Transport(Observer observer, boolean full) {
        super("PadWriter");
        this.observer = observer;
        this.full = full;
        setDaemon(true);
    }
    boolean linux;
    final synchronized boolean sendText(byte[][] frames) {
        if (!full || !ready || closed || stopping || queue.remainingCapacity() < frames.length + 4) return false;
        for (byte[] part : frames) queue.add(part);
        return true;
    }
    final synchronized void send(byte[] frame) {
        if (frame == null || !ready || stopping || closed || (!full && frame[0] > 8)) return;
        int id = frame[0];
        if (id == 1 || id == 2 || id == 8 || (id == 23 && frame[1] != 0)) {
            if (queue.remainingCapacity() > 12) queue.offer(frame);
        } else if (!queue.offer(frame)) {
            // Never lose a key-up and keep delivering events for a stuck key.
            finish();
        }
    }
    final synchronized void finish() {
        if (stopping || closed) return;
        stopping = true;
        if (ready) { queue.clear(); queue.offer(Wire.RELEASE); }
        else abort();
    }
    final void abort() {
        if (closed) return;
        closed = true; ready = false; interrupt();
        Thread closer = new Thread(this::closeLink, "PadCloser");
        closer.setDaemon(true);
        closer.start();
    }
    int batchFrames() { return 1; }
    final void pump(OutputStream out, byte[] enrollment) throws IOException, InterruptedException {
        if (closed || stopping) return;
        out.write(Wire.HEARTBEAT); out.flush();
        lastWrite = TimeUnit.NANOSECONDS.toMillis(System.nanoTime());
        ready = true;
        observer.up(this, enrollment);
        long nextTicket = 0;
        while (!closed && !stopping) {
            byte[] frame = queue.poll(400, TimeUnit.MILLISECONDS);
            if (stopping) break;
            MirrorTicket ticket = mirrorTicket;
            long now = TimeUnit.NANOSECONDS.toMillis(System.nanoTime());
            if (ticket != null && (frame == null || now >= nextTicket)) {
                out.write(ticket.beat);
                // A Bluetooth flush must not exceed the negotiated frame limit.
                if (frame != null) out.flush();
                nextTicket = now + 400;
            } else if (frame == null) out.write(Wire.HEARTBEAT);
            if (frame != null) out.write(frame);
            for (int n = 1; n < batchFrames() && !stopping; n++) {
                byte[] next = queue.poll();
                if (next == null) break;
                out.write(next);
            }
            out.flush(); lastWrite = TimeUnit.NANOSECONDS.toMillis(System.nanoTime());
        }
        if (!closed) {
            if (full) { out.write(Wire.CLEAR); out.write(Wire.HIDE); }
            out.write(Wire.RELEASE); out.flush();
        }
    }
    abstract void connect() throws IOException, GeneralSecurityException, InterruptedException;
    abstract void closeLink();
    @Override public final void run() {
        try { if (!closed) connect(); }
        catch (IOException | InterruptedException | GeneralSecurityException | RuntimeException ignored) {
            // Retrying is owned by Connections. Never log endpoints or credentials.
        } finally {
            ready = false; closed = true;
            closeLink();
            observer.down(this);
        }
    }

    static final class Usb extends Transport {
        private final ParcelFileDescriptor descriptor;
        Usb(Observer o, ParcelFileDescriptor fd) { super(o, true); descriptor = fd; }
        @Override void closeLink() { try { descriptor.close(); } catch (IOException ignored) {} }
        @Override void connect() throws IOException, InterruptedException {
            // Read the complete AOA transfer at once. A shorter read drops the remainder.
            try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(descriptor);
                 OutputStream out = new FileOutputStream(descriptor.getFileDescriptor())) {
                byte[] hello = new byte[16384];
                int size = in.read(hello);
                linux = Wire.linuxHello(hello, size);
                byte[] enrollment = Wire.welcome(hello, size);
                if (!linux && enrollment == null) throw new IOException("Invalid USB greeting");
                pump(out, enrollment);
            }
        }
    }

    static final class Wifi extends Transport {
        final InetSocketAddress address;
        final String service;
        private final List<byte[]> saved;
        private byte[] selected;
        private volatile Socket socket;

        Wifi(Observer o, boolean full, String name, InetSocketAddress addr,
             List<byte[]> known) {
            super(o, full);
            service = name; address = addr;
            saved = new ArrayList<>(known);
            saved.removeIf(p -> !Wire.validPair(p));
        }
        @Override void closeLink() {
            Socket s = socket;
            if (s != null) try { s.close(); } catch (IOException ignored) {}
        }

        private final X509TrustManager trust = new X509TrustManager() {
            public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            public void checkClientTrusted(X509Certificate[] chain, String auth) throws CertificateException {
                throw new CertificateException("Client certificates not accepted");
            }
            public void checkServerTrusted(X509Certificate[] chain, String auth) throws CertificateException {
                if (chain == null || chain.length == 0) throw new CertificateException("Missing peer certificate");
                chain[0].checkValidity();
                try {
                    byte[] digest = MessageDigest.getInstance("SHA-256").digest(chain[0].getEncoded());
                    for (byte[] pair : saved) {
                        if (MessageDigest.isEqual(digest, Arrays.copyOf(pair, 32))) {
                            selected = pair;
                            return;
                        }
                    }
                } catch (NoSuchAlgorithmException e) { throw new CertificateException(e); }
                throw new CertificateException("The peer has not been paired");
            }
        };

        @Override void connect() throws IOException, GeneralSecurityException, InterruptedException {
            if (saved.isEmpty()) return;
            SSLContext context = SSLContext.getInstance("TLS");
            context.init(null, new TrustManager[]{trust}, null);
            try (SSLSocket tls = (SSLSocket) context.getSocketFactory().createSocket()) {
                socket = tls;
                if (closed) return;
                List<String> protocols = new ArrayList<>(Arrays.asList(tls.getSupportedProtocols()));
                protocols.retainAll(Arrays.asList("TLSv1.3", "TLSv1.2"));
                if (protocols.isEmpty()) throw new IOException("No TLS");
                tls.setEnabledProtocols(protocols.toArray(new String[0]));
                tls.setTcpNoDelay(true);
                tls.setKeepAlive(true);
                tls.setSoTimeout(2500);
                tls.connect(address, 1700);
                tls.startHandshake();
                if (closed || selected == null) return;

                DataInputStream in = new DataInputStream(tls.getInputStream());
                OutputStream out = tls.getOutputStream();
                out.write(selected, 32, 32); out.flush();
                int first = in.readUnsignedByte(), second = in.readUnsignedByte();
                if (first != 'O' || second != 'K') return;

                // After the greeting the server never sends input. A close or an unexpected
                // byte tears down this route immediately, even when the pointer is idle.
                tls.setSoTimeout(0);
                Thread reader = new Thread(() -> {
                    try { in.read(); } catch (IOException ignored) {}
                    finally { abort(); }
                }, "PadWifiMonitor");
                reader.setDaemon(true);
                reader.start();
                pump(out, null);
            }
        }
    }
}
