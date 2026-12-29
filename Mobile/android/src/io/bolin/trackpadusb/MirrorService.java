package io.bolin.trackpadusb;

import android.app.*;
import android.content.Intent;
import android.os.IBinder;

/** Maintains only the external device link. Screen capture and input are performed by scrcpy. */
public final class MirrorService extends Service {
    private static final String CHANNEL = "android.mirror.v1";
    private static final String STOP = "io.bolin.trackpadusb.END_MIRROR";
    // All service handoffs and Activity lifecycle transitions run on the main thread.
    static MirrorLink owner;
    private MirrorLink attached;

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null || STOP.equals(intent.getAction())) {
            if (attached != null) attached.stop();
            stopSelf(startId);
            return START_NOT_STICKY;
        }
        try {
            NotificationManager manager = getSystemService(NotificationManager.class);
            manager.createNotificationChannel(new NotificationChannel(
                    CHANNEL, "Android 镜像", NotificationManager.IMPORTANCE_LOW));
            PendingIntent stop = PendingIntent.getService(this, 0,
                    new Intent(this, MirrorService.class).setAction(STOP), PendingIntent.FLAG_IMMUTABLE);
            Notification notification = new Notification.Builder(this, CHANNEL)
                    .setSmallIcon(android.R.drawable.ic_menu_view)
                    .setContentTitle("电脑正在镜像并控制此设备")
                    .setContentText("划掉极简触控板或点此处停止")
                    .setContentIntent(stop).setOngoing(true).setOnlyAlertOnce(true)
                    .setVisibility(Notification.VISIBILITY_PRIVATE)
                    .addAction(new Notification.Action.Builder(
                            android.graphics.drawable.Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
                            "停止镜像", stop).build()).build();
            startForeground(371, notification);
            attached = owner;
            if (attached == null || !attached.started(this)) stopSelf(startId);
        } catch (RuntimeException unavailable) {
            if (owner != null) owner.stop();
            stopSelf(startId);
        }
        return START_NOT_STICKY;
    }

    @Override public void onDestroy() {
        if (attached != null) attached.serviceEnded(this);
        super.onDestroy();
    }
}
