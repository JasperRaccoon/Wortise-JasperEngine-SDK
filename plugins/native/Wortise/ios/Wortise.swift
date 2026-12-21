import UIKit
import AppTrackingTransparency
import UserMessagingPlatform
import WortiseSDK

typealias WFields = [String: Any]

struct WFailure: Error {
    let code: String
    let message: String
    let cooldown: Int?
    init(_ code: String, _ message: String, cooldown: Int? = nil) {
        self.code = code
        self.message = message
        self.cooldown = cooldown
    }
}

func wCheck(_ condition: Bool, _ code: String, _ message: String) throws {
    if !condition { throw WFailure(code, message) }
}

struct WRequest {
    let fields: WFields

    func string(_ name: String, _ fallback: String? = nil) throws -> String {
        if fields[name] == nil, let fallback = fallback { return fallback }
        guard let value = fields[name] as? String,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WFailure("bad_args", "Expected " + name)
        }
        return value
    }

    func flag(_ name: String, _ fallback: Bool = false) throws -> Bool {
        guard let value = fields[name] else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw WFailure("bad_args", "Expected boolean " + name)
        }
        return number.boolValue
    }

    func number(_ name: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
        guard let value = fields[name] else { return fallback }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue == Double(n.intValue), range.contains(n.intValue) else {
            throw WFailure("bad_args", "Invalid " + name)
        }
        return n.intValue
    }
}

// One app-scoped controller owns the weak Wortise delegates through their slots.
@objc(Wortise) public final class Wortise: NSObject, JasperNativePlugin, JasperLifecycleObserver, WAConsentDelegate {
    static let shared = Wortise()
    var slots: [String: WSlot] = [:]
    var cooldowns: [String: TimeInterval] = [:]
    weak var presenting: WSlot?
    private var key: String?
    private var rating = ""
    private var level = ""
    private var test = true
    private var child = false
    private var ready = false
    private var waiters: [JasperNativeCall] = []
    private var consentFinished = false
    private var prompt: JasperNativeCall?

    @objc public static func jasperInit() {
        JasperNative.add(shared)
    }

    @objc public func applicationWillTerminate() { clear() }
    @objc public func applicationWillResignActive() {
        for slot in slots.values { slot.invalidateHtml() }
    }

    @objc(invoke:call:) public static func invoke(_ args: [Any], call: JasperNativeCall) {
        JasperNative.run(onMainThread: {
            guard !call.isCancelled else { return }
            guard let fields = args.first as? WFields, fields["invalid"] == nil else {
                call.reject("bad_args", message: "Expected options")
                return
            }
            do {
                try shared.run(WRequest(fields: fields), call)
            } catch {
                let reason = error as? WFailure ?? WFailure("sdk_error", "Wortise command failed")
                var e: WFields = ["code": reason.code, "message": reason.message]
                e["slot"] = fields["slot"] as? String
                e["op"] = fields["op"] as? String
                e["cooldownRemainingMs"] = reason.cooldown
                emit("error", e)
                call.reject(reason.code, message: reason.message)
            }
        })
    }

    static func emit(_ type: String, _ fields: WFields) {
        var e = fields
        e["type"] = type
        JasperNative.emit("Wortise", event: "event", payload: e)
    }

    private func run(_ q: WRequest, _ call: JasperNativeCall) throws {
        let op = try q.string("op")
        switch op {
        case "status": call.resolve(status())
        case "initialize": try initialize(q, call)
        case "wait":
            try wCheck(key != nil, "not_initialized", "Initialize first")
            if ready { call.resolve(status()); return }
            waiters.removeAll { $0.isCancelled }
            waiters.append(call)
            WortiseAds.shared.wait { DispatchQueue.main.async { self.initialized() } }
        case "requestConsent": try requestConsent(q, call)
        case "requestTracking": try requestTracking(call)
        case "requestLocation": throw WFailure("unsupported", "Android only")
        case "getUserData", "setUserData", "clearUserData", "addEmail":
            throw WFailure("unsupported", "The Wortise data manager is Android only")
        case "getConsent": call.resolve(consent())
        case "destroyAll":
            try wCheck(presenting == nil, "busy", "Dismiss fullscreen ad first")
            clear()
            call.resolve(true)
        case "load":
            try gate()
            try load(q, call)
        default:
            let id = try q.string("slot")
            let current = slots[id]
            if op == "isLoaded" { call.resolve(current?.available ?? false); return }
            if op == "isDestroyed" { call.resolve(current?.destroyed ?? true); return }
            if op == "destroy" {
                if let slot = current {
                    if q.fields["htmlId"] != nil, try q.string("htmlId") != slot.options.htmlId {
                        call.resolve(true)
                        return
                    }
                    try wCheck(slot !== presenting, "busy", "Dismiss fullscreen ad first")
                    slot.destroy()
                }
                call.resolve(true)
                return
            }
            guard let slot = current else { throw WFailure("unknown_slot", "Load this slot first") }
            switch op {
            case "state": call.resolve(slot.state())
            case "assets": call.resolve(try slot.assets())
            case "place":
                try wCheck(try q.string("htmlId") == slot.options.htmlId, "unknown_slot", "Binding has ended")
                if try q.flag("visible") {
                    do {
                        try gate()
                        _ = try controller()
                        try wCheck(JasperNative.window?.rootViewController?.presentedViewController == nil,
                                   "busy", "Wait for the game view")
                    } catch {
                        slot.invalidateHtml()
                        throw error
                    }
                }
                call.resolve(try slot.place(q))
            case "show", "tryToShow":
                try gate()
                let presenter = try controller()
                call.resolve(try slot.show(presenter, tryOnly: op == "tryToShow"))
            case "hide":
                try wCheck(slot.options.htmlId == nil, "unsupported", "Use the HTML binding's setVisible")
                try slot.hide()
                call.resolve(true)
            case "setRefresh":
                try slot.setRefresh(q.number("refreshSeconds", -1, 0...120))
                call.resolve(true)
            case "pause", "resume": throw WFailure("unsupported", "Android banner only")
            default: throw WFailure("bad_args", "Unknown operation")
            }
        }
    }

    private func controller() throws -> UIViewController {
        guard presenting == nil, prompt == nil, UIApplication.shared.applicationState == .active,
              let vc = JasperNative.viewController, vc.viewIfLoaded?.window != nil,
              vc.presentedViewController == nil, !vc.isBeingDismissed, !vc.isBeingPresented else {
            throw WFailure("busy", "Wait for an active game view")
        }
        return vc
    }

    private func gate() throws {
        try wCheck(ready, "not_initialized", "Wait for initialize")
        try wCheck(prompt == nil, "busy", "A privacy request is open")
        try wCheck(consentFinished, "consent_required", "Finish requestConsent first")
        try wCheck(ConsentInformation.shared.canRequestAds, "consent_pending", "Google UMP has not cleared ad requests")
    }

    private func status() -> WFields {
        ["platform": "ios", "version": WortiseAds.shared.version, "ready": ready,
         "initialized": WortiseAds.shared.isInitialized, "sdkReady": WortiseAds.shared.isReady,
         "test": test, "childDirected": child,
         "maxAdContentRating": rating, "consentFinished": consentFinished,
         "tracking": trackingStatus(ATTrackingManager.trackingAuthorizationStatus), "mock": false]
    }

    private func initialize(_ q: WRequest, _ call: JasperNativeCall) throws {
        let assetKey = try q.string("appKey")
        try wCheck(try !q.flag("mock"), "mock_disabled", "Mock mode is editor only")
        let isChild = try q.flag("childDirected")
        let testing = try q.flag("test", true)
        let logLevel = try q.string("logLevel", "")
        let levels: [String: WortiseLog.Level] = ["debug": .debug, "info": .info, "warn": .warn, "error": .error]
        try wCheck(logLevel.isEmpty || levels[logLevel] != nil, "bad_args", "Invalid logLevel")
        let limit = try q.string("maxAdContentRating", isChild ? "G" : "")
        let ratings: [String: WAAdContentRating] = ["G": .g, "PG": .pg, "T": .t, "MA": .ma]
        try wCheck(limit.isEmpty || ratings[limit] != nil, "bad_args", "Invalid rating")
        if let key = key {
            try wCheck(key == assetKey && test == testing && child == isChild && rating == limit && level == logLevel,
                       "already_initialized", "Changing configuration requires a fresh process")
            if ready { call.resolve(status()) }
            else {
                waiters.removeAll { $0.isCancelled }
                waiters.append(call)
            }
            return
        }
        try wCheck(!WortiseAds.shared.isInitialized, "already_initialized", "SDK initialized outside plugin")
        test = testing
        child = isChild
        rating = limit
        level = logLevel
        if let configured = levels[logLevel] { WortiseLog.level = configured }
        key = assetKey
        WAAdSettings.testEnabled = testing
        WAAdSettings.childDirected = isChild
        WAAdSettings.maxAdContentRating = ratings[limit]
        waiters.append(call)
        WortiseAds.shared.initialize(assetKey: assetKey) {
            DispatchQueue.main.async { self.initialized() }
        }
    }

    private func initialized() {
        guard !ready else { return }
        ready = true
        WAConsentManager.shared.add(delegate: self)
        let value = status()
        Self.emit("initialized", value)
        for call in waiters where !call.isCancelled { call.resolve(value) }
        waiters.removeAll()
    }

    private func consent() -> WFields {
        let cmp = WAConsentManager.shared
        let info = ConsentInformation.shared
        let status: String
        switch info.consentStatus {
        case .required: status = "required"
        case .notRequired: status = "notRequired"
        case .obtained: status = "obtained"
        default: status = "unknown"
        }
        return ["finished": consentFinished, "exists": cmp.exists, "canCollectData": cmp.canCollectData,
                "canRequestAds": info.canRequestAds, "consentStatus": status,
                "privacyOptionsRequired": info.privacyOptionsRequirementStatus == .required,
                "tracking": trackingStatus(ATTrackingManager.trackingAuthorizationStatus),
                "canRequestPersonalizedAds": cmp.canRequestPersonalizedAds]
    }

    public func didConsentChange(_ data: WAConsentData) {
        DispatchQueue.main.async { Self.emit("consentChanged", self.consent()) }
    }

    private func requestConsent(_ q: WRequest, _ call: JasperNativeCall) throws {
        let force = try q.flag("force")
        let edit = try q.flag("edit")
        let keepRewards = try q.flag("keepDismissedRewards")
        try wCheck(!edit || !force, "bad_args", "Choose either edit or force")
        try wCheck(ready, "not_initialized", "Initialize first")
        let vc = try controller()
        prompt = call
        consentFinished = false
        for slot in Array(slots.values) where !keepRewards || !slot.awaitingReward { slot.destroy() }
        let completion: WAConsentRequestDelegate = { shown in
            DispatchQueue.main.async {
                guard self.prompt === call else { return }
                self.prompt = nil
                self.consentFinished = true
                var value = self.consent()
                value["shown"] = shown
                if !call.isCancelled { call.resolve(value) }
                Self.emit("consent", value)
            }
        }
        if edit {
            ConsentForm.presentPrivacyOptionsForm(from: vc) { error in completion(error == nil) }
        } else if force { WAConsentManager.shared.request(vc, completion: completion) }
        else { WAConsentManager.shared.request(ifRequired: vc, completion: completion) }
    }

    private func trackingStatus(_ status: ATTrackingManager.AuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    private func requestTracking(_ call: JasperNativeCall) throws {
        try gate()
        try wCheck(!child, "unsupported", "ATT unavailable for child-directed requests")
        let current = ATTrackingManager.trackingAuthorizationStatus
        if current != .notDetermined {
            let value = ["status": trackingStatus(current)]
            call.resolve(value)
            Self.emit("tracking", value)
            return
        }
        _ = try controller()
        guard let description = Bundle.main.object(forInfoDictionaryKey: "NSUserTrackingUsageDescription") as? String,
              !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WFailure("missing_usage_description", "Set NSUserTrackingUsageDescription before requesting ATT")
        }
        prompt = call
        ATTrackingManager.requestTrackingAuthorization { status in
            DispatchQueue.main.async {
                guard self.prompt === call else { return }
                self.prompt = nil
                let value = ["status": self.trackingStatus(status)]
                if !call.isCancelled { call.resolve(value) }
                Self.emit("tracking", value)
            }
        }
    }

    private func clear() {
        for slot in Array(slots.values) { slot.destroy() }
    }

    private func load(_ q: WRequest, _ call: JasperNativeCall) throws {
        let now = ProcessInfo.processInfo.systemUptime
        cooldowns = cooldowns.filter { $0.value > now }
        let options = try WOptions(q, testing: test)
        let old = slots[options.id]
        try wCheck(old == nil || options.htmlId == nil, "busy", "Release the previous slot before binding")
        let next = WSlot(options)
        try next.checkCooldown()
        if let old = old {
            try wCheck(old !== presenting, "busy", "Slot is showing")
            if options == old.options && !old.consumed && !old.destroyed {
                try wCheck(!old.loading && !old.available && old.banner == nil, "busy", "Ad already loading or loaded")
                try old.load()
                call.resolve(old.state())
                return
            }
        }
        if options.format == "appOpen" {
            for s in slots.values where s !== old && s.options.format == "appOpen" {
                try wCheck(!options.managed && !s.options.managed, "busy", "Use managed or manual App Open")
            }
        }
        old?.destroy()
        slots[options.id] = next
        do {
            try next.create()
            try next.load()
            call.resolve(next.state())
        } catch {
            next.destroy()
            throw error
        }
    }
}
