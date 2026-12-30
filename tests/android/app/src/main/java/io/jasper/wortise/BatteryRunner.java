package io.jasper.wortise;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Bundle;
import android.util.Log;
import com.fyber.inneractive.sdk.external.BidTokenProvider;
import com.fyber.inneractive.sdk.external.InneractiveAdManager;

/** Registers the published DT Exchange receiver without Internet access. See battery.sh. */
public final class BatteryRunner extends Activity {
    @Override public void onCreate(Bundle bundle) {
        super.onCreate(bundle);
        InneractiveAdManager.initialize(this, "102960");
        BidTokenProvider.getBidderToken();
        // Registered last on another context, so the provider reads its own copy of the broadcast first.
        registerReceiver(new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) {
                try {
                    intent.getIntExtra("plugged", -1);
                } catch (IllegalArgumentException error) {
                    Log.i("WortiseRunner", "Received " + error.getMessage());
                    getWindow().getDecorView().postDelayed(
                            () -> Log.i("WortiseRunner", "PASS battery guard"), 1000);
                }
            }
        }, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        Log.i("WortiseRunner", "READY " + getApplication().getClass().getName());
    }
}
