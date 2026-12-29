package io.bolin.trackpadusb;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Locale;

public final class MirrorTicketTest {
    public static void main(String[] args) {
        for (long bits : new long[]{0, 1, 0x7fffffL, 0x800000L, 0x123456789abcL, -1L}) {
            MirrorTicket ticket = new MirrorTicket(bits);
            ByteBuffer b = ByteBuffer.wrap(ticket.beat).order(ByteOrder.LITTLE_ENDIAN);
            if (ticket.beat.length != 9 || b.get() != 8) throw new AssertionError();
            float x = b.getFloat(), y = b.getFloat();
            if (!(x <= -2048 && x > -4096 && y >= 2048 && y < 4096)) throw new AssertionError();
            long id = ((Float.floatToRawIntBits(x) & 0x7fffffL) << 23)
                    | (Float.floatToRawIntBits(y) & 0x7fffffL);
            String suffix = String.format(Locale.ROOT, "%012x", id);
            if (id != (bits & 0x3fffffffffffL) ||
                    !ticket.name.equals("io.bolin.trackpadusb.m1." + suffix)) throw new AssertionError();
        }
    }
}
