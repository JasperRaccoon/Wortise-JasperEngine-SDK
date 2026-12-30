package com.fyber.inneractive.sdk;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Same package and read as the provider's receiver. */
public final class BatteryProbe extends BroadcastReceiver {
    public int calls, plugged;
    public boolean fail;

    @Override public void onReceive(Context context, Intent intent) {
        plugged = intent.getIntExtra("plugged", -1);
        calls++;
        if (fail) throw new IllegalArgumentException("provider error");
    }
}
