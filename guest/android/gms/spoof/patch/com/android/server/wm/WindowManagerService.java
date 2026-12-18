package com.android.server.wm;

import android.os.IBinder;
import android.os.SystemClock;

import lanchon.dexpatcher.annotation.DexAdd;
import lanchon.dexpatcher.annotation.DexEdit;
import lanchon.dexpatcher.annotation.DexIgnore;
import lanchon.dexpatcher.annotation.DexWrap;

@DexEdit(contentOnly = true)
public class WindowManagerService {
    @DexIgnore
    WindowManagerGlobalLock mGlobalLock;
    @DexIgnore
    RootWindowContainer mRoot;

    @DexAdd
    private volatile IBinder inputFocus;

    @DexIgnore
    public void syncInputTransactions(boolean waitForAnimations) {
        throw null;
    }

    // Android's input dispatcher reports here where key focus went, tens of ms after the window manager asked for it.
    @DexWrap
    void reportFocusChanged(IBinder oldToken, IBinder newToken) {
        inputFocus = newToken;
        reportFocusChanged(oldToken, newToken);
    }

    @DexAdd
    void waitForInputFocus() {
        IBinder wanted;
        synchronized (mGlobalLock) {
            WindowState focus = mRoot.getTopFocusedDisplayContent().mCurrentFocus;
            wanted = focus == null ? null : focus.mInputChannelToken;
        }
        long deadline = SystemClock.uptimeMillis() + 200;
        while (wanted != null && inputFocus != wanted && SystemClock.uptimeMillis() < deadline) {
            SystemClock.sleep(2);
        }
    }
}
