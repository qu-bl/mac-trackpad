package io.bolin.trackpadusb;

import java.util.*;

public final class WireTest {
    static int passed = 0;
    private static void check(boolean condition) { if (!condition) throw new AssertionError(passed); passed++; }
    public static void main(String[] args) throws Exception {
        String[] expected = {"", "move", "scroll", "leftDown", "leftUp", "click", "rightClick",
                "release", "heartbeat", "", "zoom", "rotate", "smartZoom", "page", "notifications",
                "lookup", "desktop", "apps", "mission", "appExpose", "spaces", "keyboardTap",
                "keyboardVisible", "", "keyboardDown", "keyboardUp"};
        for (int i = 0; i < expected.length; i++) {
            byte[] b = Wire.frame(expected[i], 1, i < 21 ? -2 : 0);
            check(expected[i].isEmpty() ? b == null :
                    Arrays.equals(b, new byte[]{(byte)i,0,0,(byte)128,63,0,0,0,(byte)(i < 21 ? 192 : 0)}));
        }
        check(Wire.frame("keyboardUp", 34, 1) == null);
        check(Wire.frame("keyboardVisible", 0, 1) == null);
        check(Wire.frame("keyboardTap", 34.5, 1) == null);
        check(Wire.frame("keyboardTap", 49, 2) != null);
        check(Wire.frame("unknown", 0, 0) == null);
        check(Wire.frame("enrolled", 0, 0) == null);
        check(Wire.frame("keyboardDown", Double.NaN, 1) == null);
        check(Wire.frame("move", -4097, 0) == null);
        check(Wire.frame("scroll", 0, Double.NEGATIVE_INFINITY) == null);
        check(Wire.contacts(new double[]{0}) == null);
        check(Wire.contacts(new double[]{1.1,.5}) == null);
        check(Wire.contacts(new double[12]) == null);
        check(Arrays.equals(Wire.CLEAR, new byte[]{23,0,0,0,0,0,0,0,0}));
        check(Arrays.equals(Wire.contacts(new double[]{1,1,1,1,1,1,1,1,1,1}),
                new byte[]{23,-3,-1,-1,-1,-1,-1,-1,127}));
        check(Arrays.equals(Wire.contacts(new double[]{.5,0}), new byte[]{23,1,1,0,0,0,0,0,0}));
        check(Arrays.equals(Wire.range("bytes=0-", 1024), new long[]{0,1023}));
        check(Arrays.equals(Wire.range("bytes=1023-9999", 1024), new long[]{1023,1023}));
        check(Arrays.equals(Wire.range("bytes=-64", 1024), new long[]{960,1023}));
        check(Wire.range("bytes=1024-", 1024) == null);
        check(Wire.range("bytes=2-1", 1024) == null);
        check(Wire.range("bytes=1-2,3-4", 1024) == null);
        check(Wire.range("bytes=-0", 1024) == null);
        byte[] welcome = new byte[16384];
        welcome[0]='P'; welcome[1]='A'; welcome[2]='D'; welcome[3]='2';
        check(Wire.welcome(welcome,68) == null);
        for (int i = 0; i < 64; ++i) welcome[4+i] = (byte)i;
        check(Wire.welcome(welcome,67) == null);
        check(Wire.welcome(welcome,16384) == null);
        check(Arrays.equals(Wire.welcome(welcome,68), Arrays.copyOfRange(welcome,4,68)));
        Arrays.fill(welcome,36,68,(byte)0);
        check(Wire.welcome(welcome,68) == null);
        Arrays.fill(welcome,4,36,(byte)0);
        welcome[36] = 1;
        check(Wire.welcome(welcome,68) == null);
        System.out.println("PASS " + passed + " wire, contacts, AOA, media range checks");
    }
}
