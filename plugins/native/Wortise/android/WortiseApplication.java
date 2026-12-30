package io.jasper.wortise;

import android.app.Application;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;
import android.util.Log;
import java.util.IdentityHashMap;
import java.util.Map;

/**
 * Guards DT Exchange (com.fyber:marketplace-sdk, through Wortise) against a battery broadcast
 * whose extras Android cannot read, e.g. "Duplicate key in ArrayMap". The provider registers its
 * receiver on the Application and reads the extras without a catch, which ends the process.
 * Readable broadcasts, other receivers and errors thrown by the provider keep their behavior.
 * Install with --application-base when the game has its own Application class.
 */
public final class WortiseApplication extends Application {
    private static final String DT_EXCHANGE = "com.fyber.inneractive.sdk.";
    private final Map<BroadcastReceiver, BroadcastReceiver> guards = new IdentityHashMap<>();

    @Override
    public Intent registerReceiver(BroadcastReceiver receiver, IntentFilter filter) {
        if (receiver == null || filter == null || !filter.hasAction(Intent.ACTION_BATTERY_CHANGED)
                || !receiver.getClass().getName().startsWith(DT_EXCHANGE))
            return super.registerReceiver(receiver, filter);
        BroadcastReceiver guard;
        synchronized (guards) {
            guard = guards.get(receiver);
            if (guard == null) guards.put(receiver, guard = new BatteryGuard(receiver));
        }
        return super.registerReceiver(guard, filter);
    }

    @Override
    public void unregisterReceiver(BroadcastReceiver receiver) {
        BroadcastReceiver guard;
        synchronized (guards) { guard = guards.remove(receiver); }
        if (guard == null) {
            super.unregisterReceiver(receiver);
            return;
        }
        super.unregisterReceiver(guard);
        try {
            // The provider registers the same object for other actions, without a guard.
            super.unregisterReceiver(receiver);
        } catch (IllegalArgumentException batteryOnly) {
            // It had no other registration.
        }
    }

    private static final class BatteryGuard extends BroadcastReceiver {
        private final BroadcastReceiver target;
        BatteryGuard(BroadcastReceiver target) { this.target = target; }

        @Override
        public void onReceive(Context context, Intent intent) {
            if (readable(intent)) target.onReceive(context, intent);
        }
    }

    /** Android keeps the entries it parsed when validation fails, so a second read normally works. */
    private static boolean readable(Intent intent) {
        for (int attempt = 0; attempt < 2; ++attempt) {
            try {
                intent.hasExtra(BatteryManager.EXTRA_PLUGGED);
                return true;
            } catch (RuntimeException unreadable) {
                Log.w("Wortise", "Unreadable battery broadcast");
            }
        }
        return false;
    }
}
