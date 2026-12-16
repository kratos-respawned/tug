package dev.tug.gmstest;

import android.util.Log;

import com.google.firebase.messaging.FirebaseMessagingService;
import com.google.firebase.messaging.RemoteMessage;

public final class Messages extends FirebaseMessagingService {
    @Override
    public void onMessageReceived(RemoteMessage message) {
        Log.i(MainActivity.TAG, "onMessageReceived from " + message.getFrom() + " id " + message.getMessageId() + ": " + message.getData());
    }

    @Override
    public void onNewToken(String token) {
        Log.i(MainActivity.TAG, "onNewToken: " + token);
    }
}
