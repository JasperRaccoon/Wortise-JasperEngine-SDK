import UIKit
import WortiseSDK

@main final class Runner: UIResponder, UIApplicationDelegate {}
final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        self.window = window
        window.makeKeyAndVisible()
        JasperNative.dispatchInit()
    }
}

extension Scene {
    func sceneDidBecomeActive(_ scene: UIScene) {
        DispatchQueue.main.async {
            let outcome: String
            do {
                try self.runTests()
                outcome = "PASS iOS bridge, 5 formats, callbacks and cleanup"
            } catch let error as WFailure { outcome = "FAIL " + error.code + " " + error.message }
            catch { outcome = "FAIL unexpected test error" }
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? outcome.write(to: url.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        }
    }

    private func check(_ condition: Bool, _ label: String) throws {
        if !condition { throw WFailure("assertion", label) }
    }

    private func call(_ op: String, _ fields: WFields = [:]) -> [AnyHashable:Any] {
        var request = fields
        request["op"] = op
        let call = testCall(request)
        Wortise.invoke([request], call: call)
        return testResult()
    }

    private func slot(_ format: String, _ fields: WFields = [:]) throws -> WSlot {
        var request = fields
        request["slot"] = format
        request["format"] = format
        let slot = WSlot(try WOptions(WRequest(fields: request), testing: true))
        Wortise.shared.slots[format] = slot
        try slot.create()
        return slot
    }

    private func count(_ type: String) -> Int {
        testEvents().filter { ($0["type"] as? String) == type }.count
    }

    private func runTests() throws {
        try check(jasperNativeIsPluginClass(Wortise.self), "protocol")
        let delegateCount = testDelegates(WSlot.self)
        try check(delegateCount == 35, "delegate coverage " + String(delegateCount))
        try check(Wortise.responds(to: NSSelectorFromString("invoke:call:")), "selector")
        let status = call("status")["value"] as? WFields
        try check(status?["ready"] as? Bool == false && status?["sdkReady"] as? Bool == false && status?["test"] as? Bool == true
            && status?["mock"] as? Bool == false, "status")
        try check(call("initialize", ["appKey": ""])["code"] as? String == "bad_args", "key")
        try check(call("initialize", ["appKey": "editor", "mock": true])["code"] as? String == "mock_disabled", "mock refused")
        try check(call("getUserData")["code"] as? String == "unsupported", "user data disabled")
        try check(call("wait")["code"] as? String == "not_initialized", "wait")
        try check(call("requestConsent")["code"] as? String == "not_initialized", "privacy gate")
        try check(call("requestTracking")["code"] as? String == "not_initialized", "ATT gate")
        try check(call("requestLocation")["code"] as? String == "unsupported", "location")
        try check(call("load")["code"] as? String == "not_initialized", "load gate")
        try check(call("isLoaded", ["slot": "missing"])["value"] as? Bool == false, "missing")
        try check(call("destroy", ["slot": "missing"])["value"] as? Bool == true, "destroy")
        try check(call("isDestroyed", ["slot": "missing"])["value"] as? Bool == true, "released slot")
        try check(call("show", ["slot": "missing"])["code"] as? String == "unknown_slot", "show")
        try check((call("getConsent")["value"] as? WFields)?["finished"] as? Bool == false, "CMP")
        guard let controller = JasperNative.viewController else { throw WFailure("no_view", "No root") }
        let initial = controller.view.subviews.count
        do {
            _ = try slot("banner", ["size": "inline", "collapsible": true])
            throw WFailure("validation", "Invalid size accepted")
        } catch let error as WFailure where error.code == "bad_args" {}

        let b = try slot("banner", ["position": "top", "refreshSeconds": 30])
        guard let banner = b.banner else { throw WFailure("missing", "No banner") }
        try check((b.state()["widthPx"] as? Int ?? 0) > 0, "safe area width")
        try b.setRefresh(0)
        try check(b.state()["autoRefreshEnabled"] as? Bool == false, "refresh disabled")
        try b.setRefresh(90)
        try check(b.state()["refreshSeconds"] as? Double == 90, "refresh seconds")
        b.didLoad(bannerAd: banner)
        try check(b.available && !b.destroyed, "banner loaded")
        try check(try b.show(controller, tryOnly: false), "banner show")
        let layouts = count("layout")
        let baseline = b.state()["insetPx"] as? Int ?? 0
        for inset in [CGFloat(9), CGFloat(18)] {
            controller.additionalSafeAreaInsets.top = inset
            controller.view.layoutIfNeeded()
            try check((b.state()["insetPx"] as? Int ?? 0) > baseline, "inset update")
        }
        try check(count("layout") >= layouts + 2, "layout events on inset change")
        controller.additionalSafeAreaInsets = .zero
        controller.view.layoutIfNeeded()
        b.didImpress(bannerAd: banner)
        try b.hide()
        b.destroy()
        try check(b.destroyed && !b.available, "destroyed state")
        b.didLoad(bannerAd: banner)
        try check(count("loaded") == 1 && count("hidden") == 1, "stale banner")
        try check(controller.view.subviews.count == initial, "views released")

        let r = try slot("rewarded")
        let reward = WARewardedAd(adUnitId: "test-rewarded")
        r.didShow(rewardedAd: reward)
        r.didShow(rewardedAd: reward)
        try check(testBalance() == 1, "pause once")
        r.didDismiss(rewardedAd: reward)
        try check(testBalance() == 0 && count("rewarded") == 0, "dismissal does not reward")
        r.complete(success: true, amount: 2, label: "coin")
        r.complete(success: true, amount: 2, label: "coin")
        try check(count("rewarded") == 1 && count("completed") == 1, "late duplicate reward")
        reward.destroy()
        r.destroy()
        let r2 = try slot("rewarded")
        r2.complete(success: false, amount: 0, label: nil)
        try check(count("rewarded") == 1 && count("completed") == 2, "unsuccessful completion")
        r2.destroy()

        let i = try slot("interstitial")
        let interstitial = WAInterstitialAd(adUnitId: "test-interstitial")
        i.didShow(interstitialAd: interstitial)
        i.didFailToShow(interstitialAd: interstitial, error: .renderError)
        try check(testBalance() == 0 && count("failed") == 1, "show failure")
        interstitial.destroy()
        i.destroy()
        let open = try slot("appOpen")
        let appOpen = WAAppOpenAd(adUnitId: "test-app-open")
        open.didFailToLoad(appOpenAd: appOpen, error: .noFill)
        try check(open.cooldown > 0, "cooldown")
        appOpen.destroy()
        open.destroy()

        let n = try slot("native")
        let ad = WANativeAd()
        ad.headline = "Test"
        n.didLoad(nativeAd: ad)
        try check(try n.assets()["headline"] as? String == "Test", "native metadata")
        try check(try n.show(controller, tryOnly: false), "native render")
        try n.hide()
        n.destroy()
        try check(Wortise.shared.slots.isEmpty && count("destroyed") == 6 && testBalance() == 0, "cleanup")
        try check(controller.view.subviews.count == initial, "native view released")
        for size in ["banner", "mediumRectangle", "height50", "height90", "height250", "height280",
                     "inline", "custom", "matchView", "largeBanner"] {
            let extra = try slot("banner", ["position": "bottomRight", "size": size, "width": 320, "height": 100])
            extra.destroy()
        }
        let manager = try slot("appOpen", ["managed": true])
        manager.destroy()
        let replacement = try slot("appOpen", ["managed": true])
        try check(!replacement.destroyed, "manager recreated after consent")
        replacement.destroy()
        try check(Wortise.shared.slots.isEmpty && controller.view.subviews.count == initial, "extra formats released")
        try checkCallbacks()
    }

    // WAReward and WARevenueData have no public initializers. Exercise the same
    // value mapping the typed delegates call, without generating billable events.
    private func checkCallbacks() throws {
        var seen = 0
        func expect(_ s: WSlot, _ name: String, _ phase: String? = nil, _ action: () -> Void) throws {
            let before = testEvents().count
            action()
            let event = testEvents().last
            try check(testEvents().count > before && event?["type"] as? String == name
                && event?["format"] as? String == s.options.format && event?["slot"] as? String == s.options.id
                && event?["phase"] as? String == phase, s.options.format + " " + name)
            seen += 1
        }
        func finish(_ s: WSlot) throws {
            try expect(s, "revenue") {
                s.recordRevenue(value: 0.125, currency: "EUR", precision: .publisherDefined, source: "test")
            }
            let data = testEvents().last?["revenue"] as? WFields
            try check(data?["precision"] as? String == "publisher_defined"
                && data?["value"] as? Double == 0.125 && data?["currency"] as? String == "EUR", "revenue")
            s.destroy()
        }
        let a = try slot("appOpen")
        let open = WAAppOpenAd(adUnitId: "test-app-open")
        try expect(a, "failed", "load") { a.didFailToLoad(appOpenAd: open, error: .noFill) }
        try expect(a, "loaded") { a.didLoad(appOpenAd: open) }
        try expect(a, "shown") { a.didShow(appOpenAd: open) }
        try expect(a, "impression") { a.didImpress(appOpenAd: open) }
        try expect(a, "clicked") { a.didClick(appOpenAd: open) }
        try expect(a, "dismissed") { a.didDismiss(appOpenAd: open) }
        try expect(a, "failed", "show") { a.didFailToShow(appOpenAd: open, error: .renderError) }
        try finish(a)
        open.destroy()
        let i = try slot("interstitial")
        let interstitial = WAInterstitialAd(adUnitId: "test-interstitial")
        try expect(i, "failed", "load") { i.didFailToLoad(interstitialAd: interstitial, error: .noFill) }
        try expect(i, "loaded") { i.didLoad(interstitialAd: interstitial) }
        try expect(i, "shown") { i.didShow(interstitialAd: interstitial) }
        try expect(i, "impression") { i.didImpress(interstitialAd: interstitial) }
        try expect(i, "clicked") { i.didClick(interstitialAd: interstitial) }
        try expect(i, "dismissed") { i.didDismiss(interstitialAd: interstitial) }
        try expect(i, "failed", "show") { i.didFailToShow(interstitialAd: interstitial, error: .renderError) }
        try finish(i)
        interstitial.destroy()
        let r = try slot("rewarded")
        let rewarded = WARewardedAd(adUnitId: "test-rewarded")
        try expect(r, "failed", "load") { r.didFailToLoad(rewardedAd: rewarded, error: .noFill) }
        try expect(r, "loaded") { r.didLoad(rewardedAd: rewarded) }
        try expect(r, "shown") { r.didShow(rewardedAd: rewarded) }
        try expect(r, "impression") { r.didImpress(rewardedAd: rewarded) }
        try expect(r, "clicked") { r.didClick(rewardedAd: rewarded) }
        try expect(r, "rewarded") { r.complete(success: true, amount: 1, label: "token") }
        try expect(r, "dismissed") { r.didDismiss(rewardedAd: rewarded) }
        try expect(r, "failed", "show") { r.didFailToShow(rewardedAd: rewarded, error: .renderError) }
        try finish(r)
        rewarded.destroy()
        let b = try slot("banner")
        guard let banner = b.banner else { throw WFailure("missing", "No banner") }
        try expect(b, "failed", "load") { b.didFailToLoad(bannerAd: banner, error: .noFill) }
        try expect(b, "loaded") { b.didLoad(bannerAd: banner) }
        try expect(b, "impression") { b.didImpress(bannerAd: banner) }
        try expect(b, "clicked") { b.didClick(bannerAd: banner) }
        try finish(b)
        let n = try slot("native")
        let native = WANativeAd()
        try expect(n, "failed", "load") { n.didFailToLoad(nativeAd: .noFill) }
        try expect(n, "loaded") { n.didLoad(nativeAd: native) }
        try expect(n, "impression") { n.didImpress(nativeAd: native) }
        try expect(n, "clicked") { n.didClick(nativeAd: native) }
        try finish(n)
        try check(seen == 35 && testBalance() == 0 && Wortise.shared.slots.isEmpty, "callback coverage")
    }
}
