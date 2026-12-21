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
                outcome = "PASS iOS bridge, 5 formats, HTML placement, callbacks and cleanup"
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
        let privacy = call("getConsent")["value"] as? WFields
        try check(privacy?["finished"] as? Bool == false && privacy?["canRequestAds"] as? Bool == false
                  && privacy?["privacyOptionsRequired"] is Bool && privacy?["consentStatus"] is String
                  && privacy?["tracking"] is String, "UMP / ATT before initialization")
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
        try check(testBalance() == 0 && count("rewarded") == 0 && r.awaitingReward, "dismissal does not reward")
        r.complete(success: true, amount: 2, label: "coin")
        r.complete(success: true, amount: 2, label: "coin")
        try check(count("rewarded") == 1 && count("completed") == 1 && !r.awaitingReward, "late duplicate reward")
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
        do {
            try open.checkCooldown()
            throw WFailure("validation", "cooldown ignored")
        } catch let error as WFailure where error.code == "cooldown" {
            try check((error.cooldown ?? 0) > 0, "cooldown delay")
        }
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
        try checkHtml(controller)
        try checkCallbacks()
    }

    private func checkHtml(_ controller: UIViewController) throws {
        let root = controller.view!
        let initial = root.subviews.count
        let scale = root.window!.screen.scale
        func px(_ n: CGFloat) -> Int { Int(round(n * scale)) }
        let sw = px(root.bounds.width), sh = px(root.bounds.height)
        let w = px(300), h = px(250)
        let x = (sw-w)/2, y = (sh-h)/2
        var box: WFields = ["htmlId": "a", "visible": true, "xPx": x, "yPx": y,
                            "widthPx": w, "heightPx": h, "screenWidthPx": sw, "screenHeightPx": sh]
        do {
            _ = try slot("interstitial", ["htmlId": "a"])
            throw WFailure("validation", "HTML accepts fullscreen")
        } catch let error as WFailure where error.code == "bad_args" {}
        let ad = try slot("banner", ["size": "mediumRectangle", "htmlId": "a"])
        guard let banner = ad.banner, let host = banner.superview else { throw WFailure("missing", "No HTML banner") }
        ad.didLoad(bannerAd: banner)
        try check(host.isHidden, "HTML starts hidden")
        do {
            _ = try ad.show(controller, tryOnly: false)
            throw WFailure("validation", "HTML visible without geometry")
        } catch let error as WFailure where error.code == "unsupported" {}
        let shown = count("shown")
        func move(_ fields: WFields) throws -> String {
            let result = try ad.place(WRequest(fields: fields))
            return result["placement"] as? String ?? ""
        }
        try check(try move(box) == "visible", "HTML banner")
        try check(!host.isHidden && px(host.frame.minX) == x && px(host.frame.minY) == y
                  && px(host.bounds.width) == w && px(host.bounds.height) == h, "exact HTML bounds")
        for i in 1...30 {
            box["yPx"] = y - i
            _ = try move(box)
        }
        try check(count("shown") == shown + 1 && px(host.frame.minY) == y-30 && ad.available, "scroll without reloading")
        try check(ad.state()["yPx"] as? Int == y-30 && ad.state()["position"] as? String == "html", "HTML state")
        box["widthPx"] = w-1
        try check(try move(box) == "too_small" && host.isHidden, "never shrink creative")
        box["widthPx"] = w
        box["screenHeightPx"] = sh+5
        try check(try move(box) == "viewport", "rotation race")
        box["screenHeightPx"] = sh
        box["yPx"] = 0
        controller.additionalSafeAreaInsets.top = 20
        root.layoutIfNeeded()
        try check(try move(box) == "unsafe", "insets enforced")
        controller.additionalSafeAreaInsets = .zero
        root.layoutIfNeeded()
        box["yPx"] = y
        try check(try move(box) == "visible", "safe again")
        try check(call("place", ["slot":"banner", "visible":false, "htmlId":"old"])["code"] as? String == "unknown_slot",
                  "stale command")
        try check(call("destroy", ["slot":"banner", "htmlId":"old"])["value"] as? Bool == true
                  && ad.available && !host.isHidden, "stale command cannot destroy current slot")
        let card = try slot("native", ["htmlId":"b"])
        let native = WANativeAd()
        native.headline = "Local fixture"
        card.didLoad(nativeAd: native)
        var area: WFields = ["htmlId":"b", "visible":true, "xPx":x, "yPx":px(88),
                             "widthPx":w, "heightPx":sh-px(176), "screenWidthPx":sw, "screenHeightPx":sh]
        func placeCard() throws -> String {
            let result = try card.place(WRequest(fields: area))
            return result["placement"] as? String ?? ""
        }
        try check(try placeCard() == "overlap", "avoid overlay overlap")
        try check(call("place", ["slot":"banner", "htmlId":"a", "visible":false])["code"] == nil && host.isHidden,
                  "hide via the bridge")
        try check(call("place", ["slot":"banner", "htmlId":"a", "visible":true])["code"] as? String == "not_initialized",
                  "HTML placement uses the initialization gate")
        try check(try placeCard() == "visible", "HTML Native rendered")
        let height = card.state()["heightPx"] as? Int ?? 0
        guard let cardView = root.subviews.last?.subviews.first as? WANativeAdView else {
            throw WFailure("missing", "No HTML native card")
        }
        // The text-only fixture has no media. Check the actual size after rendering.
        try check(height > 0 && height == px(cardView.bounds.height) && px(cardView.bounds.width) == w
                  && card.state()["widthPx"] as? Int == w, "intrinsic native size \(height) \(cardView.bounds)")
        area["heightPx"] = height - 1
        try check(try placeCard() == "too_small", "short card")
        area["heightPx"] = height
        try check(try placeCard() == "visible", "exact card")
        area["widthPx"] = w-12
        area["heightPx"] = sh-px(176)
        try check(try placeCard() == "visible" && card.state()["widthPx"] as? Int == w-12, "resize without re-render")
        card.destroy()
        ad.destroy()
        try check(root.subviews.count == initial && Wortise.shared.slots.isEmpty, "HTML cleanup")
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
