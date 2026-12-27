package io.bolin.trackpadusb;

import java.util.*;

public final class WireTest {
    static int passed = 0;
    private static void check(boolean condition) { if (!condition) throw new AssertionError(passed); passed++; }
    public static void main(String[] args) throws Exception {
        check("cmn-Hans-CN".equals(Mandarin.select(Arrays.asList("en-US","cmn-Hans-CN"))));
        check("zh-CN".equals(Mandarin.select(Arrays.asList("cmn-Hans-CN","zh-CN"))));
        check("zh_Hans_CN".equals(Mandarin.select(Arrays.asList("zh_Hans_CN","ja-JP"))));
        check(Mandarin.select(Arrays.asList("en-US","zh-HK","yue-Hant-HK")) == null);
        check(Mandarin.select(Collections.emptyList()) == null);
        byte[][] parts = Wire.dictation("你好，Mac 和 Linux！🌐");
        StringBuilder encoded = new StringBuilder();
        for (byte[] part : parts) for (byte b : part) encoded.append(String.format("%02x", b));
        check(encoded.toString().equals("1a80e4bda0e5a5bdef1a01bc8c4d616320e51a02928c204c696e751a0378efbc81f09f8c1a4490000000000000"));
        check(Wire.dictation("a\nb") == null && Wire.dictation(" ") == null);
        check(Wire.dictation(String.join("", Collections.nCopies(113, "好"))) == null);
        check(Wire.dictation(String.join("", Collections.nCopies(112, "好"))).length == 48);
        byte[] linux = Arrays.copyOf(new byte[]{81,74,76,88},68);
        check(Wire.linuxHello(linux,68) && Wire.welcome(linux,68)==null);
        linux[67] = 1;
        check(!Wire.linuxHello(linux,68));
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
        System.out.println("PASS " + passed + " wire, contacts, AOA checks");
    }
}
