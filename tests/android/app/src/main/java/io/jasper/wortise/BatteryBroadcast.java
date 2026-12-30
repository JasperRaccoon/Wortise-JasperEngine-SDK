package io.jasper.wortise;

import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Looper;
import android.os.Parcel;

/** Battery extras with a repeated key. As root, app_process runs main() to send them through Android. */
public final class BatteryBroadcast {
    static Intent malformed() {
        Parcel p = Parcel.obtain();
        p.writeInt(0);
        p.writeInt(0x4C444E42);  // BNDL, the wire format of a Bundle
        int start = p.dataPosition();
        p.writeInt(3);
        for (String key : new String[]{"invalid_charger", "invalid_charger", "plugged"}) {
            p.writeString(key);
            p.writeValue(key.equals("plugged") ? 2 : 0);
        }
        int end = p.dataPosition();
        p.setDataPosition(0);
        p.writeInt(end - start);
        p.setDataPosition(0);
        Bundle extras = p.readBundle();
        p.recycle();
        return new Intent(Intent.ACTION_BATTERY_CHANGED).replaceExtras(extras);
    }

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        Class<?> type = Class.forName("android.app.ActivityThread");
        Object thread = type.getMethod("systemMain").invoke(null);
        Context context = (Context)type.getMethod("getSystemContext").invoke(thread);
        context.sendBroadcast(malformed().setPackage(args[0]));
        System.out.println("sent");
        System.exit(0);
    }
}
