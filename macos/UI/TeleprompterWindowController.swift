import AppKit
import Foundation

// MARK: - Floating Teleprompter (提词器模式)

final class TeleprompterWindowController: NSWindowController {
    static let shared = TeleprompterWindowController()

    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private lazy var playBtn = PanelUI.makeActionButton("开始滚词 (空格)", target: self, action: #selector(togglePlayTapped), prominent: true)
    private let speedLabel = NSTextField(labelWithString: "240 字/分")
    private let fontLabel = NSTextField(labelWithString: "30pt")
    private let pinCheck = NSButton(checkboxWithTitle: "始终置顶", target: nil, action: nil)
    private let mirrorCheck = NSButton(checkboxWithTitle: "镜像翻转", target: nil, action: nil)

    private var timer: DispatchSourceTimer?
    private var isPlaying = false
    private var wordsPerMinute: Int = 240
    private var fontSize: CGFloat = 30
    private var isMirrored = false
    private var currentTitle = "CutLoom 提词器"
    private var currentScript = ""

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "CutLoom · 口播提词器"
        panel.minSize = NSSize(width: 460, height: 280)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.appearance = NSAppearance(named: .darkAqua)
        super.init(window: panel)
        buildUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { stopScrolling() }

    private func buildUI() {
        guard let win = window else { return }
        let bg = NSVisualEffectView()
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active

        playBtn.keyEquivalent = " "

        let slowerBtn = PanelUI.makeActionButton("- 语速", target: self, action: #selector(slowerTapped))
        let fasterBtn = PanelUI.makeActionButton("+ 语速", target: self, action: #selector(fasterTapped))
        let fontDownBtn = PanelUI.makeActionButton("A-", target: self, action: #selector(fontDownTapped))
        let fontUpBtn = PanelUI.makeActionButton("A+", target: self, action: #selector(fontUpTapped))
        let resetBtn = PanelUI.makeActionButton("回到开头", target: self, action: #selector(resetTopTapped))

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

        let toolbar = NSStackView(views: [
            playBtn, slowerBtn, speedLabel, fasterBtn,
            fontDownBtn, fontLabel, fontUpBtn,
            NSView(), mirrorCheck, pinCheck, resetBtn,
        ])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 6
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 34, height: 84)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        bg.addSubview(toolbar)
        bg.addSubview(scrollView)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: bg.topAnchor, constant: 10),
            toolbar.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            toolbar.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),

            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -8),
            scrollView.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -8),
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
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func renderAttributedScript() {
        let attr = NSMutableAttributedString()
        let bodyPara = NSMutableParagraphStyle()
        bodyPara.lineSpacing = fontSize * 0.42
        bodyPara.paragraphSpacing = fontSize * 0.45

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
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        textView.textStorage?.setAttributedString(attr)
        fontLabel.stringValue = "\(Int(fontSize))pt"
    }

    @objc private func togglePlayTapped() {
        isPlaying ? stopScrolling() : startScrolling()
    }

    private func startScrolling() {
        isPlaying = true
        playBtn.title = "暂停 (空格)"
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
        playBtn.title = "开始滚词 (空格)"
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
        scrollView.wantsLayer = true
        if isMirrored {
            let w = scrollView.bounds.width
            scrollView.layer?.setAffineTransform(CGAffineTransform(translationX: w, y: 0).scaledBy(x: -1, y: 1))
        } else {
            scrollView.layer?.setAffineTransform(.identity)
        }
    }
}
