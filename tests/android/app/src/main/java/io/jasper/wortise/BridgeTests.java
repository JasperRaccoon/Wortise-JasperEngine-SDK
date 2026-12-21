package io.jasper.wortise;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.view.View;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import com.jaspergameengine.bridge.JasperNative;
import com.wortise.ads.AdError;
import com.wortise.ads.AdValue;
import com.wortise.ads.RevenueData;
import com.wortise.ads.natives.NativeAd;
import com.wortise.ads.rewarded.models.Reward;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.FutureTask;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONObject;

/** Isolated runner. Never initializes the network, requests an ad or grants user consent. */
public final class BridgeTests extends Activity {
    private static final String TAG = "WortiseRunner";
    private static final List<JSONObject> events = new ArrayList<>();
    private static final LinkedBlockingQueue<String> results = new LinkedBlockingQueue<>();
    private static long serial;
    private static int balance;
    private boolean started;
    static { System.loadLibrary("wortisetest"); }

    public static void complete(long id, String json, String code) {
        results.add(id == serial ? (code == null ? json : "!" + code) : "!wrong_call");
    }

    public static void event(String plugin, String channel, String json) throws Exception {
        check("Wortise".equals(plugin) && "event".equals(channel), "channel");
        events.add(new JSONObject(json));
    }

    public static void pause(int delta) { balance += delta; }

    private static void check(boolean ok, String name) {
        if (!ok) throw new AssertionError(name);
    }

    private static int count(String type) {
        int n = 0;
        for (JSONObject e : events) if (type.equals(e.optString("type"))) n++;
        return n;
    }

    private String invoke(String op, Object... fields) throws Exception {
        JSONObject args = new JSONObject(Wortise.map(fields)).put("op", op);
        JasperNative.callAsync(++serial, "Wortise", "invoke", new JSONArray().put(args).toString(), false);
        String result = results.poll(5, TimeUnit.SECONDS);
        check(result != null, "bridge timeout");
        return result;
    }

    @Override public void onCreate(Bundle bundle) {
        super.onCreate(bundle);
        JasperNative.dispatchInit(this, bundle);
    }

    @Override protected void onResume() {
        super.onResume();
        JasperNative.dispatchResume();
        if (!started) {
            started = true;
            getWindow().getDecorView().post(() -> new Thread(this::runTests).start());
        }
    }

    @Override protected void onDestroy() {
        JasperNative.dispatchDestroy(this);
        super.onDestroy();
    }

    private void runTests() {
        try {
            check(JasperNative.has("Wortise", "invoke"), "registry");
            JSONObject status = new JSONObject(invoke("status"));
            check(status.getString("platform").equals("android") && !status.getBoolean("ready")
                    && !status.getBoolean("sdkReady") && status.getBoolean("test") && !status.getBoolean("mock"), "status");
            check(invoke("initialize", "appKey", "").equals("!bad_args"), "invalid key");
            check(invoke("initialize", "appKey", "editor", "mock", true).equals("!mock_disabled"), "mock refused");
            check(invoke("getUserData").equals("!not_initialized"), "profile gate");
            check(invoke("wait").equals("!not_initialized"), "wait");
            check(invoke("requestConsent").equals("!not_initialized"), "consent gate");
            check(invoke("load", "slot", "test", "format", "native").equals("!not_initialized"), "load gate");
            check(invoke("show", "slot", "missing").equals("!unknown_slot"), "missing slot");
            check(invoke("isLoaded", "slot", "missing").equals("false"), "missing state");
            check(invoke("destroy", "slot", "missing").equals("true"), "idempotent destroy");
            check(invoke("isDestroyed", "slot", "missing").equals("true"), "released slot");
            check(invoke("requestTracking").equals("!unsupported"), "ATT");
            JSONObject privacy = new JSONObject(invoke("getConsent"));
            check(!privacy.getBoolean("finished") && !privacy.getBoolean("canRequestAds")
                    && privacy.has("privacyOptionsRequired") && privacy.has("consentStatus"), "consent state");
            FutureTask<Void> ui = new FutureTask<>(() -> {
                testSlots();
                WortiseSlot ad = slot("banner", "htmlId", "bound", "size", "mediumRectangle");
                ad.onBannerLoaded(ad.banner);
                return null;
            });
            runOnUiThread(ui);
            ui.get(15, TimeUnit.SECONDS);
            check(invoke("place", "slot", "banner", "htmlId", "old", "visible", false).equals("!unknown_slot"),
                    "stale placement rejected by bridge");
            check(invoke("destroy", "slot", "banner", "htmlId", "old").equals("true")
                    && invoke("isLoaded", "slot", "banner").equals("true"), "stale destroy ignored by bridge");
            check(invoke("place", "slot", "banner", "htmlId", "bound", "visible", true).equals("!not_initialized"),
                    "HTML placement uses the initialization gate");
            check(!new JSONObject(invoke("place", "slot", "banner", "htmlId", "bound", "visible", false))
                    .getBoolean("showing"), "hide available during cleanup");
            check(invoke("destroy", "slot", "banner", "htmlId", "bound").equals("true")
                    && invoke("isDestroyed", "slot", "banner").equals("true"), "release binding via bridge");
            Log.i(TAG, "PASS Android bridge, 5 formats, HTML placement, callbacks and cleanup");
        } catch (Throwable t) { Log.e(TAG, "FAIL bridge", t); }
    }

    private WortiseSlot slot(String format, Object... options) throws Exception {
        JSONObject q = new JSONObject(Wortise.map(options)).put("slot", format).put("format", format);
        WortiseSlot s = new WortiseSlot(q, true);
        Wortise.slots.put(s.id, s);
        s.create(this);
        return s;
    }

    private void testSlots() throws Exception {
        int listenerCount = 0;
        for (Class<?> listener : WortiseSlot.class.getInterfaces()) {
            for (java.lang.reflect.Method method : listener.getDeclaredMethods()) {
                if (!method.getName().startsWith("on") || method.isSynthetic()) continue;
                WortiseSlot.class.getDeclaredMethod(method.getName(), method.getParameterTypes());
                listenerCount++;
            }
        }
        check(listenerCount == 35, "listener coverage");
        int initial = findViewById(android.R.id.content) instanceof android.view.ViewGroup
                ? ((android.view.ViewGroup)findViewById(android.R.id.content)).getChildCount() : -1;
        try {
            slot("banner", "size", "inline", "collapsible", true);
            throw new AssertionError("collapsible accepts inline");
        } catch (Wortise.Failure e) { check("bad_args".equals(e.code), "validation"); }
        WortiseSlot b = slot("banner", "size", "adaptive", "refreshSeconds", 30, "position", "top");
        check(b.banner.getLayoutParams().width > 0, "safe area width");
        b.setRefresh(0);
        check(!b.banner.isAutoRefreshEnabled(), "refresh disabled");
        b.setRefresh(90);
        check(b.banner.getAutoRefreshTime() == 90000, "refresh milliseconds");
        b.onBannerLoaded(b.banner);
        check(b.available() && !b.destroyed() && b.show(this, false), "banner");
        View host = (View)b.banner.getParent();
        int layouts = count("layout");
        for (int inset : new int[]{17, 29}) {
            ViewCompat.dispatchApplyWindowInsets(host, new WindowInsetsCompat.Builder()
                    .setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, inset, 0, 0)).build());
            host.measure(View.MeasureSpec.makeMeasureSpec(((View)host.getParent()).getWidth(), View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
            host.layout(0, 0, host.getMeasuredWidth(), host.getMeasuredHeight());
            check(b.state().get("insetPx").equals(inset), "inset update");
        }
        check(count("layout") >= layouts + 2, "layout events on inset change");
        b.setPaused(true);
        b.setPaused(false);
        b.onBannerImpression(b.banner);
        b.hide();
        b.destroy();
        check(b.destroyed() && !b.available(), "destroyed state");
        b.onBannerLoaded(null);
        check(count("loaded") == 1 && count("hidden") == 1, "stale banner");
        check(((android.view.ViewGroup)findViewById(android.R.id.content)).getChildCount() == initial, "views released");

        WortiseSlot r = slot("rewarded");
        r.onRewardedShown(null);
        r.onRewardedShown(null);
        check(balance == 1, "pause once");
        r.onRewardedDismissed(null);
        check(balance == 0 && count("rewarded") == 0 && r.awaitingReward(), "dismissal does not reward");
        r.onRewardedCompleted(null, new Reward(2, "coin", true));
        r.onRewardedCompleted(null, new Reward(2, "coin", true));
        check(count("rewarded") == 1 && count("completed") == 1 && !r.awaitingReward(), "late duplicate reward");
        r.onRewardedRevenuePaid(null, new RevenueData(new AdValue("USD", AdValue.Precision.ESTIMATED, 0.125), "test"));
        check(events.get(events.size()-1).getJSONObject("revenue").getDouble("value") == 0.125, "revenue");
        r.destroy();
        r = slot("rewarded");
        r.onRewardedCompleted(null, new Reward(0, null, false));
        check(count("rewarded") == 1 && count("completed") == 2, "unsuccessful completion");
        r.destroy();

        WortiseSlot i = slot("interstitial");
        check(!i.state().containsKey("resumeRemainingMs"), "interstitial has no App Open guard");
        i.onInterstitialShown(null);
        i.onInterstitialFailedToShow(null, AdError.RENDER_ERROR);
        check(balance == 0 && count("failed") == 1, "show failure");
        i.destroy();
        WortiseSlot open = slot("appOpen");
        check(Boolean.FALSE.equals(open.state().get("presentationReady"))
                && Boolean.FALSE.equals(open.state().get("orientationMismatch"))
                && open.state().get("resumeRemainingMs") instanceof Long, "manual App Open state");
        check(WortiseAppOpen.aligned(this), "manual App Open window geometry");
        open.onAppOpenFailedToLoad(null, AdError.NO_FILL);
        check(open.cooldown() > 0, "cooldown");
        try {
            open.checkCooldown();
            throw new AssertionError("cooldown ignored");
        } catch (Wortise.Failure error) {
            check(error.code.equals("cooldown") && error.cooldown > 0, "cooldown delay");
        }
        open.destroy();
        WortiseSlot n = slot("native");
        NativeAd.Builder builder = new NativeAd.Builder();
        NativeAd.Builder.class.getMethod("setHeadline", String.class).invoke(builder, "Test");
        NativeAd ad = new NativeAd(builder);
        n.onNativeLoaded(ad);
        check(n.available() && "Test".equals(n.assets().get("headline")), "native metadata");
        check(n.show(this, false), "native render");
        n.hide();
        n.destroy();
        check(Wortise.slots.isEmpty() && balance == 0 && count("destroyed") == 6, "cleanup");
        for (String size : new String[]{"banner", "mediumRectangle", "height50", "height90", "height250", "height280",
                "inline", "custom", "matchView", "largeBanner"}) {
            WortiseSlot extra = slot("banner", "position", "bottomRight", "size", size, "width", 320, "height", 100);
            extra.destroy();
        }
        WortiseSlot manager = slot("appOpen", "managed", true);
        check(!manager.state().containsKey("presentationReady")
                && !manager.state().containsKey("resumeRemainingMs")
                && !manager.state().containsKey("orientationMismatch"), "managed App Open is provider controlled");
        manager.destroy();
        manager = slot("appOpen", "managed", true);
        check(!manager.destroyed(), "manager recreated after consent");
        manager.destroy();
        check(Wortise.slots.isEmpty() && ((android.view.ViewGroup)findViewById(android.R.id.content))
                .getChildCount() == initial, "extra formats released");
        checkHtml();
        checkCallbacks();
    }

    private void checkHtml() throws Exception {
        android.view.ViewGroup root = findViewById(android.R.id.content);
        int initial = root.getChildCount();
        int sw = root.getWidth(), sh = root.getHeight();
        float density = getResources().getDisplayMetrics().density;
        int w = Math.round(300 * density), h = Math.round(250 * density);
        int x = (sw - w) / 2, y = (sh - h) / 2;
        JSONObject box = new JSONObject(Wortise.map("visible", true, "htmlId", "a",
                "xPx", x, "yPx", y, "widthPx", w, "heightPx", h, "screenWidthPx", sw, "screenHeightPx", sh));
        try {
            slot("interstitial", "htmlId", "a");
            throw new AssertionError("HTML accepts fullscreen");
        } catch (Wortise.Failure e) { check("bad_args".equals(e.code), "HTML validation"); }
        WortiseSlot ad = slot("banner", "size", "mediumRectangle", "htmlId", "a");
        ad.onBannerLoaded(ad.banner);
        View host = (View)ad.banner.getParent();
        check(host.getVisibility() == View.INVISIBLE, "HTML starts hidden");
        try {
            ad.show(this, false);
            throw new AssertionError("HTML visible without geometry");
        } catch (Wortise.Failure e) { check("unsupported".equals(e.code), "manual show blocked"); }
        int shown = count("shown");
        check(ad.place(this, box).get("showing").equals(true), "HTML banner");
        check(host.getVisibility() == View.VISIBLE && host.getX() == x && host.getY() == y
                && host.getWidth() == w && host.getHeight() == h, "exact HTML bounds");
        for (int i = 1; i <= 30; i++) ad.place(this, box.put("yPx", y - i));
        check(count("shown") == shown + 1 && host.getY() == y - 30 && ad.available(), "scroll without reloading");
        check(host.getLeft() == x && host.getTop() == y - 30 && host.getMatrix().isIdentity(),
                "banner layout follows scroll, not just its drawing transform");
        check(ad.state().get("yPx").equals(y-30) && ad.state().get("position").equals("html"), "HTML state");
        check(ad.place(this, box.put("widthPx", w - 1)).get("placement").equals("too_small")
                && host.getVisibility() == View.INVISIBLE, "never shrink creative");
        check(ad.place(this, box.put("widthPx", w).put("screenHeightPx", sh+5))
                .get("placement").equals("viewport"), "rotation race");
        box.put("screenHeightPx", sh);
        ViewCompat.dispatchApplyWindowInsets(host, new WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, y, 0, 0)).build());
        check(ad.place(this, box).get("placement").equals("unsafe"), "insets enforced");
        check(ad.place(this, box.put("yPx", y)).get("showing").equals(true), "safe again");
        try {
            ad.place(this, box.put("htmlId", "old").put("visible", false));
            throw new AssertionError("stale placement accepted");
        } catch (Wortise.Failure e) { check("unknown_slot".equals(e.code), "stale placement rejected"); }
        check(host.getVisibility() == View.VISIBLE, "stale command cannot hide current slot");
        WortiseSlot card = slot("native", "htmlId", "b");
        NativeAd.Builder builder = new NativeAd.Builder();
        NativeAd.Builder.class.getMethod("setHeadline", String.class).invoke(builder, "Local fixture");
        card.onNativeLoaded(new NativeAd(builder));
        JSONObject area = new JSONObject(Wortise.map("visible", true, "htmlId", "b", "xPx", x, "yPx", sh/4,
                "widthPx", w, "heightPx", sh/2, "screenWidthPx", sw, "screenHeightPx", sh));
        check(card.place(this, area.put("heightPx", 0)).get("placement").equals("too_small"),
                "zero-height probe stays hidden");
        View cardHost = root.getChildAt(initial+1);
        check(cardHost.getVisibility() == View.INVISIBLE && cardHost.getLayoutParams().width == w,
                "hidden Native keeps the document width");
        check(card.place(this, area.put("heightPx", sh/2)).get("placement").equals("overlap"), "avoid overlay overlap");
        ad.place(this, box.put("htmlId", "a"));
        check(card.place(this, area).get("showing").equals(true), "HTML Native rendered");
        int height = (int)card.state().get("heightPx");
        View cardView = ((android.view.ViewGroup)cardHost).getChildAt(0);
        // The text-only fixture has no media. The SDK may remove the media container.
        check(height > 0 && height == cardView.getHeight() && cardView.getWidth() == w
                && card.state().get("widthPx").equals(w), "intrinsic native size " + height
                + " " + cardView.getWidth() + "x" + cardView.getHeight() + " expected width " + w);
        check(card.place(this, area.put("heightPx", height-1)).get("placement").equals("too_small"), "short card");
        java.util.Map<String,Object> exact = card.place(this, area.put("heightPx", height));
        check(exact.get("showing").equals(true), "exact card " + exact.get("placement"));
        check(cardHost.getTop() == sh/4 && cardHost.getMatrix().isIdentity(), "native layout follows document");
        check(card.place(this, area.put("widthPx", w-12).put("heightPx", sh/2)).get("showing").equals(true)
                && card.state().get("widthPx").equals(w-12), "resize without re-render");
        card.destroy();
        ad.destroy();
        check(root.getChildCount() == initial && Wortise.slots.isEmpty(), "HTML cleanup");
    }

    // Invoke the public listener methods with local values. No clicks or requests go to an ad.
    private void checkCallbacks() throws Exception {
        int seen = 0;
        for (Class<?> listener : WortiseSlot.class.getInterfaces()) {
            String format = listener.getDeclaringClass().getSimpleName().replaceFirst("Ad(Loader)?$", "");
            for (java.lang.reflect.Method method : listener.getDeclaredMethods()) {
                if (!method.getName().startsWith("on") || method.isSynthetic()) continue;
                WortiseSlot s = slot(Character.toLowerCase(format.charAt(0)) + format.substring(1));
                String name = method.getName().substring(2 + format.length());
                String expected = (String)Wortise.map("Clicked", "clicked", "Impression", "impression",
                        "Loaded", "loaded", "Dismissed", "dismissed", "Shown", "shown",
                        "FailedToShow", "failed", "FailedToLoad", "failed",
                        "Completed", "rewarded", "RevenuePaid", "revenue").get(name);
                Object[] values = new Object[method.getParameterCount()];
                for (int p = 0; p < values.length; p++) {
                    Class<?> type = method.getParameterTypes()[p];
                    if (type == AdError.class) values[p] = AdError.NO_FILL;
                    if (type == RevenueData.class)
                        values[p] = new RevenueData(new AdValue("EUR", AdValue.Precision.PRECISE, 0.25), "test");
                    if (type == Reward.class) values[p] = new Reward(1, "token", true);
                    if (type == NativeAd.class) values[p] = new NativeAd(new NativeAd.Builder());
                }
                int before = events.size();
                method.invoke(s, values);
                JSONObject event = events.get(events.size() - 1);
                check(events.size() > before && expected.equals(event.optString("type"))
                        && s.id.equals(event.optString("slot")) && s.format.equals(event.optString("format")), name);
                if (expected.equals("failed"))
                    check(event.getString("phase").equals(name.endsWith("Load") ? "load" : "show"), name);
                if (expected.equals("revenue"))
                    check("precise".equals(event.getJSONObject("revenue").getString("precision")), name);
                s.destroy();
                for (Object value : values) {
                    if (value instanceof NativeAd && !name.equals("Loaded")) ((NativeAd)value).destroy();
                }
                seen++;
            }
        }
        check(seen == 35 && balance == 0 && Wortise.slots.isEmpty(), "callback coverage");
    }
}
