package io.bolin.trackpadusb;

import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;

/** Credentials are never passed to WebView, exported in backups, or included in logs. */
final class PairingStore {
    private static final String KEY = "pad.enrollment.v1";
    private static final String LEGACY = "usb_enrollment";
    private static final int MAX = 8;
    private final SharedPreferences preferences;
    private final List<byte[]> pairs = new ArrayList<>();
    private boolean loaded;
    PairingStore(SharedPreferences preferences) { this.preferences = preferences; }

    private SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (store.containsAlias(KEY)) return (SecretKey) store.getKey(KEY, null);
        if (!create) throw new GeneralSecurityException();
        KeyGenerator k = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        k.init(new KeyGenParameterSpec.Builder(KEY,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return k.generateKey();
    }

    // Invoked serially, outside the display and transport threads.
    List<byte[]> read() {
        if (loaded) return new ArrayList<>(pairs);
        try {
            String existing = preferences.getString(KEY, null);
            if (existing != null) {
                byte[] data = Base64.decode(existing, Base64.NO_WRAP);
                Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
                c.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, data, 0, 12));
                byte[] raw = c.doFinal(data, 12, data.length - 12);
                if (raw.length % 64 != 0 || raw.length > MAX * 64) throw new GeneralSecurityException();
                for (int i = 0; i < raw.length; i += 64) {
                    byte[] pair = Arrays.copyOfRange(raw, i, i + 64);
                    if (Wire.validPair(pair)) pairs.add(pair);
                }
            } else {
                byte[] old = Base64.decode(preferences.getString(LEGACY, ""), Base64.NO_WRAP);
                if (Wire.validPair(old)) { pairs.add(old); write(); }
            }
            loaded = true;
        } catch (Exception ignored) {
            // A locked/unavailable keystore must not erase existing pairings.
        }
        return new ArrayList<>(pairs);
    }

    boolean add(byte[] item) {
        if (!loaded) read();
        if (!loaded || !Wire.validPair(item)) return false;
        byte[] digest = Arrays.copyOf(item, 32);
        pairs.removeIf(p -> MessageDigest.isEqual(digest, Arrays.copyOf(p, 32)));
        pairs.add(0, item);
        while (pairs.size() > MAX) pairs.remove(pairs.size() - 1);
        try { return write(); } catch (Exception unavailable) { return false; }
    }
    private boolean write() throws Exception {
        byte[] raw = new byte[pairs.size() * 64];
        for (int i = 0; i < pairs.size(); i++) System.arraycopy(pairs.get(i), 0, raw, 64 * i, 64);
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.ENCRYPT_MODE, key(true));
        byte[] iv = c.getIV(), encrypted = c.doFinal(raw);
        if (iv.length != 12) return false;
        byte[] data = Arrays.copyOf(iv, iv.length + encrypted.length);
        System.arraycopy(encrypted, 0, data, 12, encrypted.length);
        return preferences.edit().putString(KEY, Base64.encodeToString(data, Base64.NO_WRAP))
                .remove(LEGACY).commit();
    }
}
