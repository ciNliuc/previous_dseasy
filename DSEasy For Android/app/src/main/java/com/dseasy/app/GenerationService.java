package com.dseasy.app;

import android.app.*;
import android.content.Intent;
import android.os.IBinder;

// Keep active HTTP transfers eligible to finish when the chat is backgrounded.
public final class GenerationService extends Service {
    static final String CHANNEL = "conversation";

    @Override
    public int onStartCommand(Intent intent, int flags, int id) {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(
                new NotificationChannel(CHANNEL, "回答生成", NotificationManager.IMPORTANCE_LOW));
        Intent open =
                new Intent(this, MainActivity.class)
                        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent tap =
                PendingIntent.getActivity(
                        this,
                        1,
                        open,
                        PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n =
                new Notification.Builder(this, CHANNEL)
                        .setSmallIcon(android.R.drawable.stat_notify_sync)
                        .setContentTitle("DSEasy")
                        .setContentText("正在生成回答")
                        .setContentIntent(tap)
                        .setOnlyAlertOnce(true)
                        .setOngoing(true)
                        .build();
        startForeground(17, n);
        return START_NOT_STICKY;
    }

    @Override
    public void onTimeout(int startId, int foregroundServiceType) {
        stopSelf();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
