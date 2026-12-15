package io.jasper.wortise;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.view.View;
import android.widget.FrameLayout;
import com.wortise.ads.banner.BannerAd;
import org.json.JSONObject;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.annotation.GraphicsMode;

import static org.junit.Assert.*;

/** Reproduce the 37 px movement without a device, provider request or ad image. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = 34)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
public class HtmlScrollTest {
    private static final int SW = 1326, SH = 612;
    private final Context context = RuntimeEnvironment.getApplication();
    private final FrameLayout root = new FrameLayout(context);
    private final FrameLayout host = new FrameLayout(context);
    private final Bitmap pixels = Bitmap.createBitmap(SW, SH, Bitmap.Config.ARGB_8888);

    private void traverse() {
        root.measure(View.MeasureSpec.makeMeasureSpec(SW, View.MeasureSpec.EXACTLY),
                     View.MeasureSpec.makeMeasureSpec(SH, View.MeasureSpec.EXACTLY));
        root.layout(0, 0, SW, SH);
        root.draw(new Canvas(pixels));
    }

    private void at(int x, int y, int w, int h) {
        // getX()/getY() alone also pass when a transform hides stale layout coordinates.
        assertEquals(x, host.getLeft());
        assertEquals(y, host.getTop());
        assertEquals(x + w, host.getRight());
        assertEquals(y + h, host.getBottom());
        assertTrue(host.getMatrix().isIdentity());
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)host.getLayoutParams();
        assertEquals(x, lp.leftMargin + root.getPaddingLeft());
        assertEquals(y, lp.topMargin + root.getPaddingTop());
    }

    private void exercise(boolean banner, int x, int w, int h) throws Exception {
        root.setPadding(3, 5, 0, 0);
        root.setBackgroundColor(Color.BLACK);
        host.setVisibility(View.INVISIBLE);
        BannerAd ad = banner ? new BannerAd(context) : null;
        FrameLayout content = banner ? ad : new FrameLayout(context);
        View placeholder = new View(context);
        placeholder.setBackgroundColor(Color.CYAN);
        content.addView(placeholder, new FrameLayout.LayoutParams(-1, h));
        host.addView(content, new FrameLayout.LayoutParams(banner ? w : -1, -2));
        WortiseHtml html = new WortiseHtml(root, host, () -> {});
        traverse();
        JSONObject q = new JSONObject(Wortise.map("xPx", 0, "yPx", 0, "widthPx", w, "heightPx", 0,
                "screenWidthPx", SW, "screenHeightPx", SH));
        assertEquals("too_small", html.move(q, ad, 136));
        assertEquals(h, html.frame.height());
        assertEquals(View.INVISIBLE, host.getVisibility());
        // The native probe and the first visible placement are separate
        // messages. Re-run parent layout in between as Android does on device.
        root.requestLayout();
        host.requestLayout();
        traverse();
        assertEquals("hidden host width", w, host.getWidth());
        assertEquals("hidden content width", w, content.getWidth());
        assertEquals("hidden host height", h, host.getHeight());
        assertEquals("hidden content height", h, content.getHeight());
        q.put("heightPx", h);
        for (int[] pos : new int[][]{{x, 57}, {x, 20}, {x, 57}, {x - 37, 57}, {x, 20}, {x, 57}}) {
            int left = pos[0], top = pos[1];
            assertEquals("visible", html.move(q.put("xPx", left).put("yPx", top), ad, 136));
            at(left, top, w, h);
            host.setVisibility(View.VISIBLE);
            traverse();
            at(left, top, w, h);
            // Sample both exposed edges and the pixels just outside the new box.
            for (int dx : new int[]{0, 36, w - 37, w - 1}) {
                for (int dy : new int[]{0, 36, h - 37, h - 1})
                    assertEquals(Color.CYAN, pixels.getPixel(left + dx, top + dy));
                assertEquals(Color.BLACK, pixels.getPixel(left + dx, top - 1));
                assertEquals(Color.BLACK, pixels.getPixel(left + dx, top + h));
            }
            if (top == 20) {
                host.setVisibility(View.INVISIBLE);
                traverse();
                assertEquals(Color.BLACK, pixels.getPixel(left, top));
            }
        }
        html.detach();
        root.removeView(host);
        if (ad != null) ad.destroy();
    }

    @Test public void mediumRectangle() throws Exception { exercise(true, 433, 455, 379); }
    @Test public void nativeCard() throws Exception { exercise(false, 363, 601, 409); }
}
