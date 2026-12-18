package dev.tug.gms;

import android.app.PendingIntent;
import android.content.Intent;
import android.os.Bundle;
import android.os.Message;
import android.os.Messenger;
import android.os.RemoteException;
import android.util.Log;

/** The older token request: an intent naming the app by a PendingIntent, answered through its Messenger. */
final class IntentRequest {
    static void answer(Intent request) {
        PendingIntent app = request.getParcelableExtra("app", PendingIntent.class);
        Messenger replyTo = request.getParcelableExtra("google.messenger", Messenger.class);
        if (app == null || replyTo == null) {
            Log.w("TugGms", "token request without app or messenger: " + request);
            return;
        }
        Bundle registration = Tokens.register(app.getCreatorPackage(), request.getExtras());
        String kid = request.getStringExtra("kid");
        if (kid != null) {
            for (String key : registration.keySet()) registration.putString(key, kid + registration.getString(key));
        }
        Intent reply = new Intent("com.google.android.c2dm.intent.REGISTRATION");
        reply.putExtras(registration);
        Message message = Message.obtain();
        message.obj = reply;
        try {
            replyTo.send(message);
        } catch (RemoteException e) {
            Log.w("TugGms", "app went away before its token", e);
        }
    }
}
