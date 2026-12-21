package io.jasper.wortise;

import android.app.Activity;
import android.graphics.Rect;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import com.jaspergameengine.bridge.JasperNative;
import com.jaspergameengine.nativeplugins.np_wortise.R;
import com.wortise.ads.AdError;
import com.wortise.ads.AdSize;
import com.wortise.ads.AdValue;
import com.wortise.ads.CollapsiblePosition;
import com.wortise.ads.RequestParameters;
import com.wortise.ads.RevenueData;
import com.wortise.ads.appopen.AppOpenAd;
import com.wortise.ads.appopen.AppOpenManager;
import com.wortise.ads.banner.BannerAd;
import com.wortise.ads.fullscreen.FullscreenAd;
import com.wortise.ads.interstitial.InterstitialAd;
import com.wortise.ads.natives.NativeAd;
import com.wortise.ads.natives.NativeAdLoader;
import com.wortise.ads.natives.NativeAdView;
import com.wortise.ads.natives.NativeAdViewBinder;
import com.wortise.ads.rewarded.RewardedAd;
import com.wortise.ads.rewarded.models.Reward;
import java.util.Arrays;
import java.util.Locale;
import java.util.Map;
import org.json.JSONObject;
import static io.jasper.wortise.Wortise.*;

/** One lifecycle per placement. An event from a replaced SDK object cannot affect its successor. */
final class WortiseSlot implements AppOpenAd.Listener, InterstitialAd.Listener, RewardedAd.Listener,
        BannerAd.Listener, NativeAdLoader.Listener {
    final String id, format, unit, position, size, agent, htmlId;
    final boolean managed, autoReload, collapsible;
    final int refresh, width, maxHeight, margin;
    boolean loading;
    BannerAd banner;
    private AppOpenManager manager;
    private final WortiseAppOpen manualOpen;
    private FullscreenAd<?> fullscreen;
    private NativeAdLoader loader;
    private NativeAd nativeAd;
    private NativeAdView card;
    private FrameLayout host;
    private WortiseHtml html;
    private String placement = "hidden";
    private final Rect lastFrame = new Rect();
    private int lastInset = -1;
    private boolean loaded, visible, paused, shown, requested, completed, closed, enginePaused;
    private final Runnable loadTimeout = () -> {
        if (live() && loading) fail("load", "TIMEOUT", "No load callback within 90 seconds");
    };
    private final Runnable showTimeout = () -> {
        if (live() && requested && !shown && !isShowing())
            fail("show", "TIMEOUT", "No presentation callback");
    };

    WortiseSlot(JSONObject q, boolean testing) {
        require(!q.has("mockOutcome"), "mock_disabled", "Mock outcomes are editor only");
        id = string(q, "slot", null);
        format = string(q, "format", null);
        require(Arrays.asList("appOpen", "interstitial", "rewarded", "banner", "native").contains(format),
                "bad_args", "Unknown format");
        String demo = "test-" + (format.equals("appOpen") ? "app-open" : format);
        unit = string(q, "adUnitId", testing ? demo : null);
        require(!unit.startsWith("test-") || (testing && unit.equals(demo)), "bad_args", "Mismatched test unit or mode");
        position = string(q, "position", "bottom");
        require(Arrays.asList("topLeft", "top", "topRight", "center", "bottomLeft", "bottom", "bottomRight")
                .contains(position), "bad_args", "Invalid position");
        size = string(q, "size", "adaptive");
        require(Arrays.asList("adaptive", "inline", "banner", "largeBanner", "mediumRectangle",
                "leaderboard", "height50", "height90", "height250", "height280", "custom", "matchView").contains(size),
                "bad_args", "Invalid banner size");
        managed = flag(q, "managed", false);
        manualOpen = !managed && format.equals("appOpen") ? new WortiseAppOpen() : null;
        autoReload = flag(q, "autoReload", managed);
        require(format.equals("appOpen") || !(managed || autoReload), "bad_args", "App Open option");
        collapsible = flag(q, "collapsible", false);
        htmlId = q.has("htmlId") ? string(q, "htmlId", null) : null;
        require(htmlId == null || ((format.equals("banner") || format.equals("native"))
                && !collapsible && !q.has("margin") && !q.has("position")), "bad_args",
                "HTML requires a banner or native view without position, margin or collapsible");
        require(!collapsible || (format.equals("banner") && size.equals("adaptive") && !position.equals("center")),
                "bad_args", "Collapsible requires anchored adaptive banner");
        refresh = number(q, "refreshSeconds", -1, 0, 120);
        require(refresh <= 0 || refresh >= 30, "bad_args", "Refresh must be 0 or 30 to 120 seconds");
        width = number(q, "width", 0, 1, 4096);
        maxHeight = number(q, "height", 0, 1, 4096);
        require(!(size.equals("custom") || size.equals("matchView")) || (width > 0 && maxHeight > 0),
                "bad_args", "Provide width and height");
        margin = number(q, "margin", 0, 0, 4096);
        agent = string(q, "agent", "");
    }

    boolean same(WortiseSlot other) {
        return htmlId == null && other.htmlId == null
                && unit.equals(other.unit) && format.equals(other.format) && position.equals(other.position)
                && size.equals(other.size) && agent.equals(other.agent) && managed == other.managed
                && autoReload == other.autoReload && collapsible == other.collapsible && refresh == other.refresh
                && width == other.width && maxHeight == other.maxHeight && margin == other.margin;
    }

    private boolean live() { return slots.get(id) == this; }
    boolean consumed() { return closed && !autoReload; }
    boolean awaitingReward() { return consumed() && format.equals("rewarded") && !completed; }
    boolean destroyed() {
        if (!live()) return true;
        if (manager != null) return manager.isDestroyed();
        if (fullscreen != null) return fullscreen.isDestroyed();
        if (loader != null) return loader.isDestroyed();
        return banner != null && banner.isDestroyed();
    }
    boolean available() {
        if (requested || shown || consumed() || destroyed()) return false;
        if (manager != null) return manager.isAvailable();
        if (fullscreen != null) return fullscreen.isAvailable();
        return loaded;
    }
    private boolean isShowing() {
        return manager != null ? manager.isShowing() : fullscreen != null && fullscreen.isShowing();
    }
    long cooldown() {
        long sdk = fullscreen != null ? fullscreen.getCooldownRemainingMs()
                : loader != null ? loader.getCooldownRemainingMs() : 0;
        return Math.max(sdk, remaining(unit));
    }

    void create(Activity activity) {
        switch (format) {
            case "appOpen":
                if (managed) {
                    manager = AppOpenManager.getInstance(activity.getApplication(), unit);
                    manager.setAutoReload(autoReload);
                    manager.setListener(this);
                } else {
                    AppOpenAd ad = new AppOpenAd(activity, unit);
                    ad.setAutoReload(autoReload);
                    ad.setListener(this);
                    fullscreen = ad;
                }
                break;
            case "interstitial":
                InterstitialAd interstitial = new InterstitialAd(activity.getApplicationContext(), unit);
                interstitial.setListener(this);
                fullscreen = interstitial;
                break;
            case "rewarded":
                RewardedAd reward = new RewardedAd(activity.getApplicationContext(), unit);
                reward.setListener(this);
                fullscreen = reward;
                break;
            case "banner":
                banner = new BannerAd(activity);
                banner.setListener(this);
                banner.setAdUnitId(unit);
                if (refresh >= 0) setRefresh(refresh);
                attach(activity, banner);
                int maxWidth = (int)Math.floor((html != null ? html.safeWidth() :
                        ((View)host.getParent()).getWidth() - host.getPaddingLeft() - host.getPaddingRight()) / density());
                require(maxWidth > 0, "not_ready", "Wait for game layout");
                int w = width > 0 ? width : maxWidth;
                require(w <= maxWidth, "bad_args", "Banner wider than safe area");
                AdSize selected;
                switch (size) {
                    case "adaptive": selected = AdSize.getAnchoredAdaptiveBannerAdSize(activity, w); break;
                    case "inline": selected = maxHeight == 0 ? AdSize.getInlineAdaptiveBannerAdSize(activity, w)
                            : AdSize.getInlineAdaptiveBannerAdSize(activity, w, maxHeight); break;
                    case "height50": selected = AdSize.HEIGHT_50; break;
                    case "height90": selected = AdSize.HEIGHT_90; break;
                    case "height250": selected = AdSize.HEIGHT_250; break;
                    case "height280": selected = AdSize.HEIGHT_280; break;
                    case "matchView": selected = AdSize.MATCH_VIEW; break;
                    case "custom": selected = new AdSize(w, maxHeight, false); break;
                    case "banner": selected = new AdSize(320, 50, false); break;
                    case "largeBanner": selected = new AdSize(320, 100, false); break;
                    case "mediumRectangle": selected = new AdSize(300, 250, false); break;
                    case "leaderboard": selected = new AdSize(728, 90, false); break;
                    default: throw new Failure("bad_args", "Unknown size");
                }
                require(selected.getWidth() <= maxWidth, "bad_args", "Banner wider than safe area");
                banner.setAdSize(selected);
                int viewWidth = selected.getWidth() > 0 ? selected.getWidth() : w;
                int viewHeight = size.equals("matchView") ? maxHeight : selected.getHeight();
                int gravity = position.endsWith("Left") ? Gravity.LEFT :
                        position.endsWith("Right") ? Gravity.RIGHT : Gravity.CENTER_HORIZONTAL;
                banner.setLayoutParams(new FrameLayout.LayoutParams(px(viewWidth),
                        viewHeight > 0 ? px(viewHeight) : ViewGroup.LayoutParams.WRAP_CONTENT, gravity));
                break;
            case "native":
                loader = new NativeAdLoader(activity, unit, this);
                break;
            default: throw new Failure("bad_args", "Unknown format");
        }
    }

    private float density() { return host.getResources().getDisplayMetrics().density; }
    private int px(int dp) { return Math.round(dp * density()); }
    private void attach(Activity activity, View content) {
        FrameLayout root = activity.findViewById(android.R.id.content);
        require(root != null && root.getWidth() > 0, "not_ready", "Wait for game layout");
        host = new FrameLayout(activity);
        host.setVisibility(View.INVISIBLE);
        host.addView(content, new FrameLayout.LayoutParams(-1, -2, Gravity.CENTER_HORIZONTAL));
        if (htmlId != null) {
            html = new WortiseHtml(root, host, this::invalidateHtml);
            return;
        }
        int edge = position.startsWith("top") ? Gravity.TOP :
                position.startsWith("bottom") ? Gravity.BOTTOM : Gravity.CENTER_VERTICAL;
        root.addView(host, new FrameLayout.LayoutParams(-1, -2, edge));
        ViewCompat.setOnApplyWindowInsetsListener(host, (v, insets) -> {
            applyInsets(insets); return insets;
        });
        applyInsets(ViewCompat.getRootWindowInsets(root));
        ViewCompat.requestApplyInsets(host);
        // Insets can move the host without changing the ad's dimensions.
        View.OnLayoutChangeListener listener = (v, l, t, r, b, pl, pt, pr, pb) -> {
            if (!live() || content.getWidth() == 0 || content.getHeight() == 0) return;
            int x = host.getLeft() + content.getLeft(), y = host.getTop() + content.getTop();
            int inset = insetPx();
            if (x == lastFrame.left && y == lastFrame.top && lastFrame.width() == content.getWidth()
                    && lastFrame.height() == content.getHeight() && lastInset == inset) return;
            lastFrame.set(x, y, x + content.getWidth(), y + content.getHeight());
            lastInset = inset;
            if (visible) invalidateOverlappingHtml();
            event("layout");
        };
        content.addOnLayoutChangeListener(listener);
        host.addOnLayoutChangeListener(listener);
    }

    private int insetPx() {
        return position.equals("center") ? 0 : host.getPaddingTop() + host.getPaddingBottom();
    }

    private void applyInsets(WindowInsetsCompat insets) {
        if (host == null) return;
        Insets safe = insets == null ? Insets.NONE : insets.getInsets(
                WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
        host.setPadding(safe.left, position.startsWith("bottom") ? 0 : safe.top + px(margin),
                safe.right, position.startsWith("top") ? 0 : safe.bottom + px(margin));
    }

    void checkLoadWindow(Activity a) {
        if (manualOpen != null) require(foreground && WortiseAppOpen.aligned(a),
                "busy", "Wait for the game window before loading App Open");
    }

    boolean staleOrientation(Activity a) {
        return manualOpen != null && !loading && available() && manualOpen.orientationMismatch(a);
    }

    void checkCooldown() {
        long remaining = cooldown();
        if (remaining > 0) throw new Failure("cooldown", "Wait before retrying this unit", remaining);
    }

    void load(Activity a) {
        checkCooldown();
        RequestParameters params = new RequestParameters();
        if (!agent.isEmpty()) params.setAgent(agent);
        if (collapsible) params.setCollapsible(position.startsWith("top") ? CollapsiblePosition.TOP : CollapsiblePosition.BOTTOM);
        if (manualOpen != null) closed = false;
        startLoading(a);
        if (manager != null) manager.loadAd(params);
        else if (fullscreen != null) fullscreen.loadAd(params);
        else if (loader != null) loader.loadAd(params);
        else banner.loadAd(params);
    }

    private void startLoading(Activity a) {
        if (manualOpen != null) manualOpen.onLoad(a);
        loading = true;
        main.removeCallbacks(loadTimeout);
        main.postDelayed(loadTimeout, 90000);
    }

    boolean show(Activity a, boolean tryOnly) {
        require(htmlId == null, "unsupported", "Use the HTML binding's setVisible");
        require(!tryOnly || (format.equals("appOpen") && !managed), "unsupported", "Manual App Open only");
        if (!available()) {
            if (tryOnly) {
                if (!loading) {
                    checkLoadWindow(a);
                    // This branch acknowledges a load only. A second availability
                    // check inside tryToShowAd could otherwise present an ad here.
                    load(a);
                }
                return false;
            }
            throw new Failure("not_loaded", "Wait for loaded before show");
        }
        if (manualOpen != null) {
            require(WortiseAppOpen.windowReady(a), "busy", "Wait for App Open window readiness");
            require(!manualOpen.orientationMismatch(a), "not_ready", "Reload App Open for this orientation");
        }
        if (manager != null || fullscreen != null) {
            requested = true;
            presenting = this;
            main.postDelayed(showTimeout, 10000);
            try {
                if (manager != null) manager.showAd(a);
                else if (tryOnly) ((AppOpenAd)fullscreen).tryToShowAd(a);
                else fullscreen.showAd(a);
            } catch (RuntimeException e) { endPresentation(); throw e; }
        } else {
            if (visible) return true;
            for (WortiseSlot s : slots.values())
                require(!s.visible || s.htmlId != null || edge() != s.edge(), "busy", "Hide the existing overlay at this edge");
            ensureCard(a);
            invalidateOverlappingHtml();
            visible = true;
            host.setVisibility(View.VISIBLE);
            lifecycle();
            event("shown");
        }
        return true;
    }

    private int edge() { return position.startsWith("top") ? 0 : position.startsWith("bottom") ? 1 : 2; }

    private void invalidateOverlappingHtml() {
        for (WortiseSlot s : slots.values()) {
            if (s.visible && s.html != null && (lastFrame.isEmpty() || Rect.intersects(s.html.frame, lastFrame)))
                s.invalidateHtml();
        }
    }

    private void ensureCard(Activity a) {
        if (loader == null || card != null) return;
        NativeAdViewBinder binder = new NativeAdViewBinder.Builder(R.layout.wortise_native_card)
                .setHeadlineTextViewId(R.id.wortise_headline).setCallToActionButtonId(R.id.wortise_action)
                .setBodyTextViewId(R.id.wortise_body).setAdvertiserTextViewId(R.id.wortise_advertiser)
                .setAdChoicesContentViewId(R.id.wortise_choices).setOptionsContentViewId(R.id.wortise_options)
                .setIconImageViewId(R.id.wortise_icon).setMediaContentViewId(R.id.wortise_media).build();
        card = new NativeAdView(a, binder);
        attach(a, card);
        if (!loader.renderAd(card, nativeAd)) {
            fail("show", "RENDER_ERROR", "Could not render native ad");
            throw new Failure("render_error", "Could not render native ad");
        }
    }

    void invalidateHtml() {
        if (htmlId == null || !live()) return;
        placement = "invalidated";
        if (visible) hide();
        else event("layout");
    }

    Map<String,Object> place(Activity a, JSONObject q) {
        require(htmlId != null && htmlId.equals(string(q, "htmlId", null)), "unknown_slot", "Binding has ended");
        if (!flag(q, "visible", false)) {
            placement = "hidden";
            hide();
            return map("showing", false, "placement", placement);
        }
        try {
            require(available(), "not_loaded", "Wait for loaded before placement");
            ensureCard(a);
            placement = html.move(q, banner, px(136));
            if (placement.equals("visible")) {
                for (WortiseSlot other : slots.values()) {
                    if (other == this || !other.visible) continue;
                    Rect r = other.html != null ? other.html.frame : other.lastFrame;
                    if (r.isEmpty() || Rect.intersects(r, html.frame)) { placement = "overlap"; break; }
                }
            }
            if (!placement.equals("visible")) hide();
            else if (!visible) {
                visible = true;
                host.setVisibility(View.VISIBLE);
                lifecycle();
                event("shown");
            }
            return map("showing", visible, "placement", placement, "widthPx", html.frame.width(),
                    "heightPx", html.frame.height());
        } catch (RuntimeException e) {
            hide();
            throw e;
        }
    }

    void setRefresh(int seconds) {
        require(banner != null, "unsupported", "Banner only");
        require(seconds == 0 || (seconds >= 30 && seconds <= 120), "bad_args", "Refresh must be 0 or 30 to 120 seconds");
        banner.setAutoRefreshTime(seconds == 0 ? BannerAd.AUTO_REFRESH_DISABLED : seconds * 1000L);
    }

    void hide() {
        require(banner != null || loader != null, "unsupported", "Only banner and native views can hide");
        if (!visible) return;
        visible = false;
        host.setVisibility(View.INVISIBLE);
        lifecycle();
        event("hidden");
    }

    void setPaused(boolean value) {
        require(banner != null, "unsupported", "Android banner only");
        paused = value;
        lifecycle();
    }

    void lifecycle() {
        if (banner != null) {
            if (paused || !foreground || (!visible && loaded)) banner.pause(); else banner.resume();
        }
    }

    Map<String,Object> assets() {
        require(nativeAd != null, "not_loaded", "A loaded native ad is required");
        return map("headline", nativeAd.getHeadline(), "body", nativeAd.getBody(),
                "advertiser", nativeAd.getAdvertiser(), "callToAction", nativeAd.getCallToAction(),
                "price", nativeAd.getPrice(), "store", nativeAd.getStore(), "rating", nativeAd.getRating(),
                "hasIcon", nativeAd.getIcon() != null, "hasMedia", nativeAd.getMediaContent() != null,
                "imageCount", nativeAd.getImages().size());
    }

    Map<String,Object> state() {
        boolean available = available();
        Map<String,Object> out = map("slot", id, "format", format, "loaded", available, "destroyed", destroyed(),
                "loading", loading || (banner != null && banner.isLoading()), "showing", visible || shown || isShowing(),
                "cooldownRemainingMs", cooldown(), "inCooldown", cooldown() > 0, "managed", managed, "autoReload", autoReload);
        if (manualOpen != null) {
            Activity a = JasperNative.getActivity();
            boolean mismatch = available && manualOpen.orientationMismatch(a);
            long remaining = WortiseAppOpen.resumeRemainingMs();
            out.put("resumeRemainingMs", remaining);
            out.put("orientationMismatch", mismatch);
            out.put("presentationReady", available && !mismatch && remaining == 0
                    && canPresent() && WortiseAppOpen.windowReady(a));
        }
        if (htmlId != null) {
            out.put("htmlId", htmlId);
            out.put("placement", placement);
            out.put("position", "html");
        }
        if (host != null) {
            View view = banner != null ? banner : card;
            int w = view.getWidth(), h = view.getHeight();
            if (banner != null) {
                if (banner.getAdWidthPx() > 0) w = banner.getAdWidthPx();
                if (banner.getAdHeightPx() > 0) h = banner.getAdHeightPx();
                out.put("collapsible", banner.isCollapsible());
                out.put("autoRefreshEnabled", banner.isAutoRefreshEnabled());
                out.put("refreshSeconds", banner.isAutoRefreshEnabled() ? banner.getAutoRefreshTime() / 1000.0 : 0);
                out.put("paused", banner.isPaused());
            }
            if (html == null) out.put("position", position);
            else if (!html.frame.isEmpty()) {
                out.put("xPx", html.frame.left); out.put("yPx", html.frame.top);
                w = html.frame.width(); h = html.frame.height();
            }
            out.put("widthPx", w); out.put("heightPx", h);
            out.put("width", w / density()); out.put("height", h / density());
            out.put("insetPx", insetPx());
        }
        return out;
    }

    void destroy() {
        if (!live()) return;
        slots.remove(id);
        main.removeCallbacks(loadTimeout);
        endPresentation();
        if (html != null) html.detach();
        if (host != null && host.getParent() instanceof ViewGroup)
            ((ViewGroup)host.getParent()).removeView(host);
        if (banner != null) banner.destroy();
        if (nativeAd != null) nativeAd.destroy();
        if (loader != null) loader.destroy();
        if (manager != null) manager.destroy();
        if (fullscreen != null) fullscreen.destroy();
        emit("destroyed", map("slot", id, "format", format, "htmlId", htmlId));
    }

    private void endPresentation() {
        requested = shown = false;
        main.removeCallbacks(showTimeout);
        if (presenting == this) presenting = null;
        if (enginePaused) { enginePaused = false; JasperNative.resumeEngine(); }
    }

    private void event(String type) { emit(type, state()); }
    private void dispatch(Runnable block) {
        JasperNative.runOnUiThread(() -> { if (live()) block.run(); });
    }
    private void simple(String type) { dispatch(() -> event(type)); }
    private void didLoad() {
        dispatch(() -> {
            main.removeCallbacks(loadTimeout);
            loading = false;
            loaded = true;
            if (autoReload) closed = false;
            if (banner != null) {
                if (html != null && visible && ((banner.getAdWidthPx() > 0 && banner.getAdWidthPx() != html.frame.width())
                        || (banner.getAdHeightPx() > 0 && banner.getAdHeightPx() != html.frame.height()))) invalidateHtml();
                ViewGroup.LayoutParams layout = banner.getLayoutParams();
                if (banner.getAdWidthPx() > 0) layout.width = banner.getAdWidthPx();
                if (banner.getAdHeightPx() > 0) layout.height = banner.getAdHeightPx();
                banner.setLayoutParams(layout);
                lifecycle();
            }
            cooldowns.remove(unit);
            event("loaded");
        });
    }
    private void didShow() {
        dispatch(() -> {
            if (shown || (closed && !autoReload)) return;
            for (WortiseSlot slot : slots.values()) slot.invalidateHtml();
            main.removeCallbacks(showTimeout);
            presenting = this;
            requested = false; shown = true; loaded = false; closed = false;
            if (!enginePaused) { enginePaused = true; JasperNative.pauseEngine(); }
            event("shown");
        });
    }
    private void dismissed() {
        dispatch(() -> {
            if (closed) return;
            closed = true;
            endPresentation();
            // Wortise starts the next App Open request immediately before this callback.
            if (autoReload) startLoading(JasperNative.getActivity());
            event("dismissed");
        });
    }
    private void failed(String phase, AdError error) {
        dispatch(() -> fail(phase, error.name(), error.getMessage()));
    }
    private void fail(String phase, String code, String message) {
        if (phase.equals("show")) {
            closed = true;
            endPresentation();
        } else {
            loading = false;
            main.removeCallbacks(loadTimeout);
            if (banner == null) cooldowns.put(unit, SystemClock.elapsedRealtime() + Math.max(30000, cooldown()));
        }
        loaded = false;
        Map<String,Object> e = state();
        e.put("code", code); e.put("message", message); e.put("phase", phase);
        emit("failed", e);
    }
    private void paid(RevenueData data) {
        dispatch(() -> {
            AdValue v = data.getRevenue();
            Map<String,Object> e = state();
            e.put("revenue", map("value", v.getValue(), "currency", v.getCurrency(),
                    "precision", v.getPrecision() == null ? null : v.getPrecision().name().toLowerCase(Locale.ROOT),
                    "source", data.getSource()));
            emit("revenue", e);
        });
    }
    @Override public void onRewardedCompleted(RewardedAd ad, Reward reward) {
        dispatch(() -> {
            if (completed) return;
            completed = true;
            Map<String,Object> e = state();
            e.put("reward", map("success", reward.getSuccess(), "amount", reward.getAmount(), "label", reward.getLabel()));
            emit("completed", new java.util.HashMap<>(e));
            if (reward.getSuccess()) emit("rewarded", e);
        });
    }
    @Override public void onNativeLoaded(NativeAd ad) {
        JasperNative.runOnUiThread(() -> {
            if (!live()) { ad.destroy(); return; }
            if (nativeAd != null && nativeAd != ad) nativeAd.destroy();
            nativeAd = ad;
            didLoad();
        });
    }
    @Override public void onAppOpenLoaded(AppOpenAd ad) { didLoad(); }
    @Override public void onAppOpenFailedToLoad(AppOpenAd ad, AdError error) { failed("load", error); }
    @Override public void onAppOpenShown(AppOpenAd ad) { didShow(); }
    @Override public void onAppOpenFailedToShow(AppOpenAd ad, AdError error) { failed("show", error); }
    @Override public void onAppOpenDismissed(AppOpenAd ad) { dismissed(); }
    @Override public void onAppOpenImpression(AppOpenAd ad) { simple("impression"); }
    @Override public void onAppOpenClicked(AppOpenAd ad) { simple("clicked"); }
    @Override public void onAppOpenRevenuePaid(AppOpenAd ad, RevenueData data) { paid(data); }
    @Override public void onInterstitialLoaded(InterstitialAd ad) { didLoad(); }
    @Override public void onInterstitialFailedToLoad(InterstitialAd ad, AdError error) { failed("load", error); }
    @Override public void onInterstitialShown(InterstitialAd ad) { didShow(); }
    @Override public void onInterstitialFailedToShow(InterstitialAd ad, AdError error) { failed("show", error); }
    @Override public void onInterstitialDismissed(InterstitialAd ad) { dismissed(); }
    @Override public void onInterstitialImpression(InterstitialAd ad) { simple("impression"); }
    @Override public void onInterstitialClicked(InterstitialAd ad) { simple("clicked"); }
    @Override public void onInterstitialRevenuePaid(InterstitialAd ad, RevenueData data) { paid(data); }
    @Override public void onRewardedLoaded(RewardedAd ad) { didLoad(); }
    @Override public void onRewardedFailedToLoad(RewardedAd ad, AdError error) { failed("load", error); }
    @Override public void onRewardedShown(RewardedAd ad) { didShow(); }
    @Override public void onRewardedFailedToShow(RewardedAd ad, AdError error) { failed("show", error); }
    @Override public void onRewardedDismissed(RewardedAd ad) { dismissed(); }
    @Override public void onRewardedImpression(RewardedAd ad) { simple("impression"); }
    @Override public void onRewardedClicked(RewardedAd ad) { simple("clicked"); }
    @Override public void onRewardedRevenuePaid(RewardedAd ad, RevenueData data) { paid(data); }
    @Override public void onBannerLoaded(BannerAd ad) { didLoad(); }
    @Override public void onBannerFailedToLoad(BannerAd ad, AdError error) { failed("load", error); }
    @Override public void onBannerImpression(BannerAd ad) { simple("impression"); }
    @Override public void onBannerClicked(BannerAd ad) { simple("clicked"); }
    @Override public void onBannerRevenuePaid(BannerAd ad, RevenueData data) { paid(data); }
    @Override public void onNativeFailedToLoad(AdError error) { failed("load", error); }
    @Override public void onNativeImpression(NativeAd ad) { simple("impression"); }
    @Override public void onNativeClicked(NativeAd ad) { simple("clicked"); }
    @Override public void onNativeRevenuePaid(NativeAd ad, RevenueData data) { paid(data); }
}
