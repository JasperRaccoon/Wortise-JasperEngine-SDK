import UIKit
import WortiseSDK

struct WOptions: Equatable {
    let id, format, unit, position, size, agent: String
    let managed, autoReload, collapsible: Bool
    let refresh, width, maxHeight, margin: Int

    init(_ q: WRequest, testing: Bool) throws {
        try wCheck(q.fields["mockOutcome"] == nil, "mock_disabled", "Mock outcomes are editor only")
        id = try q.string("slot")
        format = try q.string("format")
        try wCheck(["appOpen", "interstitial", "rewarded", "banner", "native"].contains(format),
                   "bad_args", "Unknown format")
        let demo = "test-" + (format == "appOpen" ? "app-open" : format)
        unit = try q.string("adUnitId", testing ? demo : nil)
        try wCheck(!unit.hasPrefix("test-") || (testing && unit == demo), "bad_args", "Mismatched test unit or mode")
        position = try q.string("position", "bottom")
        try wCheck(["topLeft", "top", "topRight", "center", "bottomLeft", "bottom", "bottomRight"]
            .contains(position), "bad_args", "Invalid position")
        size = try q.string("size", "adaptive")
        try wCheck(["adaptive", "inline", "banner", "largeBanner", "mediumRectangle", "leaderboard",
                    "height50", "height90", "height250", "height280", "custom", "matchView"].contains(size),
                   "bad_args", "Invalid banner size")
        managed = try q.flag("managed")
        autoReload = try q.flag("autoReload", managed)
        try wCheck(format == "appOpen" || !(managed || autoReload), "bad_args", "App Open option")
        collapsible = try q.flag("collapsible")
        try wCheck(!collapsible || (format == "banner" && size == "adaptive" && position != "center"),
                   "bad_args", "Collapsible requires anchored adaptive banner")
        refresh = try q.number("refreshSeconds", -1, 0...120)
        try wCheck(refresh <= 0 || refresh >= 30, "bad_args", "Refresh must be 0 or 30 to 120 seconds")
        width = try q.number("width", 0, 1...4096)
        maxHeight = try q.number("height", 0, 1...4096)
        try wCheck(!(size == "custom" || size == "matchView") || (width > 0 && maxHeight > 0),
                   "bad_args", "Provide width and height")
        margin = try q.number("margin", 0, 0...4096)
        agent = try q.string("agent", "")
    }

    var edge: String {
        position.hasPrefix("top") ? "top" : position.hasPrefix("bottom") ? "bottom" : "center"
    }

    func adSize(_ availableWidth: CGFloat) throws -> WAAdSize {
        let w = width > 0 ? CGFloat(width) : availableWidth
        try wCheck(w <= availableWidth, "bad_args", "Banner wider than safe area")
        let selected: WAAdSize
        switch size {
        case "adaptive": selected = .getAnchoredAdaptiveBannerAdSize(width: w)
        case "inline": selected = .getInlineAdaptiveBannerAdSize(width: w, maxHeight: CGFloat(maxHeight))
        case "height50": selected = .height50
        case "height90": selected = .height90
        case "height250": selected = .height250
        case "height280": selected = .height280
        case "matchView": selected = .matchView
        case "custom": selected = WAAdSize(width: w, height: CGFloat(maxHeight))
        case "banner": selected = WAAdSize(width: 320, height: 50)
        case "largeBanner": selected = WAAdSize(width: 320, height: 100)
        case "mediumRectangle": selected = WAAdSize(width: 300, height: 250)
        case "leaderboard": selected = WAAdSize(width: 728, height: 90)
        default: throw WFailure("bad_args", "Unknown size")
        }
        try wCheck(selected.width <= availableWidth, "bad_args", "Banner wider than safe area")
        return selected
    }
}

// Pin only the ad's actual bounds. A full-screen transparent overlay would swallow game input.
final class WOverlay: UIView {
    var changed: (() -> Void)?
    var width: NSLayoutConstraint?
    var height: NSLayoutConstraint?
    private var lastFrame = CGRect.null
    private var lastInsets: UIEdgeInsets?

    init(_ content: UIView, root: UIView, options: WOptions, size: CGSize? = nil) {
        super.init(frame: .zero)
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(self)
        addSubview(content)
        let guide = root.safeAreaLayoutGuide
        let margin = CGFloat(options.margin)
        let edge: NSLayoutConstraint
        switch options.edge {
        case "top": edge = topAnchor.constraint(equalTo: guide.topAnchor, constant: margin)
        case "bottom": edge = bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -margin)
        default: edge = centerYAnchor.constraint(equalTo: guide.centerYAnchor)
        }
        let horizontal: NSLayoutConstraint
        if options.position.hasSuffix("Left") { horizontal = leftAnchor.constraint(equalTo: guide.leftAnchor) }
        else if options.position.hasSuffix("Right") { horizontal = rightAnchor.constraint(equalTo: guide.rightAnchor) }
        else { horizontal = centerXAnchor.constraint(equalTo: guide.centerXAnchor) }
        NSLayoutConstraint.activate([
            horizontal, edge,
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        if let size = size {
            width = widthAnchor.constraint(equalToConstant: size.width)
            width?.isActive = true
            height = heightAnchor.constraint(equalToConstant: size.height)
            height?.isActive = true
        } else {
            widthAnchor.constraint(equalTo: guide.widthAnchor).isActive = true
        }
        root.layoutIfNeeded()
    }

    required init?(coder: NSCoder) { nil }

    // Auto Layout can update just the position when the safe area changes.
    override var center: CGPoint { didSet { notifyLayout() } }
    override var frame: CGRect { didSet { notifyLayout() } }
    override func layoutSubviews() {
        super.layoutSubviews()
        notifyLayout()
    }

    private func notifyLayout() {
        guard let changed = changed, let root = superview, !bounds.isEmpty,
              frame != lastFrame || root.safeAreaInsets != lastInsets else { return }
        lastFrame = frame
        lastInsets = root.safeAreaInsets
        changed()
    }
}

func wortiseNativeCard() -> WANativeAdView {
    let card = WANativeAdView(frame: .zero)
    card.backgroundColor = .white
    func label(_ size: CGFloat, _ lines: Int = 1) -> UILabel {
        let item = UILabel()
        item.font = .systemFont(ofSize: size)
        item.textColor = .black
        item.numberOfLines = lines
        return item
    }
    let badge = label(12)
    badge.text = " Ad "
    badge.backgroundColor = UIColor(red: 0.9, green: 0.94, blue: 1, alpha: 1)
    badge.setContentCompressionResistancePriority(.required, for: .horizontal)
    let icon = UIImageView()
    icon.contentMode = .scaleAspectFit
    let headline = label(16, 2)
    headline.font = .boldSystemFont(ofSize: 16)
    let advertiser = label(12)
    let title = UIStackView(arrangedSubviews: [headline, advertiser])
    title.axis = .vertical
    let choices = label(12)
    let row = UIStackView(arrangedSubviews: [badge, icon, title, choices])
    row.alignment = .center
    row.spacing = 6
    let media = UIView()
    let body = label(14, 3)
    let button = UIButton(type: .system)
    button.isUserInteractionEnabled = false // The SDK handles clicks on the registered assets.
    let content = UIStackView(arrangedSubviews: [row, media, body, button])
    content.axis = .vertical
    content.spacing = 4
    content.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(content)
    NSLayoutConstraint.activate([
        icon.widthAnchor.constraint(equalToConstant: 36), icon.heightAnchor.constraint(equalToConstant: 36),
        choices.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
        choices.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
        media.heightAnchor.constraint(equalToConstant: 140), button.heightAnchor.constraint(equalToConstant: 44),
        content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
        content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
        content.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
        content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8)
    ])
    card.headlineLabel = headline
    card.iconImageView = icon
    card.bodyLabel = body
    card.callToActionButton = button
    card.mediaContainer = media
    card.optionsContainer = choices
    card.advertiserLabel = advertiser
    return card
}
