import AppKit
import Foundation

// MARK: - Floating Teleprompter (提词器模式)

private final class TeleprompterGuideOverlayView: NSView {
    private let bandView = ThemedLayerView()
    private let topLine = ThemedLayerView()
    private let bottomLine = ThemedLayerView()
    private let leftMarker = NSTextField(labelWithString: "▸")
    private let rightMarker = NSTextField(labelWithString: "◂")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        bandView.dynamicBackgroundProvider = { ThemeTokens.brandCoral.withAlphaComponent(0.08) }
        bandView.cornerRadiusValue = ThemeTokens.Radius.sm
        bandView.translatesAutoresizingMaskIntoConstraints = false

        topLine.dynamicBackgroundProvider = { ThemeTokens.brandCoral.withAlphaComponent(0.45) }
        topLine.translatesAutoresizingMaskIntoConstraints = false

        bottomLine.dynamicBackgroundProvider = { ThemeTokens.brandCoral.withAlphaComponent(0.22) }
        bottomLine.translatesAutoresizingMaskIntoConstraints = false

        for marker in [leftMarker, rightMarker] {
            marker.font = .systemFont(ofSize: 13, weight: .bold)
            marker.textColor = ThemeTokens.brandCoral.withAlphaComponent(0.85)
            marker.translatesAutoresizingMaskIntoConstraints = false
        }

        addSubview(bandView)
        addSubview(topLine)
        addSubview(bottomLine)
        addSubview(leftMarker)
        addSubview(rightMarker)

        NSLayoutConstraint.activate([
            bandView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            bandView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            bandView.topAnchor.constraint(equalTo: topAnchor, constant: 96),
            bandView.heightAnchor.constraint(equalToConstant: 78),

            topLine.leadingAnchor.constraint(equalTo: bandView.leadingAnchor, constant: 8),
            topLine.trailingAnchor.constraint(equalTo: bandView.trailingAnchor, constant: -8),
            topLine.topAnchor.constraint(equalTo: bandView.topAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 1.5),

            bottomLine.leadingAnchor.constraint(equalTo: bandView.leadingAnchor, constant: 8),
            bottomLine.trailingAnchor.constraint(equalTo: bandView.trailingAnchor, constant: -8),
            bottomLine.bottomAnchor.constraint(equalTo: bandView.bottomAnchor),
            bottomLine.heightAnchor.constraint(equalToConstant: 1),

            leftMarker.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            leftMarker.centerYAnchor.constraint(equalTo: topLine.centerYAnchor),
            rightMarker.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            rightMarker.centerYAnchor.constraint(equalTo: topLine.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // Transparent to mouse events so text selection and wheel scrolling go directly to the script.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class TeleprompterWindowController: NSWindowController, NSWindowDelegate {
    static let shared = TeleprompterWindowController()

    private let stageContainer = ThemedLayerView()
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let guideOverlay = TeleprompterGuideOverlayView()
    private lazy var playBtn = PanelUI.makeActionButton("开始滚词", target: self, action: #selector(togglePlayTapped), prominent: true)
    private let speedLabel = NSTextField(labelWithString: "240 字/分")
    private let fontLabel = NSTextField(labelWithString: "30pt")
    private let pinCheck = NSButton(checkboxWithTitle: "置顶", target: nil, action: nil)
    private let mirrorCheck = NSButton(checkboxWithTitle: "镜像", target: nil, action: nil)

    private var timer: DispatchSourceTimer?
    private var keyMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?
    private var isPlaying = false
    private var wordsPerMinute: Int = 240
    private var fontSize: CGFloat = 30
    private var isMirrored = false
    private var currentTitle = "CutLoom 提词器"
    private var currentScript = ""

    var isTimerRunning: Bool { timer != nil }

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 470),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "CutLoom · 口播提词器"
        panel.minSize = NSSize(width: 560, height: 320)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: panel)
        panel.delegate = self
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopScrolling()
        }
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopScrolling()
        removeKeyMonitor()
        if let observer = resignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func buildUI() {
        guard let win = window else { return }
        let bg = ThemedLayerView()
        bg.dynamicBackgroundProvider = { ThemeTokens.canvasBackground }

        if let playImg = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "开始滚词") {
            playBtn.image = playImg
            playBtn.imagePosition = .imageLeading
        }
        playBtn.toolTip = "开始 / 暂停滚词（空格）"

        let slowerBtn = PanelUI.makeActionButton("- 语速", target: self, action: #selector(slowerTapped))
        slowerBtn.toolTip = "减慢语速（↓）"
        let fasterBtn = PanelUI.makeActionButton("+ 语速", target: self, action: #selector(fasterTapped))
        fasterBtn.toolTip = "加快语速（↑）"
        let fontDownBtn = PanelUI.makeActionButton("A-", target: self, action: #selector(fontDownTapped))
        fontDownBtn.toolTip = "减小字号（-）"
        let fontUpBtn = PanelUI.makeActionButton("A+", target: self, action: #selector(fontUpTapped))
        fontUpBtn.toolTip = "增大字号（+）"
        let resetBtn = PanelUI.makeActionButton("回到开头", target: self, action: #selector(resetTopTapped))
        resetBtn.toolTip = "回到脚本开头（R）"
        let fullScreenBtn = PanelUI.makeActionButton("全屏", target: self, action: #selector(toggleFullScreenTapped))
        if let fsImg = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: "全屏") {
            fullScreenBtn.image = fsImg
            fullScreenBtn.imagePosition = .imageLeading
        }
        fullScreenBtn.toolTip = "切换全屏（F / ⌃⌘F）"

        speedLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        speedLabel.textColor = .labelColor
        fontLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        fontLabel.textColor = .secondaryLabelColor

        pinCheck.state = .on
        pinCheck.target = self
        pinCheck.action = #selector(pinToggled)
        mirrorCheck.state = .off
        mirrorCheck.target = self
        mirrorCheck.action = #selector(mirrorToggled)
        mirrorCheck.toolTip = "提词器反光玻璃镜像（M）"

        let toolbar = NSStackView(views: [
            playBtn, slowerBtn, speedLabel, fasterBtn,
            fontDownBtn, fontLabel, fontUpBtn,
            NSView(), mirrorCheck, pinCheck, resetBtn, fullScreenBtn,
        ])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 6
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        stageContainer.dynamicBackgroundProvider = { NSColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 0.94) }
        stageContainer.dynamicBorderProvider = { NSColor.white.withAlphaComponent(0.10) }
        stageContainer.borderWidthValue = 1
        stageContainer.cornerRadiusValue = ThemeTokens.Radius.lg
        stageContainer.translatesAutoresizingMaskIntoConstraints = false

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 44, height: 108)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        stageContainer.addSubview(scrollView)
        stageContainer.addSubview(guideOverlay)

        let shortcutHint = NSTextField(labelWithString: "空格 播放/暂停  ·  ↑↓ 语速  ·  +/- 字号  ·  M 镜像  ·  R 回到开头  ·  F 全屏  ·  Esc 退出")
        shortcutHint.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        shortcutHint.textColor = .secondaryLabelColor
        shortcutHint.alignment = .center
        shortcutHint.lineBreakMode = .byTruncatingMiddle
        shortcutHint.translatesAutoresizingMaskIntoConstraints = false

        bg.addSubview(toolbar)
        bg.addSubview(stageContainer)
        bg.addSubview(shortcutHint)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: bg.topAnchor, constant: 10),
            toolbar.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            toolbar.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),

            stageContainer.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            stageContainer.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 12),
            stageContainer.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -12),
            stageContainer.bottomAnchor.constraint(equalTo: shortcutHint.topAnchor, constant: -8),

            scrollView.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 2),
            scrollView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor, constant: 2),
            scrollView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor, constant: -2),
            scrollView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -2),

            guideOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            guideOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            guideOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            guideOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            shortcutHint.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            shortcutHint.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),
            shortcutHint.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -8),
        ])
        win.contentView = bg
    }

    func present(title: String, script: String, coreHook: String, wpm: Int) {
        currentTitle = title.isEmpty ? "CutLoom · 口播提词器" : "提词器 — \(title)"
        window?.title = currentTitle
        wordsPerMinute = max(120, min(380, wpm))
        speedLabel.stringValue = "\(wordsPerMinute) 字/分"

        let clean = script.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            currentScript = clean
        } else if !coreHook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            currentScript = "[00:00-00:05 前5秒钩子]\n\(coreHook)\n\n（正文尚未撰写，可在创作台继续补充。）"
        } else {
            currentScript = "当前条目暂无口播脚本正文，请在创作台填写或先生成脚本。"
        }
        renderAttributedScript()
        resetTopTapped()
        stopScrolling()
        installKeyMonitorIfNeeded()
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        updateMirrorTransform()
    }

    func startScrollingForTest() {
        startScrolling()
    }

    func closeTeleprompter() {
        stopScrolling()
        removeKeyMonitor()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        stopScrolling()
        removeKeyMonitor()
    }

    func windowDidResize(_ notification: Notification) {
        updateMirrorTransform()
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let win = self.window, event.window === win, win.isVisible else { return event }
            if self.handleTeleprompterKeyDown(event) { return nil }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func handleTeleprompterKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) { return false }
        switch event.keyCode {
        case 49: // Space
            togglePlayTapped()
            return true
        case 53: // Esc
            closeTeleprompter()
            return true
        case 126: // Up arrow
            fasterTapped()
            return true
        case 125: // Down arrow
            slowerTapped()
            return true
        default:
            break
        }
        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "=", "+":
            fontUpTapped()
            return true
        case "-", "_":
            fontDownTapped()
            return true
        case "m":
            mirrorCheck.state = (mirrorCheck.state == .on) ? .off : .on
            mirrorToggled()
            return true
        case "r":
            resetTopTapped()
            return true
        case "f":
            toggleFullScreenTapped()
            return true
        default:
            return false
        }
    }

    private func renderAttributedScript() {
        let attr = NSMutableAttributedString()
        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = fontSize * 0.44
        bodyPara.paragraphSpacing = fontSize * 0.50

        let cuePara = NSMutableParagraphStyle()
        cuePara.lineSpacing = 4
        cuePara.paragraphSpacing = fontSize * 0.25

        for line in currentScript.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") || trimmed.hasPrefix("---") {
                attr.append(NSAttributedString(string: line + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: max(13, fontSize * 0.52), weight: .semibold),
                    .foregroundColor: ThemeTokens.brandCoral,
                    .paragraphStyle: cuePara,
                ]))
            } else {
                attr.append(NSAttributedString(string: line + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: bodyPara,
                ]))
            }
        }
        attr.append(NSAttributedString(string: "\n\n— 已至结尾 —\n\n\n", attributes: [
            .font: NSFont.systemFont(ofSize: max(14, fontSize * 0.58), weight: .medium),
            .foregroundColor: NSColor(white: 0.65, alpha: 1),
        ]))
        textView.textStorage?.setAttributedString(attr)
        fontLabel.stringValue = "\(Int(fontSize))pt"
    }

    @objc private func togglePlayTapped() {
        isPlaying ? stopScrolling() : startScrolling()
    }

    @objc private func toggleFullScreenTapped() {
        window?.toggleFullScreen(nil)
    }

    private func startScrolling() {
        isPlaying = true
        playBtn.title = "暂停"
        if let pauseImg = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: "暂停") {
            playBtn.image = pauseImg
        }
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 0.016, repeating: .milliseconds(16))
        t.setEventHandler { [weak self] in
            self?.stepScroll()
        }
        t.resume()
        timer = t
    }

    private func stopScrolling() {
        isPlaying = false
        playBtn.title = "开始滚词"
        if let playImg = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "开始滚词") {
            playBtn.image = playImg
        }
        timer?.cancel()
        timer = nil
    }

    private func stepScroll() {
        let clip = scrollView.contentView
        let docHeight = textView.frame.height
        let visibleHeight = clip.bounds.height
        let maxY = max(0, docHeight - visibleHeight)
        let charsCount = max(1, currentScript.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).count)
        let estSeconds = max(6.0, Double(charsCount) / (Double(wordsPerMinute) / 60.0))
        let pixelsPerSec = max(14.0, (maxY > 0 ? maxY : docHeight) / estSeconds)
        let nextY = clip.bounds.origin.y + CGFloat(pixelsPerSec * 0.016)
        if nextY >= maxY {
            clip.setBoundsOrigin(NSPoint(x: 0, y: maxY))
            stopScrolling()
            return
        }
        clip.setBoundsOrigin(NSPoint(x: 0, y: nextY))
        scrollView.reflectScrolledClipView(clip)
    }

    @objc private func slowerTapped() {
        wordsPerMinute = max(120, wordsPerMinute - 15)
        speedLabel.stringValue = "\(wordsPerMinute) 字/分"
    }

    @objc private func fasterTapped() {
        wordsPerMinute = min(380, wordsPerMinute + 15)
        speedLabel.stringValue = "\(wordsPerMinute) 字/分"
    }

    @objc private func fontDownTapped() {
        fontSize = max(20, fontSize - 2)
        renderAttributedScript()
    }

    @objc private func fontUpTapped() {
        fontSize = min(48, fontSize + 2)
        renderAttributedScript()
    }

    @objc private func resetTopTapped() {
        scrollView.contentView.setBoundsOrigin(.zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @objc private func pinToggled() {
        window?.level = (pinCheck.state == .on) ? .floating : .normal
    }

    @objc private func mirrorToggled() {
        isMirrored = (mirrorCheck.state == .on)
        updateMirrorTransform()
    }

    private func updateMirrorTransform() {
        scrollView.wantsLayer = true
        if isMirrored {
            let w = scrollView.bounds.width
            scrollView.layer?.setAffineTransform(CGAffineTransform(translationX: w, y: 0).scaledBy(x: -1, y: 1))
        } else {
            scrollView.layer?.setAffineTransform(.identity)
        }
    }
}
