package io.bolin.trackpadusb;

import android.app.Activity;
import android.os.ParcelFileDescriptor;
import java.io.*;

/** Test APK only, replaces the physical accessory with a pair of local descriptors. */
final class EmulatedCable {
    static Transport.Usb connect(Activity activity, Transport.Observer observer) {
        final ParcelFileDescriptor[] ends;
        try { ends = ParcelFileDescriptor.createSocketPair(); }
        catch (IOException e) { throw new AssertionError(e); }
        new Thread(() -> {
            try (InputStream input = new ParcelFileDescriptor.AutoCloseInputStream(ends[1]);
                 DataInputStream frames = new DataInputStream(input);
                 OutputStream out = new FileOutputStream(ends[1].getFileDescriptor())) {
                byte[] hello = new byte[68];
                System.arraycopy(new byte[]{'Q','J','L','X'}, 0, hello, 0, 4);
                out.write(hello);
                byte[] f = new byte[9], last = new byte[9];
                while (true) {
                    frames.readFully(f);
                    if (f[0] == 8 && f[4] == (byte)0xc5 && f[8] == 0x45 &&
                            !java.util.Arrays.equals(last, f)) {
                        try (OutputStream target = activity.openFileOutput("beat", 0)) {
                            target.write(f);
                        }
                        last = f.clone();
                    }
                }
            } catch (IOException closed) { /* Peer was removed. */ }
        }, "AccessoryPeer").start();
        return new Transport.Usb(observer, ends[0]);
    }
}
