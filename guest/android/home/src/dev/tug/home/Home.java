package dev.tug.home;

import android.app.Activity;
import android.os.Bundle;

/** Android needs a home activity to finish booting; on the Mac the Dock and Spotlight are home, so this one never shows. */
public class Home extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        setVisible(false);
    }
}
