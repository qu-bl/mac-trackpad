package io.bolin.trackpadusb;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

public final class BleSessionTest {
    private static final byte[] pair = new byte[64], serverNonce = new byte[16];

    private static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    interface Operation { void run() throws Exception; }
    private static void reject(Operation operation) throws Exception {
        try { operation.run(); throw new AssertionError("Accepted invalid input"); }
        catch (GeneralSecurityException | IOException expected) {}
    }

    // Independent receiver for this test. Key material is generated specifically for this run.
    private static byte[] mac(String domain, byte[] challenge) throws Exception {
        Mac h = Mac.getInstance("HmacSHA256");
        h.init(new SecretKeySpec(Arrays.copyOfRange(pair, 32, 64), "HmacSHA256"));
        h.update(domain.getBytes(StandardCharsets.US_ASCII));
        h.update(challenge, 1, 16);
        return h.doFinal(serverNonce);
    }
    private static byte[] reply(BleSession session) throws Exception {
        byte[] hello = session.hello();
        check(hello.length == 17 && hello[0] == 1);
        byte[] response = Arrays.copyOf(serverNonce, 32);
        System.arraycopy(mac("pad1-auth", hello), 0, response, 16, 16);
        return response;
    }

    public static void main(String[] args) throws Exception {
        SecureRandom rng = new SecureRandom();
        rng.nextBytes(pair);
        rng.nextBytes(serverNonce);
        BleSession first = new BleSession();
        reject(() -> first.send(Wire.HEARTBEAT, 23, b -> { throw new AssertionError(); }));
        byte[] stale = reply(first);
        reject(() -> first.authenticate(Collections.emptyList(), stale));
        reject(() -> first.authenticate(Collections.singletonList(pair), stale));
        BleSession other = new BleSession();
        reject(() -> other.authenticate(Collections.singletonList(pair), stale));
        BleSession truncated = new BleSession();
        reject(() -> truncated.authenticate(Collections.singletonList(pair), Arrays.copyOf(reply(truncated), 31)));
        byte[] wrong = pair.clone(); wrong[63] ^= 1;
        BleSession untrusted = new BleSession();
        reject(() -> untrusted.authenticate(Collections.singletonList(wrong), reply(untrusted)));
        BleSession live = new BleSession();
        live.authenticate(Arrays.asList(wrong, pair), reply(live));
        reject(() -> live.send(new byte[10], 23, b -> { throw new AssertionError(); }));
        reject(() -> live.send(new byte[81], 23, b -> { throw new AssertionError(); }));
        SecretKeySpec key = new SecretKeySpec(mac("pad1-data", live.hello()), "AES");
        for (int sequence = 0; sequence <= 256; sequence++) {
            int mtu = new int[]{23, 35, 96, 517}[sequence % 4];
            byte[] frames = new byte[9 * (1 + (sequence / 4) % 8)];
            for (int i = 0; i < frames.length; i += 9)
                System.arraycopy(Wire.frame("move", sequence, i), 0, frames, i, 9);
            List<byte[]> parts = new ArrayList<>();
            live.send(frames, mtu, parts::add);
            ByteArrayOutputStream sealed = new ByteArrayOutputStream();
            for (int j = 0; j < parts.size(); j++) {
                byte[] part = parts.get(j);
                check(part.length > 1 && part.length <= mtu - 3);
                check(part[0] == (j == parts.size() - 1 ? 3 : 2));
                sealed.write(part, 1, part.length - 1);
            }
            check(sealed.size() == frames.length + 16);
            byte[] nonce = new byte[12];
            nonce[10] = (byte)(sequence >>> 8);
            nonce[11] = (byte)sequence;
            Cipher receiver = Cipher.getInstance("AES/GCM/NoPadding");
            receiver.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, nonce));
            check(Arrays.equals(frames, receiver.doFinal(sealed.toByteArray())));
        }
        reject(() -> live.send(Wire.RELEASE, 23, b -> { throw new IOException("lost link"); }));
        reject(() -> live.send(Wire.RELEASE, 23, b -> { throw new AssertionError(); }));
        System.out.println("PASS BLE USB-only trust, stale/incorrect proof rejection, 257 authenticated packets, MTU 23/35/96/517, disconnect");
    }
}
