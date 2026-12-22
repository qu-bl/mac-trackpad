package io.bolin.trackpadusb;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

/** A new challenge and session for every GATT connection. Input is never sent in cleartext. */
final class BleSession {
    static final int MAX_FRAMES = 8;
    private final byte[] client = new byte[16];
    private final Cipher cipher;
    private SecretKey key;
    private boolean challenged;
    private long counter;

    BleSession() throws GeneralSecurityException {
        new SecureRandom().nextBytes(client);
        cipher = Cipher.getInstance("AES/GCM/NoPadding");
    }

    byte[] hello() {
        return ByteBuffer.allocate(17).put((byte)1).put(client).array();
    }

    private byte[] derive(byte[] credential, String label, byte[] response) throws GeneralSecurityException {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(credential, 32, 32, "HmacSHA256"));
        mac.update(label.getBytes(StandardCharsets.US_ASCII));
        mac.update(client);
        mac.update(response, 0, 16);
        return mac.doFinal();
    }

    void authenticate(List<byte[]> trusted, byte[] response) throws GeneralSecurityException {
        if (challenged) throw new GeneralSecurityException("Already challenged");
        challenged = true;
        if (response == null || response.length != 32) throw new GeneralSecurityException("Invalid greeting");
        byte[] proof = Arrays.copyOfRange(response, 16, 32);
        for (byte[] credential : trusted) {
            if (!Wire.validPair(credential)) continue;
            byte[] expected = Arrays.copyOf(derive(credential, "pad1-auth", response), 16);
            if (MessageDigest.isEqual(proof, expected)) {
                key = new SecretKeySpec(derive(credential, "pad1-data", response), "AES");
                return;
            }
        }
        throw new GeneralSecurityException("No matching USB credentials");
    }

    interface Writer {
        void write(byte[] value) throws IOException;
    }

    // A failed / timed-out write leaves the receiver counter uncertain. Discard the session.
    void send(byte[] frames, int mtu, Writer writer) throws IOException, GeneralSecurityException {
        if (key == null || counter > 0xffff_ffffL) throw new GeneralSecurityException("No live session");
        if (mtu < 23 || frames.length == 0 || frames.length > MAX_FRAMES * 9 || frames.length % 9 != 0)
            throw new IOException("Invalid BLE packet");
        SecretKey active = key;
        key = null;
        byte[] nonce = ByteBuffer.allocate(12).putLong(0).putInt((int)counter).array();
        cipher.init(Cipher.ENCRYPT_MODE, active, new GCMParameterSpec(128, nonce));
        byte[] sealed = cipher.doFinal(frames);
        for (int offset = 0; offset < sealed.length;) {
            int count = Math.min(mtu - 4, sealed.length - offset);
            byte[] part = new byte[count + 1];
            part[0] = (byte)(offset + count < sealed.length ? 2 : 3);
            System.arraycopy(sealed, offset, part, 1, count);
            writer.write(part);
            offset += count;
        }
        counter++;
        key = active;
    }
}
