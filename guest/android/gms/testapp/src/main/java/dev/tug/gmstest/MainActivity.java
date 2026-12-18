package dev.tug.gmstest;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Messenger;
import android.util.Log;
import android.widget.TextView;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.maps.MapsInitializer;
import com.google.firebase.messaging.FirebaseMessaging;

/** Starts with no extra: Firebase's own path. With --es check raw: the bare token requests. With --es check location: location and maps.
 * With --es check signatures: the signatures Android reports for the stubs and for dev.tug.spooftest. */
public final class MainActivity extends Activity {
    static final String TAG = "TugGmsTest";
    private TextView status;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        status = new TextView(this);
        setContentView(status);
        String check = String.valueOf(getIntent().getStringExtra("check"));
        if (check.equals("raw")) {
            requestTokensByIntent();
        } else if (check.equals("location")) {
            askForLocationAndMaps();
        } else if (check.equals("signatures")) {
            for (String packageName : new String[] {"com.google.android.gms", "com.android.vending", "dev.tug.spooftest"}) {
                showSignature(packageName);
            }
        } else {
            int availability = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this);
            show("availability: " + availability + " " + new ConnectionResult(availability));
            FirebaseMessaging.getInstance().getToken().addOnCompleteListener(task -> show(task.isSuccessful()
                    ? "token: " + task.getResult()
                    : "token failed: " + task.getException()));
        }
    }

    private void requestTokensByIntent() {
        Messenger replies = new Messenger(new Handler(Looper.getMainLooper(), message -> {
            Intent reply = (Intent) message.obj;
            show("raw reply: " + reply.getAction() + " registration_id=" + reply.getStringExtra("registration_id"));
            return true;
        }));
        PendingIntent app = PendingIntent.getBroadcast(this, 0, new Intent("dev.tug.gmstest.IDENTITY").setPackage(getPackageName()), PendingIntent.FLAG_IMMUTABLE);
        sendBroadcast(tokenRequest("com.google.iid.TOKEN_REQUEST", app, replies, "|ID|7|"));
        try {
            startService(tokenRequest("com.google.android.c2dm.intent.REGISTER", app, replies, "|ID|8|"));
        } catch (IllegalStateException e) {
            show("REGISTER by startService refused: " + e);
        }
    }

    private static Intent tokenRequest(String action, PendingIntent app, Messenger replies, String kid) {
        return new Intent(action)
                .setPackage("com.google.android.gms")
                .putExtra("app", app)
                .putExtra("google.messenger", replies)
                .putExtra("kid", kid)
                .putExtra("sender", "123456789012");
    }

    private void askForLocationAndMaps() {
        LocationServices.getFusedLocationProviderClient(this).getLastLocation().addOnCompleteListener(task -> show(task.isSuccessful()
                ? "location: " + task.getResult()
                : "location failed: " + task.getException()));
        try {
            show("maps initialize: " + new ConnectionResult(MapsInitializer.initialize(this)));
        } catch (RuntimeException e) {
            show("maps initialize threw: " + e);
        }
    }

    private void showSignature(String packageName) {
        try {
            PackageInfo info = getPackageManager().getPackageInfo(packageName,
                    PackageManager.GET_SIGNATURES | PackageManager.GET_SIGNING_CERTIFICATES);
            show(packageName + " signatures[0] sha256=" + sha256(info.signatures[0].toByteArray())
                    + " signingInfo sha256=" + sha256(info.signingInfo.getApkContentsSigners()[0].toByteArray()));
        } catch (PackageManager.NameNotFoundException e) {
            show(packageName + ": not visible or not installed");
        }
    }

    private static String sha256(byte[] bytes) {
        try {
            StringBuilder hex = new StringBuilder();
            for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes)) hex.append(String.format("%02x", b));
            return hex.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new AssertionError(e);
        }
    }

    private void show(String line) {
        Log.i(TAG, line);
        status.append(line + "\n");
    }
}
