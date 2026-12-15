package io.jasper.wortise;

import android.graphics.Rect;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import com.wortise.ads.banner.BannerAd;
import org.json.JSONObject;

import static io.jasper.wortise.Wortise.number;
import static io.jasper.wortise.Wortise.require;

/** The game surface and the HTML overlay share the activity content's top-left origin. */
final class WortiseHtml {
    final Rect frame = new Rect();
    private final FrameLayout root, host;
    private final View.OnLayoutChangeListener resized;
    private Insets insets;

    WortiseHtml(FrameLayout root, FrameLayout host, Runnable invalidate) {
        this.root = root;
        this.host = host;
        insets = safeInsets(ViewCompat.getRootWindowInsets(root));
        resized = (v, l, t, r, b, pl, pt, pr, pb) -> {
            if (r-l != pr-pl || b-t != pb-pt) invalidate.run();
        };
        root.addOnLayoutChangeListener(resized);
        ViewCompat.setOnApplyWindowInsetsListener(host, (v, value) -> {
            Insets next = safeInsets(value);
            if (!next.equals(insets)) {
                insets = next;
                invalidate.run();
            }
            return value;
        });
        root.addView(host, new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.LEFT));
        ViewCompat.requestApplyInsets(host);
    }

    private static Insets safeInsets(WindowInsetsCompat value) {
        return value == null ? Insets.NONE : value.getInsets(WindowInsetsCompat.Type.systemBars()
                | WindowInsetsCompat.Type.displayCutout() | WindowInsetsCompat.Type.ime());
    }

    int safeWidth() { return root.getWidth() - insets.left - insets.right; }

    void detach() {
        root.removeOnLayoutChangeListener(resized);
        ViewCompat.setOnApplyWindowInsetsListener(host, null);
    }

    String move(JSONObject q, BannerAd banner, int minimumCardWidth) {
        int sw = number(q, "screenWidthPx", -1, 1, 65535), sh = number(q, "screenHeightPx", -1, 1, 65535);
        int x = number(q, "xPx", -1, 0, sw), y = number(q, "yPx", -1, 0, sh);
        int width = number(q, "widthPx", -1, 1, sw), height = number(q, "heightPx", -1, 0, sh);
        require(x >= 0 && y >= 0 && width > 0 && height >= 0 && x + width <= sw && y + height <= sh,
                "bad_args", "Expected an HTML box inside the game surface");
        // Never apply a packet from before a resize or rotation to a different viewport.
        if (sw != root.getWidth() || sh != root.getHeight()) { frame.setEmpty(); return "viewport"; }
        if (banner == null && width < minimumCardWidth) { frame.setEmpty(); return "too_small"; }

        View content = host.getChildAt(0);
        int w = banner == null ? width : banner.getLayoutParams().width;
        require(w > 0, "not_ready", "Waiting for banner size");
        if (w != host.getWidth() || host.isLayoutRequested() || host.getHeight() == 0) {
            // Measure intrinsic height, never squeeze a card or a creative into a short div.
            host.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
            int h = host.getMeasuredHeight();
            require(h > 0, "not_ready", "Waiting for ad layout");
            FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)host.getLayoutParams();
            if (lp.width != w || lp.height != h) {
                lp.width = w;
                lp.height = h;
                host.setLayoutParams(lp);
            }
            host.layout(0, 0, w, h);
        }
        int h = host.getHeight();
        int left = x + (width - w) / 2, top = y + (height - h) / 2;
        frame.set(left, top, left + w, top + h);
        if (width < w || height < h || content.getWidth() > w || content.getHeight() > h) return "too_small";
        if (left < insets.left || top < insets.top || frame.right > sw - insets.right
                || frame.bottom > sh - insets.bottom) return "unsafe";
        // Translation changes both painting and hit testing without a new layout pass on scroll.
        host.setTranslationX(left);
        host.setTranslationY(top);
        return "visible";
    }
}
