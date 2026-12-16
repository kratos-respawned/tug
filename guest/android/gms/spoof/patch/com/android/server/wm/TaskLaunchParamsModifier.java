package com.android.server.wm;

import android.content.pm.ActivityInfo;
import android.graphics.Rect;

import lanchon.dexpatcher.annotation.DexEdit;
import lanchon.dexpatcher.annotation.DexWrap;

@DexEdit(contentOnly = true)
class TaskLaunchParamsModifier {
    // Each app's Mac window is the phone-sized display, so a new freeform task fills it, also one an app starts itself.
    @DexWrap
    private void getTaskBounds(ActivityRecord root, TaskDisplayArea displayArea, ActivityInfo.WindowLayout layout,
            int resolvedMode, boolean hasInitialBounds, Rect inOutBounds) {
        getTaskBounds(root, displayArea, layout, resolvedMode, hasInitialBounds, inOutBounds);
        int freeform = 5; // WindowConfiguration.WINDOWING_MODE_FREEFORM, hidden from the SDK
        Rect display = displayArea.getBounds();
        boolean portrait = inOutBounds.height() >= inOutBounds.width() && display.height() >= display.width();
        if (resolvedMode == freeform && !hasInitialBounds && portrait) {
            inOutBounds.set(display);
        }
    }
}
