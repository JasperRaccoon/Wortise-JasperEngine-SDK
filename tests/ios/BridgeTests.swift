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
        try check(status?["ready"] as? Bool == false && status?["test"] as? Bool == true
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
        try check(b.available, "banner loaded")
        try check(try b.show(controller, tryOnly: false), "banner show")
        b.didImpress(bannerAd: banner)
        try b.hide()
        b.destroy()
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
        try check(Wortise.shared.slots.isEmpty && controller.view.subviews.count == initial, "extra formats released")
    }
}
