package dev.tug.apps;

import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.util.Base64;
import android.view.InputDevice;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

// Prints every launcher activity as JSON, each with its label and its icon as a base64 PNG. Run by the agent:
// CLASSPATH=/system/framework/tug-apps.jar app_process /system/bin dev.tug.apps.Apps
// With `keyboard <layout>`, sets the keyboards' layout instead, as Settings > Physical keyboard does.
public final class Apps {
    private static final int ICON_SIZE = 256;
    private static final String LAYOUTS = "com.android.inputdevices/com.android.inputdevices.InputDeviceReceiver/keyboard_layout_";

    public static void main(String[] args) throws Exception {
        if (args.length == 2 && args[0].equals("keyboard")) {
            useKeyboardLayout(LAYOUTS + args[1]);
            return;
        }
        PackageManager packages = systemContext().getPackageManager();
        Intent launcher = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        JSONArray apps = new JSONArray();
        for (ResolveInfo found : packages.queryIntentActivities(launcher, 0)) {
            apps.put(new JSONObject()
                    .put("package", found.activityInfo.packageName)
                    .put("activity", found.activityInfo.name)
                    .put("name", found.loadLabel(packages).toString())
                    .put("icon", png(found.loadIcon(packages))));
        }
        System.out.println(apps);
    }

    // A process started by app_process has no Context; an ActivityThread of its own gives it the system's, as
    // scrcpy's server does.
    private static Context systemContext() throws Exception {
        Looper.prepareMainLooper();
        Class<?> threadClass = Class.forName("android.app.ActivityThread");
        Constructor<?> constructor = threadClass.getDeclaredConstructor();
        constructor.setAccessible(true);
        Object thread = constructor.newInstance();
        Field current = threadClass.getDeclaredField("sCurrentActivityThread");
        current.setAccessible(true);
        current.set(null, thread);
        Context context = (Context) threadClass.getDeclaredMethod("getSystemContext").invoke(thread);
        // Adaptive icons read the mask from the current application's resources.
        Application application = new Application();
        Method attach = Application.class.getDeclaredMethod("attach", Context.class);
        attach.setAccessible(true);
        attach.invoke(application, context);
        Field initial = threadClass.getDeclaredField("mInitialApplication");
        initial.setAccessible(true);
        initial.set(thread, application);
        return context;
    }

    // InputManager's layout calls are hidden from the SDK.
    private static void useKeyboardLayout(String layout) throws Exception {
        Class<?> managerClass = Class.forName("android.hardware.input.InputManager");
        Class<?> identifierClass = Class.forName("android.hardware.input.InputDeviceIdentifier");
        Object manager = managerClass.getMethod("getInstance").invoke(null);
        Method add = managerClass.getMethod("addKeyboardLayoutForInputDevice", identifierClass, String.class);
        Method use = managerClass.getMethod("setCurrentKeyboardLayoutForInputDevice", identifierClass, String.class);
        for (int id : InputDevice.getDeviceIds()) {
            InputDevice device = InputDevice.getDevice(id);
            if (device == null || device.isVirtual() || device.getKeyboardType() != InputDevice.KEYBOARD_TYPE_ALPHABETIC) continue;
            Object identifier = InputDevice.class.getMethod("getIdentifier").invoke(device);
            add.invoke(manager, identifier, layout);
            use.invoke(manager, identifier, layout);
            System.out.println(device.getName() + " " + layout);
        }
    }

    private static String png(Drawable icon) {
        Bitmap bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888);
        icon.setBounds(0, 0, ICON_SIZE, ICON_SIZE);
        icon.draw(new Canvas(bitmap));
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes);
        return Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP);
    }
}
