package io.bolin.trackpadusb;

import com.google.zxing.*;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;
import com.google.zxing.qrcode.QRCodeWriter;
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
        StringBuilder code = new StringBuilder("BP1:");
        for (int i = 0; i < 64; ++i) {
            welcome[4+i]=(byte)i;
            if (i == 32) code.append(':');
            code.append(String.format(Locale.ROOT, "%02x", i));
        }
        check(Wire.welcome(welcome,67) == null);
        check(Wire.welcome(welcome,16384) == null);
        check(Arrays.equals(Wire.welcome(welcome,68), Wire.ticket(code.toString())));
        check(Wire.ticket(code.toString().toUpperCase(Locale.ROOT)) == null);
        check(Wire.ticket("https://example.invalid") == null);
        check(Wire.ticket(code.toString()+"\n") == null);
        BitMatrix qr = new QRCodeWriter().encode(code.toString(),BarcodeFormat.QR_CODE,400,400);
        byte[] y = new byte[400*400];
        for (int i=0;i<y.length;i++) y[i]=qr.get(i%400,i/400)?0:(byte)255;
        PlanarYUVLuminanceSource src = new PlanarYUVLuminanceSource(y,400,400,0,0,400,400,false);
        String decoded = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(src))).getText();
        check(Arrays.equals(Wire.ticket(decoded),Wire.welcome(welcome,68)));
        System.out.println("PASS " + passed + " wire, contacts, AOA, media range and local QR checks");
    }
}
