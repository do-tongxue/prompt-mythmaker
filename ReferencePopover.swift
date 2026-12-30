import AppKit

final class ReferencePopover: NSViewController {
    private let summaries: Set<String>
    private let methods: [Reference]
    private let applications: [String: String]
    init(_ translation: Translation) {
        methods = ReferenceLibrary.get(translation.referenceIDs, fromAgent: translation.fromAgent)
        summaries = Set(translation.referenceIDs.filter { translation.fromAgent || !ReferenceLibrary.ids.contains($0) })
        applications = translation.referenceApplications ?? [:]
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let width: CGFloat = 362
        let column = FlippedView()
        var y: CGFloat = 18
        func line(_ text: String, font: NSFont, color: NSColor, gap: CGFloat) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.font = font
            label.textColor = color
            label.isSelectable = true
            let available = width - 40
            let h = ceil(label.cell!.cellSize(forBounds: NSRect(x:0,y:0,width:available,height:1000)).height)
            label.frame = NSRect(x:18, y:y, width:available, height:h+1)
            column.addSubview(label)
            y += h + gap + 1
        }
        for (index, ref) in methods.enumerated() {
            if index > 0 {
                let rule = NSBox(frame: NSRect(x:20,y:y,width:width-40,height:1))
                rule.boxType = .separator
                column.addSubview(rule)
                y += 16
            }
            line(ref.idea, font:.systemFont(ofSize:15,weight:.semibold),color:.labelColor,gap:6)
            let source = NSButton(title: ref.source + "  ↗", target:self, action:#selector(openSource(_:)))
            source.tag = index
            source.isBordered = false
            source.alignment = .left
            source.attributedTitle = Design.label(source.title, size:12.5, weight:.medium, color:.coral)
            source.toolTip = ref.address
            source.frame = NSRect(x:20,y:y,width:width-38,height:18)
            column.addSubview(source)
            y += 25
            line(summaries.contains(ref.id) ? "资料摘要 · " + ref.quote : "“" + ref.quote + "”",font:.systemFont(ofSize:13),color:.secondaryLabelColor,gap:8)
            line(applications[ref.id] ?? ref.application,font:.systemFont(ofSize:13),color:.labelColor,gap:17)
        }
        column.frame = NSRect(x:0,y:0,width:width,height:y)
        let scroll = NSScrollView(frame: NSRect(x:0,y:0,width:width,height:min(393,y)))
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = column
        scroll.appearance = NSAppearance(named:.darkAqua)
        view = scroll
        preferredContentSize = scroll.frame.size
    }

    @objc private func openSource(_ button: NSButton) {
        if let url = URL(string:methods[button.tag].address) { NSWorkspace.shared.open(url) }
    }
}
