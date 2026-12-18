package dev.tug.gms;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class TokenRequestReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        IntentRequest.answer(intent);
        Idle.exitSoon();
    }
}
