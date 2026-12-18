package dev.tug.gms;

import android.app.Service;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.RemoteException;
import android.util.Log;

/** Firebase's token requests: bound with a Messenger (MessengerIpcClient), or started with an intent (Rpc's fallback). */
public final class RegisterService extends Service {
    private static final int REGISTER = 1;
    private final Messenger messenger = new Messenger(new Handler(Looper.getMainLooper(), this::answer));

    @Override
    public IBinder onBind(Intent intent) {
        Idle.bound();
        return messenger.getBinder();
    }

    @Override
    public boolean onUnbind(Intent intent) {
        Idle.unbound();
        return false;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null) IntentRequest.answer(intent);
        stopSelf(startId);
        Idle.exitSoon();
        return START_NOT_STICKY;
    }

    private boolean answer(Message request) {
        Bundle data = request.getData();
        Bundle reply = new Bundle();
        if (request.what == REGISTER) {
            reply.putBundle("data", Tokens.register(data.getString("pkg"), data.getBundle("data")));
        } else if (data.getBoolean("oneWay")) {
            // Settings Firebase sends one way, such as keeping proxied notifications: nothing to keep here.
            reply.putBoolean("ack", true);
        } else {
            reply.putBoolean("unsupported", true);
        }
        send(request, reply);
        return true;
    }

    private static void send(Message request, Bundle data) {
        Message response = Message.obtain();
        response.what = request.what;
        response.arg1 = request.arg1;
        response.setData(data);
        try {
            request.replyTo.send(response);
        } catch (RemoteException e) {
            Log.w("TugGms", "app went away before its answer", e);
        }
    }
}
