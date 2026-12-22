package io.bolin.trackpadusb;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.regex.Pattern;

/** Wire.swift uses 9-byte frames. A local UI may never send registration frames. */
final class Wire {
    private static final String[] NAMES = {
        "", "move", "scroll", "leftDown", "leftUp", "click", "rightClick", "release",
        "heartbeat", "", "zoom", "rotate", "smartZoom", "page", "notifications", "lookup",
        "desktop", "apps", "mission", "appExpose", "spaces", "keyboardTap", "keyboardVisible",
        "", "keyboardDown", "keyboardUp"
    };
    static final byte[] HEARTBEAT = frame("heartbeat", 0, 0);
    static final byte[] RELEASE = frame("release", 0, 0);
    static final byte[] HIDE = frame("keyboardVisible", 0, 0);
    static final byte[] CLEAR = contacts(new double[0]);

    static byte[] frame(String key, double x, double y) {
        if (key == null || key.isEmpty() || !Double.isFinite(x) || !Double.isFinite(y) ||
            Math.abs(x) > 4096 || Math.abs(y) > 4096) return null;
        int i = 1;
        while (i < NAMES.length && !NAMES[i].equals(key)) ++i;
        if (i == NAMES.length) return null;
        if (i == 21 || i == 24 || i == 25) {
            if (x < 0 || x > 127 || x != (int)x || y < 0 || y > (i == 21 ? 15 : 0) || y != (int)y)
                return null;
        } else if (i == 22 && !((x == 0 && y == 0) || (x == 1 && (y == 0 || y == 1)))) return null;
        return ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN)
                .put((byte)i).putFloat((float)x).putFloat((float)y).array();
    }

    static byte[] contacts(double[] xy) {
        if (xy == null || xy.length > 10 || xy.length % 2 != 0) return null;
        long word = xy.length / 2;
        for (int i = 0; i < xy.length; i++) {
            double value = xy[i];
            if (!(value >= 0 && value <= 1)) return null;
            word |= Math.round(63 * value) << (3 + 6 * i);
        }
        return ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN).put((byte)23).putLong(word).array();
    }

    private static final Pattern TICKET = Pattern.compile("BP1:[0-9a-f]{64}:[0-9a-f]{64}");
    static byte[] ticket(String text) {
        if (text == null || !TICKET.matcher(text).matches()) return null;
        byte[] pair = new byte[64];
        for (int i = 0; i < 64; ++i) {
            int j = 4 + 2 * i + (i >= 32 ? 1 : 0);
            pair[i] = (byte) Integer.parseInt(text.substring(j, j + 2), 16);
        }
        return validPair(pair) ? pair : null;
    }

    static boolean validPair(byte[] pair) {
        if (pair == null || pair.length != 64) return false;
        int certificate = 0, token = 0;
        for (int i = 0; i < 32; i++) {
            certificate |= pair[i]; token |= pair[32+i];
        }
        return certificate != 0 && token != 0;
    }

    static byte[] welcome(byte[] b, int read) {
        if (read != 68 || b.length < read || b[0] != 'P' || b[1] != 'A' ||
                b[2] != 'D' || b[3] != '2') return null;
        byte[] pair = Arrays.copyOfRange(b, 4, 68);
        return validPair(pair) ? pair : null;
    }

    // Inclusive indices. A malformed or multipart range is rejected.
    static long[] range(String header, long size) {
        if (size < 1 || header == null || !header.startsWith("bytes=") || header.length() > 56) return null;
        int split = header.indexOf('-', 6);
        if (split == -1 || header.indexOf('-', split + 1) != -1) return null;
        try {
            String a = header.substring(6, split), b = header.substring(split + 1);
            long start = a.isEmpty() ? Math.max(0, size - Long.parseLong(b)) : Long.parseLong(a);
            long end = a.isEmpty() || b.isEmpty() ? size - 1 : Math.min(size - 1, Long.parseLong(b));
            return start >= 0 && start <= end ? new long[] {start, end} : null;
        } catch (NumberFormatException e) { return null; }
    }
    private Wire() {}
}
