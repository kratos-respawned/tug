package com.android.server.wm;

import lanchon.dexpatcher.annotation.DexAdd;
import lanchon.dexpatcher.annotation.DexEdit;
import lanchon.dexpatcher.annotation.DexIgnore;
import lanchon.dexpatcher.annotation.DexWrap;

@DexEdit(contentOnly = true)
public class ActivityTaskManagerService {
    @DexIgnore
    WindowManagerGlobalLock mGlobalLock;
    @DexIgnore
    RootWindowContainer mRootWindowContainer;
    @DexIgnore
    WindowManagerService mWindowManager;

    // Waydroid's composer raises the app of the Mac window that got keyboard focus and sends the click right after;
    // returning once input has the new layer order lets that click land in the raised app.
    @DexWrap
    public void setFocusedTask(int taskId) {
        Task before = topTask();
        setFocusedTask(taskId);
        if (topTask() != before) {
            mWindowManager.syncInputTransactions(false);
        }
    }

    @DexAdd
    private Task topTask() {
        synchronized (mGlobalLock) {
            return mRootWindowContainer.getTopDisplayFocusedRootTask();
        }
    }
}
