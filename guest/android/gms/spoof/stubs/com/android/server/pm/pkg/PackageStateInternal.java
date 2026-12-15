package com.android.server.pm.pkg;

import com.android.server.pm.parsing.pkg.AndroidPackage;

public interface PackageStateInternal {
    AndroidPackage getPkg();
    int getAppId();
}
