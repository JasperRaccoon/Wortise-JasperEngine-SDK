package io.jasper.wortise;

import android.app.Activity;
import android.content.res.Configuration;
import android.hardware.display.DisplayManager;
import android.os.SystemClock;
import android.view.Display;
import android.view.View;

/** UI-thread checks for a manual App Open. Never retains an Activity or queues a show. */
final class WortiseAppOpen {
    // During fixed rotation even a focused landscape activity can still launch the
    // next activity on a portrait display. Measure once from resume, never from show.
    private static final long SETTLE_MS = 500;
    private static long readyAt;
    private int loadOrientation;

    static void onResume() {
        readyAt = SystemClock.uptimeMillis() + SETTLE_MS;
    }

    static long resumeRemainingMs() {
        return Math.max(0, readyAt - SystemClock.uptimeMillis());
    }

    private static int orientation(Activity a) {
        return a == null ? Configuration.ORIENTATION_UNDEFINED : a.getResources().getConfiguration().orientation;
    }

    void onLoad(Activity a) {
        loadOrientation = orientation(a);
    }

    boolean orientationMismatch(Activity a) {
        int current = orientation(a);
        return current != Configuration.ORIENTATION_UNDEFINED && current != loadOrientation;
    }

    static boolean aligned(Activity a) {
        if (a == null || a.isFinishing() || a.isDestroyed() || a.getWindow() == null) return false;
        View decor = a.getWindow().peekDecorView();
        if (decor == null || !decor.isAttachedToWindow() || !decor.isLaidOut()) return false;
        int w = decor.getWidth(), h = decor.getHeight();
        if (w <= 0 || h <= 0 || w == h) return false;
        int expected = w > h ? Configuration.ORIENTATION_LANDSCAPE : Configuration.ORIENTATION_PORTRAIT;
        if (orientation(a) != expected) return false;
        Display display = decor.getDisplay();
        if (display == null) return false;
        // A split-screen game or a game on another display has its own bounds.
        if (a.isInMultiWindowMode() || display.getDisplayId() != Display.DEFAULT_DISPLAY) return true;
        if (a.getApplicationContext().getResources().getConfiguration().orientation != expected) return false;
        DisplayManager manager = a.getApplicationContext().getSystemService(DisplayManager.class);
        Display system = manager == null ? null : manager.getDisplay(display.getDisplayId());
        return system != null && system.getRotation() == display.getRotation();
    }

    static boolean windowReady(Activity a) {
        return resumeRemainingMs() == 0 && aligned(a) && a.hasWindowFocus()
                && a.getWindow().peekDecorView().isShown();
    }
}
