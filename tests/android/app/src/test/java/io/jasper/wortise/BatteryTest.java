package io.jasper.wortise;

import android.app.Application;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Looper;
import com.fyber.inneractive.sdk.BatteryProbe;
import com.fyber.inneractive.sdk.external.BidTokenProvider;
import com.fyber.inneractive.sdk.external.InneractiveAdManager;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowApplication;
import static org.junit.Assert.*;
import static org.robolectric.Shadows.shadowOf;

/** Battery extras with a repeated key, as in the production crash. No ad request. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = {24, 34, 36}, application = WortiseApplication.class)
public class BatteryTest {
    private static final IntentFilter BATTERY = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
    private static final String DUPLICATE = "Duplicate key in ArrayMap: invalid_charger";
    private final Application app = RuntimeEnvironment.getApplication();

    private static Intent valid(int plugged) {
        return new Intent(Intent.ACTION_BATTERY_CHANGED).putExtra("plugged", plugged);
    }

    private void send(Intent intent) {
        app.sendBroadcast(intent);
        shadowOf(Looper.getMainLooper()).idle();
    }

    private void crashes(Intent intent, String message) {
        try {
            send(intent);
        } catch (RuntimeException error) {
            Throwable cause = error;
            while (cause.getCause() != null) cause = cause.getCause();
            assertEquals(message, cause.getMessage());
            return;
        }
        fail("Expected a crash");
    }

    private BroadcastReceiver registeredFor(String action) {
        for (ShadowApplication.Wrapper w : shadowOf(app).getRegisteredReceivers())
            if (w.intentFilter.hasAction(action)) return w.broadcastReceiver;
        throw new AssertionError(action);
    }

    @Test public void fixtureMatchesProduction() {
        Intent intent = BatteryBroadcast.malformed();
        try {
            intent.getIntExtra("plugged", -1);
            fail();
        } catch (IllegalArgumentException error) {
            assertEquals(DUPLICATE, error.getMessage());
        }
        assertEquals("Android keeps the parsed entries", 2, intent.getIntExtra("plugged", -1));
    }

    @Test public void unguardedReceiverCrashes() {
        app.getBaseContext().registerReceiver(new BatteryProbe(), BATTERY);
        crashes(BatteryBroadcast.malformed(), DUPLICATE);
    }

    @Test public void repeatedKeyReachesTheProvider() {
        BatteryProbe probe = new BatteryProbe();
        app.registerReceiver(probe, BATTERY);
        send(BatteryBroadcast.malformed());
        assertEquals(1, probe.calls);
        assertEquals(2, probe.plugged);
    }

    @Test public void unreadableExtrasAreDropped() {
        BatteryProbe probe = new BatteryProbe();
        app.registerReceiver(probe, BATTERY);
        registeredFor(Intent.ACTION_BATTERY_CHANGED).onReceive(app,
                new Intent(Intent.ACTION_BATTERY_CHANGED) {
                    @Override public boolean hasExtra(String name) { throw new IllegalArgumentException("unreadable"); }
                });
        assertEquals(0, probe.calls);
        send(valid(1));
        assertEquals(1, probe.calls);
    }

    @Test public void validBroadcastsAndProviderErrorsPass() {
        BatteryProbe probe = new BatteryProbe();
        app.registerReceiver(probe, BATTERY);
        send(valid(1));
        assertEquals(1, probe.plugged);
        probe.fail = true;
        crashes(valid(1), "provider error");
    }

    @Test public void otherReceiversKeepTheirBehavior() {
        BroadcastReceiver game = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) { intent.getIntExtra("plugged", -1); }
        };
        app.registerReceiver(game, BATTERY);
        assertSame(game, registeredFor(Intent.ACTION_BATTERY_CHANGED));
        BatteryProbe probe = new BatteryProbe();
        app.registerReceiver(probe, new IntentFilter("other"));
        assertSame(probe, registeredFor("other"));
        crashes(BatteryBroadcast.malformed(), DUPLICATE);
    }

    @Test public void unregisterRemovesEveryRegistration() {
        BatteryProbe probe = new BatteryProbe();
        app.registerReceiver(probe, new IntentFilter("other"));
        app.registerReceiver(probe, BATTERY);
        app.registerReceiver(probe, BATTERY);
        app.unregisterReceiver(probe);
        send(valid(1));
        send(new Intent("other"));
        assertEquals(0, probe.calls);
        app.registerReceiver(probe, BATTERY);
        app.unregisterReceiver(probe);
        try {
            app.unregisterReceiver(probe);
            fail();
        } catch (IllegalArgumentException expected) { }
    }

    /** The published provider, up to its first bid token. Fails if an update registers another way. */
    @Test public void realProviderIsGuarded() {
        InneractiveAdManager.initialize(app, "102960");
        BidTokenProvider.getBidderToken();
        BroadcastReceiver guard = registeredFor(Intent.ACTION_BATTERY_CHANGED);
        BroadcastReceiver provider = registeredFor(Intent.ACTION_AIRPLANE_MODE_CHANGED);
        assertNotSame(provider, guard);
        assertTrue(provider.getClass().getName().startsWith("com.fyber.inneractive.sdk."));
        send(BatteryBroadcast.malformed());
        InneractiveAdManager.destroy();
        for (ShadowApplication.Wrapper w : shadowOf(app).getRegisteredReceivers())
            assertTrue(w.broadcastReceiver != guard && w.broadcastReceiver != provider);
        // Without the guard the same receiver ends the process.
        app.getBaseContext().registerReceiver(provider, BATTERY);
        crashes(BatteryBroadcast.malformed(), DUPLICATE);
    }
}
