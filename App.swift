import AppKit

@main
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "（土豆姐版）提示词翻译器"
    private static let compactHeight: CGFloat = 89
    private let window = NSWindow(contentRect: NSRect(x:0, y:0, width:728, height:App.compactHeight),
        styleMask:[.titled,.closable,.miniaturizable,.fullSizeContentView,.resizable], backing:.buffered, defer:false)
    private let root = FlippedView()
    private let glass = GlassSurface()
    private let input = EntryView()
    private let inputScroll = NSScrollView()
    private let body = NSTextView()
    private let bodyScroll = NSScrollView()
    private let background = ResultBackground()
    private let muse = MuseButton()
    private let flow = WordFlow()
    private var useLocalItem: NSMenuItem?
    private var prepared: Translation?
    private var swallowed = false
    private let modes = TranslationModePicker(frame:.zero)
    private var selectedAgent = AgentConfiguration.installed()
    private let setupHint = NSTextField(wrappingLabelWithString:"")
    private let setupCopy = WidgetButton(.copy, "复制配置提示词")
    private var setupVisible = false
    private let mic = WidgetButton(.mic,"")
    private let references = WidgetButton(.source,"参考 ···")
    private let copy = WidgetButton(.copy,"","square.on.square")
    private let clarify = WidgetButton(.copy,"补充原句","pencil")
    private var modeChoices: [NSMenuItem] = []
    private var pinItem: NSMenuItem?
    private let popover = NSPopover()
    private let dictation = Dictation()
    private var client: CodexTranslator?
    private var online = false
    private var recording = false
    private var recognizingSpeech = false
    private var afterSpeech = false
    private var running = false
    private var revision = 0
    private var copyID = 0
    private var result: Translation?
    private var resultFor = ""
    private var inputHeight: CGFloat = 24
    private var originalMinimum: CGFloat = 0
    private var naturalHeight = App.compactHeight

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        createMenu()
        window.title = appName
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = .init(width:508, height:App.compactHeight)
        window.collectionBehavior = [.fullScreenNone]
        window.tabbingMode = .disallowed
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = root
        window.delegate = self
        root.wantsLayer = true
        root.layer?.cornerRadius = 23
        root.layer?.masksToBounds = true
        root.layer?.borderColor = NSColor(rgb: 0xffdfc8, alpha: 0.27).cgColor
        root.layer?.borderWidth = 0.8
        glass.frame = root.bounds
        glass.autoresizingMask = [.width, .height]
        root.addSubview(glass)
        root.addSubview(background)
        background.frame = .zero
        background.wantsLayer = true
        background.layer?.masksToBounds = true
        configureText(input, inputScroll, parent:root, editable:true)
        configureText(body, bodyScroll, parent:background, editable:false)
        input.delegate = self
        input.font = .systemFont(ofSize:17)
        input.textColor = .glassText
        input.insertionPointColor = .coral
        input.setAccessibilityLabel("原句")
        body.setAccessibilityLabel("提示词正文")
        body.selectedTextAttributes = [.backgroundColor:NSColor(rgb:0xffc09b,alpha:0.25)]
        setup(mic, #selector(toggleSpeech), "开始中文听写")
        modes.onSelect = { [weak self] online in self?.changeMode(online) }
        root.addSubview(modes)
        setupHint.font = .systemFont(ofSize:13)
        setupHint.textColor = .glassSecondary
        root.addSubview(setupHint)
        setup(setupCopy, #selector(copyAgentSetup), "复制配置提示词，发给你电脑上的 Agent")
        muse.target = self
        muse.action = #selector(run)
        root.addSubview(muse)
        input.submit = { [weak self] in self?.run() }
        setup(copy, #selector(copyPrompt), "复制提示词", background)
        setup(clarify, #selector(restoreOriginal), "补充原句后再次改写", background)
        setup(references, #selector(showReferences), "查看参考原句与改写依据", background)
        flow.isHidden = true
        root.addSubview(flow)
        popover.behavior = .transient
        popover.appearance = NSAppearance(named:.darkAqua)
        refresh()
        arrange(fit:true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(input)
        NSApp.activate(ignoringOtherApps:true)
    }

    private func setup(_ button: WidgetButton,_ action: Selector,_ hint: String,_ parent: NSView? = nil) {
        button.target = self
        button.action = action
        button.toolTip = hint
        button.setAccessibilityLabel(hint)
        (parent ?? root).addSubview(button)
    }

    private func configureText(_ text: NSTextView,_ scroll: NSScrollView, parent: NSView, editable: Bool) {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .automatic
        text.drawsBackground = false
        text.isRichText = false
        text.importsGraphics = false
        text.isEditable = editable
        text.isSelectable = true
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width:460,height:CGFloat.greatestFiniteMagnitude)
        text.minSize = .zero
        text.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.allowsUndo = editable
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        scroll.documentView = text
        parent.addSubview(scroll)
    }

    private func createMenu() {
        let bar = NSMenu()
        func submenu(_ title:String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title:title)
            bar.addItem(item)
            item.submenu = menu
            return menu
        }
        func action(_ parent:NSMenu, _ title:String, _ selector:Selector, _ key:String = "",
                    _ modifiers:NSEvent.ModifierFlags = [.command], target:AnyObject? = nil) {
            let item = parent.addItem(withTitle:title,action:selector,keyEquivalent:key)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
        }
        let main = submenu(appName)
        action(main,"隐藏\(appName)",#selector(NSApplication.hide(_:)),"h")
        action(main,"退出\(appName)",#selector(NSApplication.terminate(_:)),"q")
        let work = submenu("提示词")
        action(work,"清空输入",#selector(reset),target:self)
        action(work,"改写或取消",#selector(run),target:self)
        action(work,"找回原句",#selector(restoreOriginal),target:self)
        action(work,"复制提示词",#selector(copyPrompt),target:self)
        action(work,"查看参考",#selector(showReferences),target:self)
        work.addItem(.separator())
        action(work,"开始或结束听写",#selector(toggleSpeech),target:self)
        action(work,"切换置顶",#selector(togglePin),target:self)
        pinItem = work.items.last
        let modeItem = NSMenuItem(title: "改写方式", action: nil, keyEquivalent: "")
        let modes = NSMenu(title: modeItem.title)
        modes.autoenablesItems = false
        for (index, title) in ["本地翻译", "联网翻译"].enumerated() {
            let item = modes.addItem(withTitle: title, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == 0 ? .on : .off
            modeChoices.append(item)
        }
        let localFallback = modes.addItem(withTitle: "先用本机", action: #selector(useLocalResult), keyEquivalent: "")
        localFallback.target = self
        localFallback.isHidden = true
        useLocalItem = localFallback
        modes.addItem(.separator())
        action(modes,"复制联网配置提示词",#selector(copyAgentSetup),target:self)
        modeItem.submenu = modes
        work.addItem(modeItem)
        work.addItem(.separator())
        action(work,"最小化窗口",#selector(NSWindow.performMiniaturize(_:)),"m")
        action(work,"关闭窗口",#selector(NSWindow.performClose(_:)),"w")
        let edit = submenu("编辑")
        action(edit,"撤销",Selector(("undo:")),"z")
        action(edit,"重做",Selector(("redo:")),"z",[.command,.shift])
        edit.addItem(.separator())
        action(edit,"剪切",#selector(NSText.cut(_:)),"x")
        action(edit,"复制",#selector(NSText.copy(_:)),"c")
        action(edit,"粘贴",#selector(NSText.paste(_:)),"v")
        action(edit,"全选",#selector(NSText.selectAll(_:)),"a")
        NSApp.mainMenu = bar
    }

    private func textHeight(_ text: NSTextView, width: CGFloat) -> CGFloat {
        guard let container = text.textContainer, let manager = text.layoutManager else { return 24 }
        text.setFrameSize(.init(width:width,height:max(22,text.frame.height)))
        manager.ensureLayout(for:container)
        return ceil(max(manager.usedRect(for:container).maxY,manager.extraLineFragmentRect.maxY))+2
    }

    private var boundary = App.compactHeight
    private func arrange(fit: Bool) {
        let width = root.bounds.width
        guard width > 350 else { return }
        let expanded = result != nil
        let inputX: CGFloat = 56
        let inputWidth = width - inputX - 210
        let inset: CGFloat = 27
        let resultWidth = width - 2 * inset
        let bodyTop: CGFloat = 21
        let footerHeight: CGFloat = 59
        let inputTextHeight = textHeight(input, width: inputWidth)
        let resultTextHeight = expanded ? textHeight(body, width: resultWidth) : 0
        setupHint.isHidden = !setupVisible
        setupCopy.isHidden = !setupVisible
        let hintWidth = resultWidth - 150
        let hintHeight = setupVisible ? ceil(setupHint.cell!.cellSize(forBounds:
            NSRect(x:0,y:0,width:hintWidth,height:300)).height) + 2 : 0
        let row = setupVisible ? max(36,hintHeight) + 18 : 0
        let available = root.bounds.height - row - (expanded ? bodyTop + 30 + footerHeight : 0)
        let inputLimit = fit ? 102 : max(24, min(102, available - 36))
        inputHeight = min(max(24, inputTextHeight), inputLimit)
        let inputArea = max(App.compactHeight, inputHeight + 36)
        let top = inputArea + row
        let limit = min(650, (window.screen?.visibleFrame.height ?? 780) - 42)
        let minimum = expanded ? top + bodyTop + 30 + footerHeight : App.compactHeight + row
        let desired = expanded ? top + bodyTop + max(resultTextHeight, 36) + footerHeight : top
        if fit {
            window.minSize = .init(width: 508, height: min(limit, minimum))
            let height = min(limit, max(desired, expanded ? originalMinimum : 0))
            var frame = window.frame
            frame.origin.y += frame.height-height
            frame.size.height = height
            if let visible = window.screen?.visibleFrame { frame.origin.y = max(visible.minY, frame.origin.y) }
            naturalHeight = height
            if window.frame != frame { window.setFrame(frame,display:true) }
        }
        let center = inputArea / 2
        if setupVisible {
            let mid = inputArea + (row - 18) / 2
            setupHint.frame = NSRect(x:inset,y:mid-hintHeight/2,width:hintWidth,height:hintHeight)
            setupCopy.frame = NSRect(x:width-inset-130,y:mid-18,width:130,height:36)
        }
        boundary = top
        flow.frame = root.bounds
        flow.inputCenterY = center
        modes.frame = NSRect(x:width-198, y:center-15, width:100, height:30)
        mic.frame = NSRect(x: 15, y: center - 17, width: 39, height: 34)
        inputScroll.frame = NSRect(x: inputX, y: center - inputHeight / 2, width: inputWidth, height: inputHeight)
        input.setFrameSize(.init(width: inputWidth, height: max(inputHeight, inputTextHeight)))
        muse.frame = NSRect(x: width - 94, y: center - 47.5, width: 94, height: 94)
        guard expanded else { return }
        let resultHeight = max(0, root.bounds.height - top)
        background.frame = NSRect(x: 0, y: top, width: width, height: resultHeight)
        let resultVisibleHeight = max(30, resultHeight - bodyTop - footerHeight)
        bodyScroll.frame = NSRect(x: inset, y: bodyTop, width: resultWidth, height: resultVisibleHeight)
        body.setFrameSize(.init(width: resultWidth, height: max(resultTextHeight, resultVisibleHeight)))
        references.frame = NSRect(x: 12, y: resultHeight - 47, width: 72, height: 38)
        copy.frame = NSRect(x: width - 66, y: resultHeight - 52, width: 38, height: 38)
        clarify.frame = NSRect(x: width - 136, y: copy.frame.minY, width: 108, height: 38)
    }

    func windowDidResize(_ notification: Notification) {
        if window.inLiveResize {
            originalMinimum = 0
            if result != nil { endEmission() }
        }
        arrange(fit:false)
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        originalMinimum = result != nil && root.bounds.height > naturalHeight ? root.bounds.height : 0
    }

    private func present(_ translation: Translation?, for raw: String, animate: Bool) {
        flow.stop()
        prepared = nil
        running = false
        result = translation
        resultFor = raw
        if translation != nil {
            input.string = ""
            input.undoManager?.removeAllActions()
            input.setSelectedRange(NSRange(location:0,length:0))
        }
        let rendered: NSAttributedString
        if let translation, translation.disposition == .unchanged {
            body.setAccessibilityLabel("返回的原句")
            let note = RewritePolicy.shouldReturnOriginal(raw) ? "" : "未找到合适的改写，已保留原句。可补充用途或期望的结果。\n\n"
            rendered = Design.label(note + translation.prompt, size:17, weight:.regular, color:.glassSecondary)
        } else {
            body.setAccessibilityLabel(translation?.disposition == .clarification ? "需要补充" : "改写后的提示词")
            rendered = Design.formatPrompt(translation?.prompt ?? "", references: translation?.referenceIDs ?? [])
        }
        body.textStorage?.setAttributedString(rendered)
        refresh()
        arrange(fit:true)
        bodyScroll.contentView.scroll(to:.zero)
        bodyScroll.reflectScrolledClipView(bodyScroll.contentView)
        guard animate else { return }
        window.makeFirstResponder(input)
        if !Design.reduced {
            root.layoutSubtreeIfNeeded()
            flow.start(.returning,text:body,muse:muse,boundary:boundary) { [weak self] in self?.endEmission() }
            bodyScroll.alphaValue = 0
        } else {
            Design.reveal(bodyScroll.layer)
        }
    }

    private func endEmission() {
        flow.stop()
        bodyScroll.alphaValue = 1
    }

    private func refresh() {
        modes.update(online:online,provider:selectedAgent?.name,busy:running || recording,offersSetup:true)
        background.isHidden = result == nil
        let needsClarification = result?.disposition == .clarification
        copy.isHidden = result == nil || needsClarification
        clarify.isHidden = !needsClarification
        clarify.isEnabled = !recording
        references.isHidden = result?.referenceIDs.isEmpty != false
        useLocalItem?.isHidden = !running || !online || prepared != nil
        bodyScroll.alphaValue = 1
        inputScroll.alphaValue = running ? 0 : 1
        muse.busy = running
        muse.canSend = recording || !request.isEmpty
        muse.setAccessibilityLabel(running ? "取消改写" : online ? "联网翻译" : "本地翻译")
        muse.toolTip = running ? "取消改写 · Esc" : "点土豆或按回车翻译"
        mic.active = recording
        mic.symbol = recognizingSpeech ? "ellipsis" : recording ? "stop.fill" : ""
        mic.toolTip = nil
        mic.setAccessibilityLabel(recognizingSpeech ? "正在识别" : recording ? "结束听写" : "开始中文听写")
        for item in modeChoices {
            item.isEnabled = !running && !recording
            item.state = (item.tag == 1) == online ? .on : .off
        }
        input.isEditable = !recording
        mic.isEnabled = !running && !recognizingSpeech
        input.placeholder = online ? "输入一句话，联网翻译…" : result == nil ? "输入一句话…" : "再来一句…"
        input.needsDisplay = true
        restoreCopy()
    }

    private var request: String {
        input.string.trimmingCharacters(in:.whitespacesAndNewlines)
    }

    func textDidChange(_ notification: Notification) {
        if running { stopWork() }
        setupVisible = false
        popover.close()
        muse.canSend = !request.isEmpty
        input.needsDisplay = true
        if result != nil { present(nil,for:"",animate:false) }
        else { arrange(fit:true) }
        if !input.hasMarkedText() { input.scrollRangeToVisible(input.selectedRange()) }
    }

    @objc private func run() {
        if running { stopWork(); return }
        if recording { afterSpeech = true; finishSpeech(); return }
        guard !input.hasMarkedText() else { return }
        let text = request
        guard !text.isEmpty else {
            window.makeFirstResponder(input)
            return
        }
        revision += 1
        let id = revision
        popover.close()
        setupVisible = false
        running = true
        swallowed = Design.reduced
        prepared = nil
        arrange(fit:true)
        root.layoutSubtreeIfNeeded()
        if !swallowed {
            flow.start(.eating,text:input,muse:muse,boundary:boundary) { [weak self] in
                guard let self, self.revision == id else { return }
                self.swallowed = true
                self.deliverIfReady()
            }
        }
        refresh()
        if swallowed { deliverIfReady() }
        if online, let client {
            client.start(text) { [weak self] response in
                guard let self, self.revision == id else { return }
                self.useLocalItem?.isHidden = true
                switch response {
                case .success(let value):
                    if value.disposition == .unchanged && !RewritePolicy.shouldReturnOriginal(text) {
                        self.prepareLocal(text, revision:id)
                        return
                    }
                    self.prepared = value
                case .failure:
                    self.setupHint.stringValue = "联网未完成，已转为本地翻译。可检查登录，或复制配置提示词发给你的 Agent。"
                    self.setupVisible = true
                    self.setupCopy.title = "复制配置提示词"
                    self.prepareLocal(text, revision:id)
                    return
                }
                self.deliverIfReady()
            }
        } else {
            prepareLocal(text, revision:id)
        }
    }

    private func prepareLocal(_ text: String, revision id: Int) {
        useLocalItem?.isHidden = true
        DispatchQueue.global(qos:.userInitiated).async {
            let value = OfflineTranslator.translate(text)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == id else { return }
                self.prepared = value
                self.deliverIfReady()
            }
        }
    }

    @objc private func useLocalResult() {
        guard running, online, prepared == nil, useLocalItem?.isHidden == false else { return }
        client?.cancel()
        prepareLocal(request, revision:revision)
    }

    // Rendering and rewriting start together. A fast response waits only for the incoming words.
    private func deliverIfReady() {
        guard running && swallowed else { return }
        guard let value = prepared else {
            flow.start(.thinking,text:input,muse:muse,boundary:boundary) {}
            return
        }
        let raw = input.string
        let output = value.disposition != .unchanged && value.isValid(for: raw) ? value : Translation.unchanged(raw)
        present(output,for:raw,animate:true)
    }

    @objc private func restoreOriginal() {
        guard result != nil && !recording else { return }
        popover.close()
        input.string = resultFor
        present(nil,for:"",animate:false)
        window.makeFirstResponder(input)
        input.setSelectedRange(NSRange(location:input.string.utf16.count,length:0))
        input.scrollRangeToVisible(input.selectedRange())
    }

    private func stopWork() {
        revision += 1
        prepared = nil
        flow.stop()
        client?.cancel()
        dictation.cancel()
        afterSpeech = false
        recording = false
        recognizingSpeech = false
        running = false
        refresh()
        arrange(fit:true)
    }

    @objc private func reset() {
        setupVisible = false
        stopWork()
        popover.close()
        input.string = ""
        input.undoManager?.removeAllActions()
        present(nil,for:"",animate:false)
        window.makeFirstResponder(input)
    }
    @objc private func toggleSpeech() {
        guard !running else { return }
        if recording { finishSpeech(); return }
        popover.close()
        endEmission()
        recording = true
        let old = input.string as NSString
        let selection = input.selectedRange()
        refresh()
        dictation.start(onText:{ [weak self] text in
            guard let self else { return }
            self.input.string = old.replacingCharacters(in:selection,with:text)
            self.input.setSelectedRange(NSRange(location:selection.location + text.utf16.count,length:0))
            if self.result != nil { self.present(nil,for:"",animate:false) }
            self.arrange(fit:true)
            self.input.scrollRangeToVisible(self.input.selectedRange())
        },onFinish:{ [weak self] message in
            guard let self else { return }
            self.recording = false
            self.recognizingSpeech = false
            self.refresh()
            self.window.makeFirstResponder(self.input)
            if let message {
                NSAccessibility.post(element: self.mic, notification: .announcementRequested,
                                     userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            }
            let submit = self.afterSpeech
            self.afterSpeech = false
            if submit && message == nil && !self.input.string.isEmpty { self.run() }
        })
    }

    private func finishSpeech() {
        guard !recognizingSpeech else { return }
        recognizingSpeech = true
        refresh()
        dictation.stop()
    }

    @objc private func togglePin() {
        let isPinned = window.level != .floating
        window.level = isPinned ? .floating : .normal
        pinItem?.state = isPinned ? .on : .off
    }
    @objc private func selectMode(_ item:NSMenuItem) {
        changeMode(item.tag == 1)
    }

    private func changeMode(_ useNetwork:Bool) {
        guard !running, !recording, !input.hasMarkedText() else {return}
        popover.close()
        if useNetwork {
            // A user may have just finished setup while this window stayed open.
            selectedAgent = AgentConfiguration.installed()
            client = selectedAgent?.translator()
        }
        online = useNetwork && client != nil
        setupVisible = useNetwork && !online
        if setupVisible {
            setupCopy.title = "复制配置提示词"
            setupHint.stringValue = "联网翻译使用你自己的账号。\n复制提示词发给你的 Agent，配好后再点「联网」。"
        }
        refresh()
        arrange(fit:true)
        window.makeFirstResponder(input)
    }

    @objc private func copyAgentSetup() {
        guard !running, !recording else {return}
        let success = Self.copySetup(to:.general)
        setupVisible = true
        setupCopy.title = success ? "已复制" : "重新复制"
        setupHint.stringValue = success
            ? "请把提示词发给能操作这台电脑的 Agent。\n配置完成后，回来点「联网」即可。"
            : "复制失败。可以重试，或从项目说明中复制联网配置提示词。"
        arrange(fit:true)
        window.makeFirstResponder(input)
    }

    static func copySetup(to board:NSPasteboard) -> Bool {
        guard let text = AgentConfiguration.setupPrompt, !text.isEmpty else {return false}
        board.clearContents()
        return board.setString(text,forType:.string)
    }

    private func restoreCopy() {
        copyID += 1
        copy.symbol = "square.on.square"
        let label = result?.disposition == .unchanged ? "复制原句" : "复制提示词"
        copy.setAccessibilityLabel(label)
        copy.toolTip = label
    }

    @objc private func copyPrompt() {
        guard let result, result.disposition != .clarification, !running,
              result.isValid(for: resultFor) else { return }
        endEmission()
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(result.prompt,forType:.string) else { return }
        copyID += 1
        let id = copyID
        copy.symbol = "checkmark"
        copy.setAccessibilityLabel("已复制")
        copy.toolTip = "已复制"
        DispatchQueue.main.asyncAfter(deadline:.now()+1.45) { [weak self] in
            if self?.copyID == id { self?.restoreCopy() }
        }
    }

    @objc private func showReferences() {
        if popover.isShown { popover.close(); return }
        guard let result,!references.isHidden else { return }
        endEmission()
        popover.contentViewController = ReferencePopover(result)
        popover.show(relativeTo:references.bounds,of:references,preferredEdge:.minY)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) && (recording || running) {
            stopWork()
            return true
        }
        return false
    }

    func windowWillMiniaturize(_ notification: Notification) { if recording { stopWork() } }
    func applicationWillHide(_ notification: Notification) { if recording { stopWork() } }
    func windowWillClose(_ notification: Notification) { stopWork() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { client?.cancel(); dictation.cancel() }
}
