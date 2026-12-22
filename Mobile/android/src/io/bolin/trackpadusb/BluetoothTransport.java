package io.bolin.trackpadusb;

import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.os.Build;
import android.os.ParcelUuid;
import java.io.*;
import java.security.GeneralSecurityException;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;

/** Android 12+ central. Discovery hints are untrusted. All GATT operations are serialized. */
final class BluetoothTransport extends Transport {
    private static final UUID SERVICE = UUID.fromString("533DCA70-F64B-4E22-9B69-0E2F7CB91C30");
    private static final UUID IO = UUID.fromString("533DCA71-F64B-4E22-9B69-0E2F7CB91C30");
    private final Context context;
    private final BluetoothAdapter adapter;
    private final List<byte[]> trusted;
    private final int cursor;
    private final AtomicReference<BluetoothGatt> link = new AtomicReference<>();
    private final CompletableFuture<Boolean> connected = new CompletableFuture<>();
    private final CompletableFuture<Boolean> discovered = new CompletableFuture<>();
    private final CompletableFuture<Integer> negotiated = new CompletableFuture<>();
    private final CompletableFuture<byte[]> response = new CompletableFuture<>();
    private volatile CompletableFuture<Boolean> ack;
    private BluetoothGattCharacteristic channel;

    BluetoothTransport(Observer observer, Context context, BluetoothAdapter adapter,
                       List<byte[]> known, int cursor) {
        super(observer, true);
        this.context = context;
        this.adapter = adapter;
        trusted = new ArrayList<>(known);
        trusted.removeIf(p -> !Wire.validPair(p));
        this.cursor = cursor;
    }

    private BluetoothDevice find() throws IOException, InterruptedException {
        BluetoothLeScanner scanner = adapter.getBluetoothLeScanner();
        if (scanner == null) throw new IOException("Bluetooth unavailable");
        CompletableFuture<Boolean> first = new CompletableFuture<>();
        Map<String, BluetoothDevice> choices = new ConcurrentSkipListMap<>();
        ScanCallback scan = new ScanCallback() {
            @Override public void onScanResult(int type, ScanResult result) {
                if (result == null || !result.isConnectable() || choices.size() >= 24) return;
                BluetoothDevice device = result.getDevice();
                try {
                    choices.put(device.getAddress(), device);
                    first.complete(true);
                } catch (SecurityException revoked) { first.complete(false); }
            }
            @Override public void onScanFailed(int code) { first.complete(false); }
        };
        ScanFilter filter = new ScanFilter.Builder().setServiceUuid(new ParcelUuid(SERVICE)).build();
        ScanSettings settings = new ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_BALANCED).build();
        try {
            scanner.startScan(Collections.singletonList(filter), settings, scan);
            if (!await(first, 10000)) throw new IOException("Discovery unavailable");
            // Rotate across nearby receivers, including when the first advertiser is untrusted.
            Thread.sleep(400);
            List<BluetoothDevice> devices = new ArrayList<>(choices.values());
            return devices.get(Math.floorMod(cursor, devices.size()));
        } finally {
            try { scanner.stopScan(scan); } catch (RuntimeException ignored) {}
        }
    }

    private final BluetoothGattCallback events = new BluetoothGattCallback() {
        @Override public void onConnectionStateChange(BluetoothGatt g, int status, int state) {
            if (status != BluetoothGatt.GATT_SUCCESS || state == BluetoothProfile.STATE_DISCONNECTED) abort();
            else if (state == BluetoothProfile.STATE_CONNECTED) connected.complete(true);
        }
        @Override public void onServicesDiscovered(BluetoothGatt g, int status) {
            discovered.complete(status == BluetoothGatt.GATT_SUCCESS);
        }
        @Override public void onMtuChanged(BluetoothGatt g, int mtu, int status) {
            negotiated.complete(status == BluetoothGatt.GATT_SUCCESS ? mtu : 23);
        }
        @Override public void onCharacteristicWrite(BluetoothGatt g, BluetoothGattCharacteristic c, int status) {
            CompletableFuture<Boolean> pending = ack;
            if (pending != null && IO.equals(c.getUuid())) pending.complete(status == BluetoothGatt.GATT_SUCCESS);
        }
        @SuppressWarnings("deprecation")
        @Override public void onCharacteristicRead(BluetoothGatt g, BluetoothGattCharacteristic c, int status) {
            onCharacteristicRead(g, c, c.getValue(), status);
        }
        @Override public void onCharacteristicRead(BluetoothGatt g, BluetoothGattCharacteristic c,
                                                    byte[] bytes, int status) {
            if (IO.equals(c.getUuid()))
                response.complete(status == BluetoothGatt.GATT_SUCCESS && bytes != null ? bytes.clone() : null);
        }
    };

    private static <T> T await(CompletableFuture<T> future, int timeout) throws IOException {
        try { return future.get(timeout, TimeUnit.MILLISECONDS); }
        catch (InterruptedException e) { Thread.currentThread().interrupt(); throw new InterruptedIOException(); }
        catch (ExecutionException | TimeoutException e) { throw new IOException(e); }
    }

    @SuppressWarnings("deprecation")
    private void write(byte[] value) throws IOException {
        BluetoothGatt g = link.get();
        if (closed || g == null) throw new IOException("Disconnected");
        CompletableFuture<Boolean> sent = new CompletableFuture<>();
        ack = sent;
        boolean started;
        if (Build.VERSION.SDK_INT >= 33) {
            started = g.writeCharacteristic(channel, value, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT)
                    == BluetoothStatusCodes.SUCCESS;
        } else {
            channel.setWriteType(BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
            started = channel.setValue(value) && g.writeCharacteristic(channel);
        }
        if (!started || !await(sent, 1800)) throw new IOException("Write failed");
    }

    @Override void connect() throws IOException, GeneralSecurityException, InterruptedException {
        if (trusted.isEmpty()) return;
        BluetoothDevice device = find();
        if (closed) return;
        BluetoothGatt g = device.connectGatt(context, false, events, BluetoothDevice.TRANSPORT_LE);
        link.set(g);
        if (g == null || closed || !await(connected, 5000)) return;
        if (!g.discoverServices() || !await(discovered, 3500)) return;
        BluetoothGattService service = g.getService(SERVICE);
        channel = service == null ? null : service.getCharacteristic(IO);
        int required = BluetoothGattCharacteristic.PROPERTY_READ | BluetoothGattCharacteristic.PROPERTY_WRITE;
        if (channel == null || (channel.getProperties() & required) != required) return;
        int mtu = g.requestMtu(96) ? await(negotiated, 2000) : 23;
        if (mtu < 23 || mtu > 517) return;
        BleSession session = new BleSession();
        write(session.hello());
        if (!g.readCharacteristic(channel)) return;
        session.authenticate(trusted, await(response, 2000));
        g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH);
        pump(new ByteArrayOutputStream(BleSession.MAX_FRAMES * 9) {
            @Override public void flush() throws IOException {
                try { session.send(toByteArray(), mtu, BluetoothTransport.this::write); }
                catch (GeneralSecurityException e) { throw new IOException(e); }
                reset();
            }
        }, null);
    }

    @Override int batchFrames() { return BleSession.MAX_FRAMES; }

    @Override void closeLink() {
        BluetoothGatt g = link.getAndSet(null);
        if (g == null) return;
        try { g.disconnect(); } catch (RuntimeException ignored) {}
        try { g.close(); } catch (RuntimeException ignored) {}
    }
}
