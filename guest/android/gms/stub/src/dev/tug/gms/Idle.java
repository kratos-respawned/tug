package dev.tug.gms;

import android.os.Handler;
import android.os.Looper;

/** Ends the stub's process a few seconds after its last call, so Play services costs nothing at rest. */
final class Idle {
    private static final long GRACE_MILLIS = 5000;
    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final Runnable exit = () -> System.exit(0);
    private static int bindings;

    static void bound() {
        bindings++;
        main.removeCallbacks(exit);
    }

    static void unbound() {
        bindings--;
        exitSoon();
    }

    static void exitSoon() {
        main.removeCallbacks(exit);
        if (bindings == 0) main.postDelayed(exit, GRACE_MILLIS);
    }
}
