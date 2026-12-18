package com.android.server.pm;

import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningDetails;
import android.content.pm.SigningInfo;
import android.os.Bundle;
import android.util.Log;

import com.android.server.pm.parsing.pkg.AndroidPackage;
import com.android.server.pm.pkg.PackageStateInternal;

import lanchon.dexpatcher.annotation.DexEdit;
import lanchon.dexpatcher.annotation.DexIgnore;
import lanchon.dexpatcher.annotation.DexWrap;

@DexEdit(contentOnly = true)
public class ComputerEngine {
    @DexIgnore
    public int checkUidPermission(String permission, int uid) {
        throw null;
    }

    @DexWrap
    public final PackageInfo generatePackageInfo(PackageStateInternal state, long flags, int userId) {
        PackageInfo info = generatePackageInfo(state, flags, userId);
        if (info == null || (flags & (PackageManager.GET_SIGNATURES | PackageManager.GET_SIGNING_CERTIFICATES)) == 0) {
            return info;
        }
        AndroidPackage pkg = state.getPkg();
        Bundle metaData = pkg == null ? null : pkg.getMetaData();
        String fakeSignature = metaData == null ? null : metaData.getString("fake-signature");
        if (fakeSignature == null) {
            return info;
        }
        // UserHandle.getUid is hidden: each Android user owns a range of 100000 uids.
        int uid = userId * 100000 + state.getAppId() % 100000;
        if (checkUidPermission("android.permission.FAKE_PACKAGE_SIGNATURE", uid) != PackageManager.PERMISSION_GRANTED) {
            return info;
        }
        try {
            Signature[] signatures = { new Signature(fakeSignature) };
            info.signatures = signatures;
            info.signingInfo = new SigningInfo(new SigningDetails(signatures, SigningDetails.SignatureSchemeVersion.SIGNING_BLOCK_V3));
        } catch (RuntimeException e) {
            // A bad fake-signature value must never take system_server down.
            Log.w("FakeSignature", info.packageName, e);
        }
        return info;
    }
}
