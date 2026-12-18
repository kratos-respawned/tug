package dev.tug.gms;

import android.os.Bundle;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;

/** Fake FCM registration tokens: the same token for the same app and sender, every time. */
final class Tokens {
    static Bundle register(String packageName, Bundle request) {
        Bundle reply = new Bundle();
        if (request != null && request.containsKey("delete")) {
            reply.putString("unregistered", packageName);
        } else {
            String sender = request == null ? null : request.getString("sender");
            reply.putString("registration_id", token(packageName, sender));
        }
        return reply;
    }

    static String token(String packageName, String sender) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest((packageName + "/" + sender).getBytes(StandardCharsets.UTF_8));
            StringBuilder hex = new StringBuilder("tug:" + packageName + ":");
            for (int i = 0; i < 16; i++) hex.append(String.format("%02x", digest[i]));
            return hex.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new AssertionError(e);
        }
    }
}
