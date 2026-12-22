package io.bolin.trackpadusb;

import java.io.*;
import java.net.*;
import java.util.*;

/** Exercise the APK's actual TLS writer against a disposable loopback Mac receiver. */
public final class WifiTest {
    static InetSocketAddress server;
    static void check(boolean condition) { if (!condition) throw new AssertionError(); }
    static void attempt(byte[] pair, boolean success, boolean extended) throws Exception {
        boolean[] connected = {false};
        Transport.Wifi t = new Transport.Wifi(new Transport.Observer() {
            public void up(Transport t, byte[] update) {
                connected[0] = true;
                check(update == null);
                t.send(Wire.frame("click",0,0));
                t.send(Wire.frame("keyboardVisible",1,0));
                t.send(Wire.frame("keyboardDown",55,0));
                t.send(Wire.frame("keyboardUp",55,0));
                t.send(Wire.contacts(new double[]{1,1}));
            }
            public void down(Transport t) {}
        }, extended, "local", server, pair == null ? Collections.emptyList() : Collections.singletonList(pair));
        t.start();
        t.join(5000);
        if (t.isAlive()) { t.abort(); throw new AssertionError("reader did not detect disconnect"); }
        check(t.closed && !t.ready && connected[0] == success);
    }
    public static void main(String[] args) throws Exception {
        DataInputStream in = new DataInputStream(System.in);
        server = new InetSocketAddress("127.0.0.1", in.readInt());
        byte[] pair = new byte[64]; in.readFully(pair);
        attempt(null, false, true);
        attempt(new byte[64], false, true);
        byte[] badPin = pair.clone(); badPin[0] ^= 1;
        attempt(badPin, false, true);
        byte[] badToken = pair.clone(); badToken[63] ^= 1;
        attempt(badToken, false, true);
        attempt(pair, true, true);
        attempt(pair, true, true);
        attempt(pair, true, false);
        System.out.println("PASS USB trust required, TLS pin/token rejection, reconnect, legacy Wi-Fi, disconnect");
    }
}
