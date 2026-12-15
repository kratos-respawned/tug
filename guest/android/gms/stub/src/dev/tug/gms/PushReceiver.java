package dev.tug.gms;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.Iterator;

/**
 * Delivers a message to an app as FCM does: the RECEIVE broadcast that Firebase's receiver takes only from a holder
 * of c2dm.permission.SEND. Extras: package, and message, the body of an FCM HTTP v1 message
 * ({"data": {...}, "notification": {...}, "android": {"notification": {...}}}), bare or inside {"message": ...} as a
 * backend posts it. The result says why nothing was sent.
 */
public final class PushReceiver extends BroadcastReceiver {
    private static final int SENT = 0;
    private static final int REFUSED = 1;

    @Override
    public void onReceive(Context context, Intent intent) {
        String packageName = intent.getStringExtra("package");
        try {
            String refusal = refusal(context, packageName);
            if (refusal != null) {
                setResult(REFUSED, refusal, null);
            } else {
                JSONObject body = new JSONObject(intent.getStringExtra("message"));
                JSONObject message = body.optJSONObject("message");
                context.sendOrderedBroadcast(fcmIntent(packageName, message == null ? body : message), null);
                setResult(SENT, "sent to " + packageName, null);
            }
        } catch (JSONException | NullPointerException e) {
            setResult(REFUSED, "message is not an FCM message object: " + e.getMessage(), null);
        }
        Log.i("TugGms", getResultData());
        Idle.exitSoon();
    }

    private static String refusal(Context context, String packageName) {
        try {
            ApplicationInfo app = context.getPackageManager().getApplicationInfo(packageName, 0);
            // FCM does not wake a force-stopped app either; it gets messages again once it is opened.
            return (app.flags & ApplicationInfo.FLAG_STOPPED) != 0
                    ? packageName + " is force-stopped; open it once, then push again"
                    : null;
        } catch (PackageManager.NameNotFoundException e) {
            return packageName + " is not installed";
        }
    }

    private static Intent fcmIntent(String packageName, JSONObject message) throws JSONException {
        long now = System.currentTimeMillis();
        Intent fcm = new Intent("com.google.android.c2dm.intent.RECEIVE")
                .setPackage(packageName)
                .addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
                .putExtra("from", "tug")
                .putExtra("google.message_id", "0:" + now + "%tug")
                .putExtra("google.sent_time", now)
                .putExtra("google.delivered_priority", "high")
                .putExtra("google.original_priority", "high");
        JSONObject data = message.optJSONObject("data");
        for (Iterator<String> keys = data == null ? null : data.keys(); keys != null && keys.hasNext(); ) {
            String key = keys.next();
            fcm.putExtra(key, data.getString(key));
        }
        JSONObject notification = message.optJSONObject("notification");
        JSONObject android = message.optJSONObject("android");
        JSONObject androidNotification = android == null ? null : android.optJSONObject("notification");
        if (notification != null || androidNotification != null) {
            fcm.putExtra("gcm.n.e", "1");
            putNotification(fcm, notification);
            putNotification(fcm, androidNotification);
        }
        return fcm;
    }

    /** As Firebase reads them: gcm.notification.<key>, with the channel under its Android name. */
    private static void putNotification(Intent fcm, JSONObject notification) throws JSONException {
        for (Iterator<String> keys = notification == null ? null : notification.keys(); keys != null && keys.hasNext(); ) {
            String key = keys.next();
            String name = key.equals("channel_id") ? "android_channel_id" : key;
            fcm.putExtra("gcm.notification." + name, notification.getString(key));
        }
    }
}
