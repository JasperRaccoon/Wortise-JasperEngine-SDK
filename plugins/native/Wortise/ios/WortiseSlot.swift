import UIKit
import WortiseSDK

final class WSlot: NSObject, WAAppOpenDelegate, WAInterstitialDelegate, WARewardedDelegate,
                   WABannerDelegate, WANativeDelegate {
    let options: WOptions
    private var sdk: Wortise { Wortise.shared }
    private var manager: WAAppOpenManager?
    private var fullscreen: WAFullscreenAd?
    private(set) var banner: WABannerAd?
    private var loader: WANativeAdLoader?
    private var native: WANativeAd?
    private var overlay: WOverlay?
    private var placement = "hidden"
    private var loadTimeout: DispatchWorkItem?
    private var showTimeout: DispatchWorkItem?
    private(set) var loading = false
    private var loaded = false
    private var requested = false
    private var shown = false
    private var closed = false
    private var completed = false
    private var enginePaused = false

    init(_ options: WOptions) { self.options = options }

    var consumed: Bool { closed && !options.autoReload }
    var awaitingReward: Bool { consumed && options.format == "rewarded" && !completed }
    private var live: Bool { sdk.slots[options.id] === self }
    private var visible: Bool { overlay?.isHidden == false }
    var destroyed: Bool {
        guard live else { return true }
        return manager?.isDestroyed ?? fullscreen?.isDestroyed ?? loader?.isDestroyed ?? banner?.isDestroyed ?? false
    }
    var available: Bool {
        if requested || shown || consumed || destroyed { return false }
        return manager?.isAvailable ?? fullscreen?.isAvailable ?? loaded
    }
    private var isShowing: Bool { manager?.isShowing ?? fullscreen?.isShowing ?? false }
    var cooldown: Int {
        let local = (sdk.cooldowns[options.unit] ?? 0) - ProcessInfo.processInfo.systemUptime
        let actual = fullscreen?.cooldownRemaining ?? loader?.cooldownRemaining ?? 0
        return Int(ceil(max(0, actual, local) * 1000))
    }

    func create() throws {
        switch options.format {
        case "appOpen":
            if options.managed {
                let ad = WAAppOpenManager.getInstance(adUnitId: options.unit)
                ad.window = JasperNative.window
                ad.autoReload = options.autoReload
                ad.delegate = self
                manager = ad
            } else {
                let ad = WAAppOpenAd(adUnitId: options.unit)
                ad.autoReload = options.autoReload
                ad.delegate = self
                fullscreen = ad
            }
        case "interstitial":
            let ad = WAInterstitialAd(adUnitId: options.unit)
            ad.delegate = self
            fullscreen = ad
        case "rewarded":
            let ad = WARewardedAd(adUnitId: options.unit)
            ad.delegate = self
            fullscreen = ad
        case "banner":
            guard let root = JasperNative.view, let controller = JasperNative.window?.rootViewController,
                  root.safeAreaLayoutGuide.layoutFrame.width > 0 else {
                throw WFailure("not_ready", "Wait for game layout")
            }
            let width = floor(root.safeAreaLayoutGuide.layoutFrame.width)
            let selected = try options.adSize(width)
            let w = selected.width > 0 ? selected.width : (options.width > 0 ? CGFloat(options.width) : width)
            let h = selected.height > 0 ? selected.height : (options.maxHeight > 0 ? CGFloat(options.maxHeight) : 50)
            let ad = WABannerAd(frame: CGRect(x: 0, y: 0, width: w, height: h))
            ad.delegate = self
            ad.adUnitId = options.unit
            ad.rootViewController = controller
            ad.adSize = selected
            if options.refresh >= 0 {
                ad.autoRefreshTime = options.refresh == 0 ? WABannerAd.autoRefreshDisabled : Double(options.refresh)
            }
            banner = ad
            overlay = WOverlay(ad, root: root, options: options, size: CGSize(width: w, height: h))
            observeLayout()
        case "native":
            guard let controller = JasperNative.window?.rootViewController else {
                throw WFailure("not_ready", "Wait for game view")
            }
            let ad = WANativeAdLoader(adUnitId: options.unit, delegate: self)
            ad.rootViewController = controller
            loader = ad
        default: throw WFailure("bad_args", "Unknown format")
        }
    }

    private func observeLayout() {
        overlay?.changed = { [weak self] in
            guard let self = self, self.live else { return }
            if self.options.htmlId != nil { self.invalidateHtml() }
            else {
                if self.visible { self.invalidateOverlappingHtml() }
                self.simple("layout")
            }
        }
    }

    private func startLoading() {
        loading = true
        loadTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.live, self.loading else { return }
            self.fail("load", "TIMEOUT", "No load callback within 90 seconds")
        }
        loadTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: timeout)
    }

    func checkCooldown() throws {
        let wait = cooldown
        if wait > 0 { throw WFailure("cooldown", "Wait before retrying this unit", cooldown: wait) }
    }

    func load() throws {
        try checkCooldown()
        let collapse: WACollapsiblePosition? = options.collapsible ? (options.edge == "top" ? .top : .bottom) : nil
        let parameters = WARequestParameters(agent: options.agent.isEmpty ? nil : options.agent, collapsible: collapse)
        startLoading()
        manager?.loadAd(parameters: parameters)
        fullscreen?.loadAd(parameters: parameters)
        banner?.loadAd(parameters: parameters)
        loader?.loadAd(parameters: parameters)
    }

    func show(_ controller: UIViewController, tryOnly: Bool) throws -> Bool {
        try wCheck(options.htmlId == nil, "unsupported", "Use the HTML binding's setVisible")
        try wCheck(!tryOnly || (options.format == "appOpen" && !options.managed), "unsupported", "Manual App Open only")
        guard available else {
            if tryOnly, let appOpen = fullscreen as? WAAppOpenAd {
                if !loading {
                    try checkCooldown()
                    closed = false
                    startLoading()
                    appOpen.tryToShowAd(from: controller)
                }
                return false
            }
            throw WFailure("not_loaded", "Wait for loaded before show")
        }
        if manager != nil || fullscreen != nil {
            requested = true
            sdk.presenting = self
            let timeout = DispatchWorkItem { [weak self] in
                guard let self = self, self.live, self.requested, !self.shown, !self.isShowing else { return }
                self.fail("show", "TIMEOUT", "No presentation callback")
            }
            showTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
            if let manager = manager { manager.showAd() }
            else if tryOnly, let appOpen = fullscreen as? WAAppOpenAd { appOpen.tryToShowAd(from: controller) }
            else { fullscreen?.showAd(from: controller) }
        } else {
            if visible { return true }
            for s in sdk.slots.values where s.visible && s.options.htmlId == nil && s.options.edge == options.edge {
                throw WFailure("busy", "Hide the existing overlay at this edge")
            }
            try ensureCard()
            guard let overlay = overlay else { throw WFailure("not_loaded", "No ad view") }
            invalidateOverlappingHtml()
            overlay.isHidden = false
            event("shown")
        }
        return true
    }

    private func ensureCard() throws {
        guard let loader = loader, let ad = native, overlay == nil else { return }
        guard let root = JasperNative.view else { throw WFailure("not_ready", "No game view") }
        let card = wortiseNativeCard()
        overlay = WOverlay(card, root: root, options: options)
        observeLayout()
        guard loader.render(ad: ad, into: card) else {
            fail("show", "RENDER_ERROR", "Could not render native ad")
            throw WFailure("render_error", "Could not render native ad")
        }
        root.layoutIfNeeded()
    }

    func invalidateHtml() {
        guard live, options.htmlId != nil else { return }
        placement = "invalidated"
        if visible { try? hide() }
        else { event("layout") }
    }

    private func invalidateOverlappingHtml() {
        guard let frame = overlay?.frame else { return }
        for slot in sdk.slots.values where slot.visible && slot.options.htmlId != nil {
            if slot.overlay?.frame.intersects(frame) == true { slot.invalidateHtml() }
        }
    }

    func place(_ q: WRequest) throws -> WFields {
        try wCheck(try q.string("htmlId") == options.htmlId, "unknown_slot", "Binding has ended")
        guard try q.flag("visible") else {
            placement = "hidden"
            try hide()
            return ["showing": false, "placement": placement]
        }
        do {
            try wCheck(available, "not_loaded", "Wait for loaded before placement")
            try ensureCard()
            guard let host = overlay else { throw WFailure("not_loaded", "No ad view") }
            placement = try host.move(q, card: loader != nil)
            if placement == "visible" {
                for other in sdk.slots.values where other !== self && other.visible {
                    if let frame = other.overlay?.frame, frame.intersects(host.frame) {
                        placement = "overlap"
                        break
                    }
                }
            }
            if placement != "visible" { try hide() }
            else if !visible {
                host.isHidden = false
                event("shown")
            }
            return ["showing": visible, "placement": placement,
                    "widthPx": Int(round(host.bounds.width * host.scale)),
                    "heightPx": Int(ceil(host.bounds.height * host.scale - 0.0001))]
        } catch {
            try? hide()
            throw error
        }
    }

    func hide() throws {
        try wCheck(banner != nil || loader != nil, "unsupported", "Only banner and native views can hide")
        if visible {
            overlay?.isHidden = true
            event("hidden")
        }
    }

    func setRefresh(_ seconds: Int) throws {
        guard let banner = banner else { throw WFailure("unsupported", "Banner only") }
        try wCheck(seconds == 0 || (30...120).contains(seconds), "bad_args", "Refresh must be 0 or 30 to 120 seconds")
        banner.autoRefreshTime = seconds == 0 ? WABannerAd.autoRefreshDisabled : Double(seconds)
    }

    func state() -> WFields {
        var result: WFields = [
            "slot": options.id, "format": options.format, "loaded": available, "destroyed": destroyed,
            "loading": loading || banner?.isLoading == true, "showing": visible || shown || isShowing,
            "cooldownRemainingMs": cooldown, "inCooldown": cooldown > 0,
            "managed": options.managed, "autoReload": options.autoReload
        ]
        if let id = options.htmlId {
            result["htmlId"] = id
            result["placement"] = placement
            result["position"] = "html"
        }
        if let host = overlay {
            let scale = host.scale
            let safe = host.superview?.safeAreaInsets ?? .zero
            let inset = options.edge == "center" ? 0 : (options.edge == "top" ? safe.top : safe.bottom) + CGFloat(options.margin)
            if options.htmlId != nil {
                result["xPx"] = Int(round(host.frame.minX * scale))
                result["yPx"] = Int(round(host.frame.minY * scale))
            } else { result["position"] = options.position }
            result["width"] = host.bounds.width
            result["height"] = host.bounds.height
            result["widthPx"] = Int(round(host.bounds.width * scale))
            result["heightPx"] = Int(round(host.bounds.height * scale))
            result["insetPx"] = options.htmlId != nil ? 0 : Int(round(inset * scale))
            if let banner = banner {
                result["collapsible"] = banner.isCollapsible
                result["autoRefreshEnabled"] = banner.isAutoRefreshEnabled
                result["refreshSeconds"] = banner.isAutoRefreshEnabled ? banner.autoRefreshTime : 0
            }
        }
        return result
    }

    func assets() throws -> WFields {
        guard let ad = native else { throw WFailure("not_loaded", "A loaded native ad is required") }
        var result: WFields = ["hasIcon": ad.icon != nil, "hasMedia": ad.mediaContent != nil, "imageCount": ad.images.count]
        result["headline"] = ad.headline
        result["body"] = ad.body
        result["advertiser"] = ad.advertiser
        result["callToAction"] = ad.callToAction
        result["price"] = ad.price
        result["store"] = ad.store
        result["rating"] = ad.rating
        return result
    }

    func destroy() {
        guard live else { return }
        sdk.slots[options.id] = nil
        loadTimeout?.cancel()
        endPresentation()
        overlay?.removeFromSuperview()
        overlay = nil
        banner?.destroy()
        native?.destroy()
        loader?.destroy()
        loader = nil // WANativeAdLoader holds its delegate strongly.
        manager?.destroy()
        manager = nil
        fullscreen?.destroy()
        var result: WFields = ["slot": options.id, "format": options.format]
        result["htmlId"] = options.htmlId
        Wortise.emit("destroyed", result)
    }

    private func endPresentation() {
        requested = false
        shown = false
        showTimeout?.cancel()
        if sdk.presenting === self { sdk.presenting = nil }
        if enginePaused {
            enginePaused = false
            JasperNative.resumeEngine()
        }
    }

    private func dispatch(_ action: @escaping (WSlot) -> Void) {
        JasperNative.run(onMainThread: { [weak self] in
            guard let self = self, self.live else { return }
            action(self)
        })
    }

    private func event(_ type: String) { Wortise.emit(type, state()) }
    private func simple(_ type: String) { dispatch { $0.event(type) } }

    private func loadedAd() {
        dispatch { slot in
            slot.loadTimeout?.cancel()
            slot.loading = false
            slot.loaded = true
            if slot.options.autoReload { slot.closed = false }
            slot.sdk.cooldowns[slot.options.unit] = nil
            if let banner = slot.banner {
                if banner.adWidth > 0 { slot.overlay?.width?.constant = banner.adWidth }
                if banner.adHeight > 0 { slot.overlay?.height?.constant = banner.adHeight }
                slot.overlay?.superview?.layoutIfNeeded()
            }
            slot.event("loaded")
        }
    }

    private func shownAd() {
        dispatch { slot in
            if slot.shown || slot.consumed { return }
            for other in slot.sdk.slots.values { other.invalidateHtml() }
            slot.showTimeout?.cancel()
            slot.sdk.presenting = slot
            slot.requested = false
            slot.shown = true
            slot.loaded = false
            slot.closed = false
            if !slot.enginePaused {
                slot.enginePaused = true
                JasperNative.pauseEngine()
            }
            slot.event("shown")
        }
    }

    private func dismissed() {
        dispatch { slot in
            if slot.closed { return }
            slot.closed = true
            slot.endPresentation()
            if slot.options.autoReload { slot.startLoading() }
            slot.event("dismissed")
        }
    }

    private func failed(_ phase: String, _ error: WAAdError) {
        let names: [WAAdError: String] = [.invalidParams: "INVALID_PARAMS", .loadFailed: "LOAD_FAILED",
            .noFill: "NO_FILL", .renderError: "RENDER_ERROR", .sdkNotInitialized: "SDK_NOT_INITIALIZED",
            .serverError: "SERVER_ERROR", .timeout: "TIMEOUT", .unspecified: "UNSPECIFIED"]
        dispatch { $0.fail(phase, names[error] ?? error.name, error.message) }
    }

    private func fail(_ phase: String, _ code: String, _ message: String) {
        if phase == "show" {
            closed = true
            endPresentation()
        } else {
            loading = false
            loadTimeout?.cancel()
            if banner == nil {
                sdk.cooldowns[options.unit] = ProcessInfo.processInfo.systemUptime + max(30, Double(cooldown) / 1000)
            }
        }
        loaded = false
        var e = state()
        e["phase"] = phase
        e["code"] = code
        e["message"] = message
        Wortise.emit("failed", e)
    }

    private func paid(_ data: WARevenueData) {
        recordRevenue(value: data.revenue.value, currency: data.revenue.currency,
                      precision: data.revenue.precision, source: data.source)
    }

    func recordRevenue(value: Double, currency: String?, precision: WAAdValue.Precision?, source: String?) {
        dispatch { slot in
            var revenue: WFields = ["value": value]
            revenue["currency"] = currency
            revenue["source"] = source
            switch precision {
            case .estimated?: revenue["precision"] = "estimated"
            case .precise?: revenue["precision"] = "precise"
            case .publisherDefined?: revenue["precision"] = "publisher_defined"
            default: break
            }
            var e = slot.state()
            e["revenue"] = revenue
            Wortise.emit("revenue", e)
        }
    }

    func didComplete(rewardedAd: WARewardedAd, reward: WAReward) {
        complete(success: reward.success, amount: reward.amount, label: reward.label)
    }

    func complete(success: Bool, amount: Int, label: String?) {
        dispatch { slot in
            if slot.completed { return }
            slot.completed = true
            var reward: WFields = ["success": success, "amount": amount]
            reward["label"] = label
            var e = slot.state()
            e["reward"] = reward
            Wortise.emit("completed", e)
            if success { Wortise.emit("rewarded", e) }
        }
    }

    func didLoad(nativeAd: WANativeAd) {
        JasperNative.run(onMainThread: { [weak self] in
            guard let self = self, self.live else { nativeAd.destroy(); return }
            if self.native !== nativeAd { self.native?.destroy() }
            self.native = nativeAd
            self.loadedAd()
        })
    }

    func didLoad(appOpenAd: WAAppOpenAd) { loadedAd() }
    func didFailToLoad(appOpenAd: WAAppOpenAd, error: WAAdError) { failed("load", error) }
    func didShow(appOpenAd: WAAppOpenAd) { shownAd() }
    func didFailToShow(appOpenAd: WAAppOpenAd, error: WAAdError) { failed("show", error) }
    func didDismiss(appOpenAd: WAAppOpenAd) { dismissed() }
    func didImpress(appOpenAd: WAAppOpenAd) { simple("impression") }
    func didClick(appOpenAd: WAAppOpenAd) { simple("clicked") }
    func didPayRevenue(appOpenAd: WAAppOpenAd, data: WARevenueData) { paid(data) }

    func didLoad(interstitialAd: WAInterstitialAd) { loadedAd() }
    func didFailToLoad(interstitialAd: WAInterstitialAd, error: WAAdError) { failed("load", error) }
    func didShow(interstitialAd: WAInterstitialAd) { shownAd() }
    func didFailToShow(interstitialAd: WAInterstitialAd, error: WAAdError) { failed("show", error) }
    func didDismiss(interstitialAd: WAInterstitialAd) { dismissed() }
    func didImpress(interstitialAd: WAInterstitialAd) { simple("impression") }
    func didClick(interstitialAd: WAInterstitialAd) { simple("clicked") }
    func didPayRevenue(interstitialAd: WAInterstitialAd, data: WARevenueData) { paid(data) }

    func didLoad(rewardedAd: WARewardedAd) { loadedAd() }
    func didFailToLoad(rewardedAd: WARewardedAd, error: WAAdError) { failed("load", error) }
    func didShow(rewardedAd: WARewardedAd) { shownAd() }
    func didFailToShow(rewardedAd: WARewardedAd, error: WAAdError) { failed("show", error) }
    func didDismiss(rewardedAd: WARewardedAd) { dismissed() }
    func didImpress(rewardedAd: WARewardedAd) { simple("impression") }
    func didClick(rewardedAd: WARewardedAd) { simple("clicked") }
    func didPayRevenue(rewardedAd: WARewardedAd, data: WARevenueData) { paid(data) }

    func didLoad(bannerAd: WABannerAd) { loadedAd() }
    func didFailToLoad(bannerAd: WABannerAd, error: WAAdError) { failed("load", error) }
    func didImpress(bannerAd: WABannerAd) { simple("impression") }
    func didClick(bannerAd: WABannerAd) { simple("clicked") }
    func didPayRevenue(bannerAd: WABannerAd, data: WARevenueData) { paid(data) }

    func didFailToLoad(nativeAd error: WAAdError) { failed("load", error) }
    func didImpress(nativeAd: WANativeAd) { simple("impression") }
    func didClick(nativeAd: WANativeAd) { simple("clicked") }
    func didPayRevenue(nativeAd: WANativeAd, data: WARevenueData) { paid(data) }
}
