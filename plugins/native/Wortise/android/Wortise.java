package io.jasper.wortise;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import com.google.android.ump.ConsentInformation;
import com.google.android.ump.UserMessagingPlatform;
import com.jaspergameengine.bridge.JasperLifecycleListener;
import com.jaspergameengine.bridge.JasperNative;
import com.jaspergameengine.bridge.NativeCall;
import com.jaspergameengine.nativeplugins.np_wortise.R;
import com.wortise.ads.AdContentRating;
import com.wortise.ads.AdSettings;
import com.wortise.ads.WortiseSdk;
import com.wortise.ads.WortiseLog;
import com.wortise.ads.consent.ConsentManager;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import kotlin.Unit;
import kotlin.jvm.functions.Function1;
import org.json.JSONObject;

/** JasperEngine entry point. Mutations, UI and SDK calls are serialized on the UI thread. */
public final class Wortise {
    private Wortise() {}
    static final Handler main = new Handler(Looper.getMainLooper());
    static final Map<String, WortiseSlot> slots = new HashMap<>();
    static final Map<String, Long> cooldowns = new HashMap<>();
    static final List<NativeCall> waiters = new ArrayList<>();
    static WortiseSlot presenting;
    static boolean foreground;
    private static String key, rating, level;
    private static boolean ready, child, test = true, consentFinished, allowUserData;
    private static NativeCall prompt;
    private static final int LOCATION = 0x574F;

    static final class Failure extends RuntimeException {
        final String code;
        final long cooldown;
        Failure(String code, String message) { this(code, message, 0); }
        Failure(String code, String message, long cooldown) {
            super(message); this.code = code; this.cooldown = cooldown;
        }
    }

    static void require(boolean valid, String code, String message) {
        if (!valid) throw new Failure(code, message);
    }

    static String string(JSONObject o, String name, String fallback) {
        Object value = o.opt(name);
        if (value == null && fallback != null) return fallback;
        require(value instanceof String && !((String)value).trim().isEmpty(), "bad_args", "Expected " + name);
        return (String)value;
    }

    static boolean flag(JSONObject o, String name, boolean fallback) {
        if (!o.has(name)) return fallback;
        require(o.opt(name) instanceof Boolean, "bad_args", "Expected boolean " + name);
        return o.optBoolean(name);
    }

    static int number(JSONObject o, String name, int fallback, int min, int max) {
        if (!o.has(name)) return fallback;
        Object n = o.opt(name);
        require(n instanceof Number && ((Number)n).doubleValue() == ((Number)n).intValue()
                && ((Number)n).intValue() >= min && ((Number)n).intValue() <= max,
                "bad_args", "Invalid " + name);
        return ((Number)n).intValue();
    }

    static Map<String, Object> map(Object... pairs) {
        Map<String, Object> result = new HashMap<>();
        for (int i = 0; i < pairs.length; i += 2)
            if (pairs[i+1] != null) result.put((String)pairs[i], pairs[i+1]);
        return result;
    }

    static void emit(String type, Map<String, Object> fields) {
        fields.put("type", type);
        JasperNative.emit("Wortise", "event", fields);
    }

    static void reject(NativeCall call, JSONObject request, String code, String message, long cooldown) {
        emit("error", map("op", request.optString("op"), "slot", request.optString("slot", null),
                "cooldownRemainingMs", cooldown > 0 ? cooldown : null,
                "code", code, "message", message));
        if (!call.isCancelled()) call.reject(code, message);
    }

    public static void onJasperInit(Activity ignored) {
        JasperNative.addLifecycleListener(new JasperLifecycleListener() {
            @Override public void onResume() {
                WortiseAppOpen.onResume();
                foreground = true;
                for (WortiseSlot s : slots.values()) s.lifecycle();
            }
            @Override public void onPause() {
                foreground = false;
                for (WortiseSlot s : slots.values()) {
                    s.invalidateHtml();
                    s.lifecycle();
                }
            }
            @Override public void onDestroy() {
                foreground = false;
                clear();
                if (prompt != null) {
                    if (!prompt.isCancelled()) prompt.reject("cancelled", "Activity destroyed");
                    prompt = null;
                }
            }
            @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
                if (code != LOCATION || prompt == null || !locationPending) return;
                Map<String,Object> value = map("fine", false, "coarse", false);
                for (int i = 0; i < Math.min(permissions.length, results.length); ++i) {
                    boolean granted = results[i] == PackageManager.PERMISSION_GRANTED;
                    if (Manifest.permission.ACCESS_FINE_LOCATION.equals(permissions[i])) value.put("fine", granted);
                    if (Manifest.permission.ACCESS_COARSE_LOCATION.equals(permissions[i])) value.put("coarse", granted);
                }
                finishPrompt(prompt, "location", value);
            }
        });
    }

    public static void invoke(JSONObject request, NativeCall call) {
        JasperNative.runOnUiThread(() -> {
            if (call.isCancelled()) return;
            if (request == null) { call.reject("bad_args", "Expected an object"); return; }
            try {
                require(!request.has("invalid"), "bad_args", "Expected options");
                run(request, call);
            } catch (Failure e) {
                reject(call, request, e.code, e.getMessage(), e.cooldown);
            } catch (RuntimeException e) {
                // SDK exceptions can contain publisher identifiers. Do not forward them to scripts or logs.
                reject(call, request, "sdk_error", "Wortise command failed", 0);
            }
        });
    }

    private static void run(JSONObject q, NativeCall call) {
        String op = string(q, "op", null);
        Activity a = JasperNative.getActivity();
        require(a != null && !a.isFinishing() && !a.isDestroyed(), "not_ready", "No active game activity");
        switch (op) {
            case "status": call.resolve(status(a)); return;
            case "initialize": initialize(a, q, call); return;
            case "wait":
                require(key != null, "not_initialized", "Initialize first");
                if (ready) call.resolve(status(a));
                else {
                    waiters.removeIf(NativeCall::isCancelled);
                    waiters.add(call);
                    WortiseSdk.wait(() -> { main.post(Wortise::initialized); return Unit.INSTANCE; });
                }
                return;
            case "requestTracking": throw new Failure("unsupported", "ATT is iOS only");
            case "getConsent": call.resolve(consent(a)); return;
            case "requestConsent": requestConsent(a, q, call); return;
            case "requestLocation": requestLocation(a, call); return;
            case "getUserData":
            case "setUserData":
            case "clearUserData":
            case "addEmail":
                if (!op.equals("clearUserData")) {
                    gate();
                    require(allowUserData && !child && ConsentManager.canCollectData(a),
                            "privacy_restricted", "User data access disabled");
                }
                call.resolve(WortiseUserData.apply(a.getApplicationContext(), op, q)); return;
            case "destroyAll":
                require(presenting == null, "busy", "Dismiss fullscreen ad first");
                clear(); call.resolve(true); return;
            case "load":
                gate();
                load(a, q, call); return;
        }
        String id = string(q, "slot", null);
        WortiseSlot s = slots.get(id);
        if (op.equals("isLoaded")) { call.resolve(s != null && s.available()); return; }
        if (op.equals("isDestroyed")) { call.resolve(s == null || s.destroyed()); return; }
        if (op.equals("destroy")) {
            if (s != null && (!q.has("htmlId") || string(q, "htmlId", null).equals(s.htmlId))) {
                require(s != presenting, "busy", "Dismiss fullscreen ad first");
                s.destroy();
            }
            call.resolve(true); return;
        }
        require(s != null, "unknown_slot", "Load this slot first");
        switch (op) {
            case "state": call.resolve(s.state()); return;
            case "assets": call.resolve(s.assets()); return;
            case "place":
                require(string(q, "htmlId", null).equals(s.htmlId), "unknown_slot", "Binding has ended");
                if (flag(q, "visible", false)) {
                    if (!foreground || presenting != null || prompt != null) {
                        s.invalidateHtml();
                        throw new Failure("busy", "Presentation unavailable");
                    }
                    gate();
                }
                call.resolve(s.place(a, q)); return;
            case "show":
            case "tryToShow":
                gate();
                require(foreground && presenting == null, "busy", "Presentation unavailable");
                call.resolve(s.show(a, op.equals("tryToShow"))); return;
            case "hide":
                require(s.htmlId == null, "unsupported", "Use the HTML binding's setVisible");
                s.hide(); break;
            case "setRefresh": s.setRefresh(number(q, "refreshSeconds", -1, 0, 120)); break;
            case "pause":
            case "resume": s.setPaused(op.equals("pause")); break;
            default: throw new Failure("bad_args", "Unknown operation");
        }
        call.resolve(true);
    }

    private static void gate() {
        require(ready, "not_initialized", "Wait for initialize");
        require(prompt == null, "busy", "A privacy request is open");
        require(consentFinished, "consent_required", "Finish requestConsent first");
        require(adsAllowed(), "consent_pending", "Google UMP has not cleared ad requests");
    }

    static boolean canPresent() {
        return foreground && presenting == null && prompt == null && ready && consentFinished && adsAllowed();
    }

    private static boolean adsAllowed() {
        Activity activity = JasperNative.getActivity();
        return activity != null && UserMessagingPlatform.getConsentInformation(activity).canRequestAds();
    }

    private static Map<String,Object> status(Context c) {
        return map("platform", "android", "version", WortiseSdk.getVersion(), "ready", ready,
                "initialized", WortiseSdk.isInitialized(), "sdkReady", WortiseSdk.isReady(),
                "test", test, "childDirected", child,
                "maxAdContentRating", rating, "consentFinished", consentFinished,
                "audience", c.getString(R.string.wortise_audience), "mock", false);
    }

    private static void initialize(Activity a, JSONObject q, NativeCall call) {
        String assetKey = string(q, "appKey", null);
        require(!flag(q, "mock", false), "mock_disabled", "Mock mode is editor only");
        String audience = a.getString(R.string.wortise_audience);
        boolean families = !audience.equals("general");
        boolean isChild = flag(q, "childDirected", families);
        boolean testing = flag(q, "test", true);
        boolean useData = flag(q, "allowUserData", false);
        require(!useData || !families, "privacy_restricted", "User data disabled in Families builds");
        String logLevel = string(q, "logLevel", "");
        require(Arrays.asList("", "debug", "info", "warn", "error").contains(logLevel), "bad_args", "Invalid logLevel");
        String limit = string(q, "maxAdContentRating", isChild || families ? "G" : "");
        require(Arrays.asList("", "G", "PG", "T", "MA").contains(limit), "bad_args", "Invalid rating");
        require(!isChild || families, "families_required", "Install android-sdk-families for children");
        require(!families || limit.equals("G") || limit.equals("PG"), "bad_args", "Families requires G or PG");
        require(!audience.equals("children") || (isChild && limit.equals("G")), "bad_args", "Children require G and childDirected");
        if (key != null) {
            require(key.equals(assetKey) && test == testing && child == isChild && rating.equals(limit)
                    && useData == allowUserData && logLevel.equals(level),
                    "already_initialized", "Changing configuration requires a fresh process");
            if (ready) call.resolve(status(a));
            else {
                waiters.removeIf(NativeCall::isCancelled);
                waiters.add(call);
            }
            return;
        }
        require(!WortiseSdk.isInitialized(), "already_initialized", "SDK initialized outside plugin");
        Context context = a.getApplicationContext();
        if (!logLevel.isEmpty()) WortiseLog.setLevel(WortiseLog.Level.valueOf(logLevel.toUpperCase(java.util.Locale.ROOT)));
        AdSettings.setTestEnabled(testing);
        AdSettings.setChildDirected(context, isChild);
        AdSettings.setMaxAdContentRating(context, limit.isEmpty() ? null : AdContentRating.valueOf(limit));
        level = logLevel; allowUserData = useData;
        test = testing; child = isChild; rating = limit; key = assetKey;
        waiters.add(call);
        try {
            WortiseSdk.initialize(context, key, () -> { main.post(Wortise::initialized); return Unit.INSTANCE; });
        } catch (RuntimeException e) {
            waiters.remove(call); key = null;
            throw e;
        }
    }

    private static void initialized() {
        if (ready) return;
        ready = true;
        ConsentManager.addListener(data -> {
            main.post(() -> {
                Activity a = JasperNative.getActivity();
                if (a != null) emit("consentChanged", consent(a));
            });
            return Unit.INSTANCE;
        });
        Activity a = JasperNative.getActivity();
        if (a != null) emit("initialized", status(a));
        for (NativeCall c : waiters) {
            if (c.isCancelled()) continue;
            if (a != null) c.resolve(status(a)); else c.reject("not_ready", "Activity destroyed");
        }
        waiters.clear();
    }

    private static String consentStatus(ConsentInformation info) {
        switch (info.getConsentStatus()) {
            case ConsentInformation.ConsentStatus.REQUIRED: return "required";
            case ConsentInformation.ConsentStatus.NOT_REQUIRED: return "notRequired";
            case ConsentInformation.ConsentStatus.OBTAINED: return "obtained";
            default: return "unknown";
        }
    }

    private static Map<String,Object> consent(Context context) {
        // Wortise already updates UMP. Read the same instance, including any previous
        // session decision that UMP still considers valid after an update error.
        ConsentInformation info = UserMessagingPlatform.getConsentInformation(context);
        return map("finished", consentFinished, "exists", ConsentManager.exists(context),
                "canRequestAds", info.canRequestAds(), "consentStatus", consentStatus(info),
                "privacyOptionsRequired", info.getPrivacyOptionsRequirementStatus()
                        == ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED,
                "canCollectData", ConsentManager.canCollectData(context),
                "canRequestPersonalizedAds", ConsentManager.canRequestPersonalizedAds(context));
    }

    private static boolean locationPending;

    private static void beginPrompt(NativeCall call, boolean location) {
        require(ready, "not_initialized", "Initialize first");
        require(foreground && prompt == null && presenting == null, "busy", "Cannot open a privacy request");
        locationPending = location;
        prompt = call;
    }

    private static void finishPrompt(NativeCall call, String type, Map<String,Object> value) {
        if (prompt != call) return;
        prompt = null;
        if (!call.isCancelled()) call.resolve(new HashMap<>(value));
        emit(type, value);
    }

    private static void requestConsent(Activity a, JSONObject q, NativeCall call) {
        boolean force = flag(q, "force", false);
        boolean edit = flag(q, "edit", false);
        boolean keepRewards = flag(q, "keepDismissedRewards", false);
        require(!edit || !force, "bad_args", "Choose either edit or force");
        beginPrompt(call, false);
        consentFinished = false;
        // A privacy change invalidates already-filled placements, including auto-refreshing views.
        for (WortiseSlot s : new ArrayList<>(slots.values())) {
            if (!keepRewards || !s.awaitingReward()) s.destroy();
        }
        Function1<Boolean,Unit> complete = shown -> {
            main.post(() -> {
                if (prompt != call) return;
                consentFinished = true;
                Map<String,Object> value = consent(a);
                value.put("shown", shown);
                finishPrompt(call, "consent", value);
            });
            return Unit.INSTANCE;
        };
        try {
            if (edit) ConsentManager.edit(a, complete);
            else if (force) ConsentManager.request(a, complete);
            else ConsentManager.requestIfRequired(a, complete);
        } catch (RuntimeException e) {
            prompt = null;
            // The attempt ended. The independent UMP gate still controls eligibility.
            consentFinished = true;
            throw e;
        }
    }

    private static void requestLocation(Activity a, NativeCall call) {
        gate();
        require(!child && a.getString(R.string.wortise_audience).equals("general"),
                "unsupported", "Location unavailable for this audience");
        require(ConsentManager.canCollectData(a), "privacy_restricted", "Data collection is disabled");
        String[] permissions = {Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION};
        try {
            String[] declared = a.getPackageManager().getPackageInfo(a.getPackageName(),
                    PackageManager.GET_PERMISSIONS).requestedPermissions;
            require(declared != null && Arrays.asList(declared).containsAll(Arrays.asList(permissions)),
                    "missing_permission", "Declare both location permissions in the host app");
        } catch (PackageManager.NameNotFoundException e) { throw new Failure("not_ready", "No host package"); }
        beginPrompt(call, true);
        try { a.requestPermissions(permissions, LOCATION); }
        catch (RuntimeException e) { prompt = null; throw e; }
    }

    private static void clear() {
        for (WortiseSlot s : new ArrayList<>(slots.values())) s.destroy();
    }

    private static void load(Activity a, JSONObject q, NativeCall call) {
        long now = SystemClock.elapsedRealtime();
        cooldowns.values().removeIf(until -> until <= now);
        WortiseSlot next = new WortiseSlot(q, test);
        WortiseSlot old = slots.get(next.id);
        require(old == null || next.htmlId == null, "busy", "Release the previous slot before binding");
        require(old == null || presenting != old, "busy", "Slot is showing");
        next.checkCooldown();
        next.checkLoadWindow(a);
        if (old != null && old.same(next) && !old.consumed() && !old.destroyed()
                && !old.staleOrientation(a)) {
            require(!old.loading && !old.available() && old.banner == null, "busy", "Ad already loading or loaded");
            old.load(a);
            call.resolve(old.state()); return;
        }
        for (WortiseSlot existing : slots.values()) {
            if (existing != old && next.format.equals("appOpen") && existing.format.equals("appOpen"))
                require(!existing.managed && !next.managed, "busy", "Use managed or manual App Open");
        }
        if (old != null) old.destroy();
        slots.put(next.id, next);
        try {
            next.create(a);
            next.load(a);
            call.resolve(next.state());
        } catch (RuntimeException e) { next.destroy(); throw e; }
    }

    static long remaining(String unit) {
        Long until = cooldowns.get(unit);
        return until == null ? 0 : Math.max(0, until - SystemClock.elapsedRealtime());
    }
}
