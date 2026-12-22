package io.bolin.trackpadusb;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;

/** Exercise the APK's actual TLS writer against a disposable loopback Mac receiver. */
public final class WifiTest {
    static InetSocketAddress server;
    static AtomicReference<byte[]> bound = new AtomicReference<>();
    static void check(boolean condition) { if (!condition) throw new AssertionError(); }
    static void attempt(byte[] pair, boolean scan, boolean success, boolean extended) throws Exception {
        boolean[] connected = {false};
        Transport.Wifi t = new Transport.Wifi(new Transport.Observer() {
            public void up(Transport t, byte[] update) {
                connected[0] = true;
                if (update != null) bound.set(update);
                t.send(Wire.frame("click",0,0));
                t.send(Wire.frame("keyboardVisible",1,0));
                t.send(Wire.frame("keyboardDown",55,0));
                t.send(Wire.frame("keyboardUp",55,0));
                t.send(Wire.contacts(new double[]{1,1}));
            }
            public void down(Transport t) {}
        }, extended, "local", server, scan ? Collections.emptyList() : Collections.singletonList(pair),
        scan ? pair : null);
        t.start();
        t.join(5000);
        if (t.isAlive()) { t.abort(); throw new AssertionError("reader did not detect disconnect"); }
        check(t.closed && !t.ready && connected[0] == success);
    }
    public static void main(String[] args) throws Exception {
        DataInputStream in = new DataInputStream(System.in);
        server = new InetSocketAddress("127.0.0.1", in.readInt());
        byte[] ticket = new byte[64]; in.readFully(ticket);
        byte[] badPin = ticket.clone(); badPin[0] ^= 1;
        attempt(badPin, true, false, true);
        byte[] badToken = ticket.clone(); badToken[63] ^= 1;
        attempt(badToken, true, false, true);
        attempt(ticket, true, true, true);
        check(bound.get() != null && !Arrays.equals(bound.get(), ticket));
        attempt(ticket, true, false, true);
        attempt(bound.get(), false, true, true);
        attempt(bound.get(), false, true, false);
        System.out.println("PASS pinned TLS, wrong pin/token rejection, QR activation, no ticket reuse, reconnect, legacy Wi-Fi, disconnect");
    }
}
