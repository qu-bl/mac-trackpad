package io.bolin.trackpadusb;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.security.SecureRandom;
import java.util.Locale;

/** Ephemeral ADB rendezvous name. Only an established route receives this capability. */
final class MirrorTicket {
    private static final SecureRandom random = new SecureRandom();
    private static final long MASK = (1L << 46) - 1;
    final String name;
    final byte[] beat;

    MirrorTicket() { this(random.nextLong()); }
    MirrorTicket(long bits) {
        long value = bits & MASK;
        name = String.format(Locale.ROOT, "io.bolin.trackpadusb.m1.%012x", value);
        // Legacy hosts accept both floats (magnitude 2048..<4096) and ignore heartbeat data.
        beat = ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN).put((byte) 8)
                .putInt(0xc5000000 | (int)(value >>> 23))
                .putInt(0x45000000 | ((int)value & 0x7fffff)).array();
    }
}
