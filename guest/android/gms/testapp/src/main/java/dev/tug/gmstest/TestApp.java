package dev.tug.gmstest;

import android.app.Application;

import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;

/** A Firebase app with made-up project values in the formats Firebase checks: no real Firebase project exists. */
public final class TestApp extends Application {
    @Override
    public void onCreate() {
        super.onCreate();
        if (FirebaseApp.getApps(this).isEmpty()) {
            FirebaseApp.initializeApp(this, new FirebaseOptions.Builder()
                    .setApplicationId("1:123456789012:android:0123456789abcdef")
                    .setApiKey("AIzaSyTugTugTugTugTugTugTugTugTugTugTug")
                    .setProjectId("tug-gms-test")
                    .setGcmSenderId("123456789012")
                    .build());
        }
    }
}
