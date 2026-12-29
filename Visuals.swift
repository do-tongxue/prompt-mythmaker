import AppKit
import QuartzCore

extension NSColor {
    convenience init(rgb: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
    static let charcoal = NSColor(rgb: 0x3a2327)
    static let coral = NSColor(rgb: 0xffc09b)
    static let glassText = NSColor(rgb: 0xfff1e8)
    static let glassSecondary = NSColor(rgb: 0xf1ddd4)
    static let glassMuted = NSColor(rgb: 0xe8c7bc, alpha: 0.76)
}

enum Design {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let portrait = NSImage(contentsOf: Bundle.main.url(forResource: "Avatar", withExtension: "png")!)!
    static func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }
    static func reveal(_ layer: CALayer?) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.1
        fade.toValue = 1.0
        fade.duration = 0.18
        layer?.add(fade,forKey:"fade")
    }

    static func formatPrompt(_ raw: String, references: [String] = []) -> NSAttributedString {
        let visibleText = raw.replacingOccurrences(of: "\n\n", with: "\n")
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 4
        let content = NSMutableAttributedString(string: visibleText, attributes: [
            .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.glassSecondary, .paragraphStyle: style
        ])
        let first = visibleText.prefix(while: { !$0.isNewline })
        guard !first.isEmpty else { return content }
        if first.count <= 34 {
            let opener = NSMutableParagraphStyle()
            opener.lineSpacing = 4
            opener.paragraphSpacing = 8
            let size: CGFloat = first.count <= 23 ? 24 : 21
            let firstParagraph = (visibleText as NSString).paragraphRange(for: NSRange(location: 0, length: 1))
            content.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .semibold),
                                   .foregroundColor: NSColor.glassText, .paragraphStyle: opener],
                                  range: firstParagraph)
        } else if let end = first.firstIndex(where:{ "。！？".contains($0) }) {
            let sentence = first[...end]
            if sentence.count <= 36 {
                content.addAttributes([.font:NSFont.systemFont(ofSize:17,weight:.semibold),
                                       .foregroundColor:NSColor.glassText],
                                      range:NSRange(location:0,length:sentence.utf16.count))
            }
        }
        let assessmentPhrases: [String]
        if references.contains("benchmark") {
            assessmentPhrases = ["中位耗时", "中位数", "同样的条件"]
        } else if references.contains("wishPrevent") || references.contains("repro") || references.contains("prove") {
            assessmentPhrases = ["回归测试", "重复原操作", "同一路径"]
        } else {
            assessmentPhrases = []
        }
        if let phrase = assessmentPhrases.first(where: { visibleText.contains($0) }) {
            let range = (visibleText as NSString).range(of: phrase)
            content.addAttributes([.foregroundColor: NSColor(rgb: 0xd4e4b6),
                                   .underlineStyle: NSUnderlineStyle.single.rawValue,
                                   .underlineColor: NSColor(rgb: 0xb6c393, alpha: 0.75)], range: range)
        }
        return content
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class GlassSurface: FlippedView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        let material = NSVisualEffectView(frame: bounds)
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.autoresizingMask = [.width, .height]
        addSubview(material)
        let tint = Tint(frame: bounds)
        tint.autoresizingMask = [.width, .height]
        addSubview(tint)
    }
    required init?(coder: NSCoder) { fatalError() }

    private final class Tint: FlippedView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            NSGradient(colorsAndLocations:
                (NSColor(rgb: 0x3e1f29, alpha: solid ? 1 : 0.78), 0),
                (NSColor(rgb: 0x422329, alpha: solid ? 1 : 0.75), 0.52),
                (NSColor(rgb: 0x78462b, alpha: solid ? 1 : 0.68), 1)
            )?.draw(from: .zero, to: NSPoint(x: bounds.width, y: 0),
                    options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
            NSGradient(starting: NSColor(rgb: 0xffd2a7, alpha: 0.075),
                       ending: NSColor(rgb: 0x2c1320, alpha: 0.21))?
                .draw(from: .zero, to: NSPoint(x: 0, y: max(1, bounds.height)),
                      options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
        }
    }
}

final class WidgetButton: NSButton {
    enum Style { case copy, source, mic, mode }
    let style: Style
    private var hovered = false
    private var tracker: NSTrackingArea?
    var symbol = "" { didSet { needsDisplay = true } }
    var active = false { didSet { needsDisplay = true } }

    init(_ style: Style, _ title: String, _ icon: String = "") {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        symbol = icon
        isBordered = false
        focusRingType = .exterior
        setButtonType(.momentaryChange)
        font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override func updateTrackingAreas() {
        if let previous = tracker { removeTrackingArea(previous) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect], owner: self)
        addTrackingArea(next)
        tracker = next
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let hot = hovered && isEnabled
        var textColor = NSColor.glassText
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius: CGFloat = style == .copy ? 11 : 6
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        switch style {
        case .copy:
            NSColor(rgb: 0xffe5ce, alpha: isHighlighted ? 0.21 : hot ? 0.17 : 0.105).setFill()
            shape.fill()
            NSColor(rgb: 0xffe5ce, alpha: hot ? 0.40 : 0.23).setStroke()
            shape.lineWidth = 0.8
            shape.stroke()
            textColor = NSColor(rgb: 0xfbdcca)
        case .source:
            textColor = hot ? .glassText : .glassMuted
        case .mic, .mode:
            if hot { NSColor(white: 1, alpha: 0.085).setFill(); shape.fill() }
            textColor = active || style == .mic ? .coral : NSColor(white: hot ? 1 : 0.72, alpha: 1)
        }
        if !isEnabled && style != .mic { textColor = textColor.withAlphaComponent(0.43) }
        let y = bounds.midY + (isHighlighted ? 1 : 0)
        if style == .mic && !active {
            textColor.setFill()
            for (i, h) in [5, 11, 17, 10, 6].enumerated() {
                let mark = NSRect(x: bounds.midX - 8.6 + CGFloat(i) * 3.6,
                                  y: y - CGFloat(h) / 2, width: 1.9, height: CGFloat(h))
                NSBezierPath(roundedRect: mark, xRadius: 0.95, yRadius: 0.95).fill()
            }
            return
        }
        let small = style == .mode || style == .source
        let label = Design.label(title, size: small ? 12 : 14,
                                 weight: small ? .regular : .semibold, color: textColor)
        let iconSize: CGFloat = style == .mic ? 18 : style == .copy ? 16 : style == .mode ? 9 : 14
        let iconBefore = style == .copy
        let extra: CGFloat = symbol.isEmpty ? 0 : iconSize + (title.isEmpty ? 0 : (small ? 5 : 7))
        let start = round((bounds.width - label.size().width - extra) / 2)
        label.draw(at: NSPoint(x: start + (iconBefore ? extra : 0), y: round(y - label.size().height/2)))
        guard !symbol.isEmpty,
              let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: iconSize, weight: .semibold))?
                .withSymbolConfiguration(.init(paletteColors: [textColor])) else { return }
        let x = iconBefore || title.isEmpty ? start : bounds.width - start - iconSize
        let scale = iconSize / max(icon.size.width, icon.size.height)
        let w = icon.size.width * scale, h = icon.size.height * scale
        icon.draw(in: NSRect(x: x + (iconSize-w)/2, y: y-h/2, width: w, height: h), from: .zero,
                  operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

final class EntryView: NSTextView {
    var submit: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 36 || event.keyCode == 76) && !hasMarkedText() {
            if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
                insertNewline(nil)
            } else if !event.isARepeat {
                submit?()
            }
            return
        }
        super.keyDown(with:event)
    }
    var placeholder = "" { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        let text = Design.label(placeholder, size: 17, weight: .regular, color: .glassMuted)
        text.draw(in: NSRect(x: 0, y: textContainerInset.height, width: bounds.width, height: 24))
    }
}

final class ResultBackground: FlippedView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(rgb: 0x210a14, alpha: 0.19).setFill()
        bounds.fill()
        let divider = NSRect(x: 26, y: 0, width: max(0, bounds.width - 52), height: 1)
        NSGradient(starting: NSColor(rgb: 0xffe4cf, alpha: 0.14), ending: NSColor(rgb: 0xffd3a8, alpha: 0.26))?
            .draw(in: divider, angle: 0)
    }
}

/// Changing the selected mode never submits text.
final class TranslationModePicker: FlippedView {
    private let local = WidgetButton(.mode, "本地")
    private let remote = WidgetButton(.mode, "联网")
    var onSelect: ((Bool) -> Void)?
    override init(frame: NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.backgroundColor = NSColor(white:0, alpha:0.14).cgColor
        layer?.borderWidth = 0.6
        layer?.borderColor = NSColor.glassText.withAlphaComponent(0.14).cgColor
        for (i, button) in [local, remote].enumerated() {
            button.frame = NSRect(x:3 + 47*i, y:3, width:47, height:24)
            button.wantsLayer = true
            button.layer?.cornerRadius = 12
            button.layer?.masksToBounds = true
            button.target = self
            button.action = #selector(choose(_:))
            addSubview(button)
        }
        local.toolTip = "在本机翻译，文字留在本机"
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func choose(_ sender: WidgetButton) {
        if sender.isEnabled { onSelect?(sender === remote) }
    }
    func update(online:Bool, provider:String?, busy:Bool, offersSetup:Bool = false) {
        local.isEnabled = !busy
        remote.isEnabled = !busy && (provider != nil || offersSetup)
        remote.toolTip = provider.map { "提交时将原话交给" + $0 + "，可能消耗账号额度" } ?? (offersSetup ? "查看如何连接你自己的 Agent" : "本机没有可用的翻译 Agent")
        for b in [local,remote] {
            let selected = (b === remote) == online
            b.active = selected
            b.layer?.backgroundColor = selected ? NSColor.coral.withAlphaComponent(0.17).cgColor : nil
            b.setAccessibilityLabel(b.title + "翻译" + (selected ? "，已选中" : ""))
        }
    }
}
