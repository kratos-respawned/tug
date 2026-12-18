package com.android.server.wm;

import lanchon.dexpatcher.annotation.DexEdit;
import lanchon.dexpatcher.annotation.DexIgnore;
import lanchon.dexpatcher.annotation.DexWrap;

@DexEdit(contentOnly = true)
class DisplayContent {
    @DexIgnore
    WindowState mCurrentFocus;

    @DexIgnore
    void assignWindowLayers(boolean setLayoutNeeded) {
        throw null;
    }

    // Android skips the layers here when focus moves and leaves them to an app transition, which a freeform task
    // raised by setFocusedTask never gets; touches follow the layers, so they kept going to the old top app.
    @DexWrap
    void layoutAndAssignWindowLayersIfNeeded() {
        assignWindowLayers(false);
        layoutAndAssignWindowLayersIfNeeded();
    }
}
