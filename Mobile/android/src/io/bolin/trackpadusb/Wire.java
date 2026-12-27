package io.bolin.trackpadusb;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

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

    static byte[][] dictation(String text) {
        if (text == null || text.trim().isEmpty() || text.matches("(?s).*[\\p{Cc}\\u2028\\u2029].*")) return null;
        byte[] raw = text.getBytes(java.nio.charset.StandardCharsets.UTF_8);
        if (raw.length > 48 * 7) return null;
        byte[][] frames = new byte[(raw.length + 6) / 7][9];
        for (int i = 0; i < frames.length; i++) {
            frames[i][0] = 26;
            frames[i][1] = (byte)(i | (i == 0 ? 128 : 0) | (i + 1 == frames.length ? 64 : 0));
            System.arraycopy(raw, i * 7, frames[i], 2, Math.min(7, raw.length - i * 7));
        }
        return frames;
    }

    static boolean linuxHello(byte[] data, int size) {
        if (size != 68 || data.length < size || data[0] != 'Q' || data[1] != 'J'
                || data[2] != 'L' || data[3] != 'X') return false;
        for (int i = 4; i < size; i++) if (data[i] != 0) return false;
        return true;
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

    private Wire() {}
}
