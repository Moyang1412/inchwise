import AppKit

@MainActor
enum PanelActivity {
    struct Entry {
        let title: String
        let cancel: (() -> Void)?
        var progress = "进行中"
    }

    static let changed = Notification.Name("Inchwise.panelActivityChanged")
    private(set) static var entries: [UUID: Entry] = [:]

    static func begin(_ title: String, cancel: (() -> Void)? = nil) -> UUID {
        let id = UUID()
        entries[id] = Entry(title: title, cancel: cancel)
        NotificationCenter.default.post(name: changed, object: nil)
        return id
    }

    static func end(_ id: UUID) {
        if entries.removeValue(forKey: id) != nil {
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    static func update(_ id: UUID, progress: String) {
        guard entries[id] != nil else { return }
        entries[id]?.progress = progress
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

extension PanelUI {
    static func makeIconButton(_ symbol: String, title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(), target: target, action: action)
        button.bezelStyle = .rounded
        button.identifier = NSUserInterfaceItemIdentifier("inchwise.icon-button")
        button.imagePosition = .imageOnly
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        return button
    }

    @MainActor
    static func feedbackTimer(after delay: DispatchTimeInterval, _ action: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay)
        timer.setEventHandler(handler: action)
        timer.resume()
        return timer
    }

    @MainActor
    static func run(_ button: NSButton, title: String, cancel: (() -> Void)? = nil, operation: (@escaping () -> Void) -> Void) {
        guard button.isEnabled else { return }
        let original = button.title
        button.isEnabled = false
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false
        let pending = feedbackTimer(after: .milliseconds(300)) { [weak button] in
            guard let button else { return }
            button.title = "      \(title)"
            button.addSubview(spinner)
            NSLayoutConstraint.activate([
                spinner.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 6),
                spinner.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                spinner.widthAnchor.constraint(equalToConstant: 12),
                spinner.heightAnchor.constraint(equalToConstant: 12),
            ])
            spinner.startAnimation(nil)
        }
        let activity = PanelActivity.begin(title, cancel: cancel)
        operation { [weak button] in
            pending.cancel()
            spinner.stopAnimation(nil)
            spinner.removeFromSuperview()
            button?.title = original
            button?.isEnabled = true
            PanelActivity.end(activity)
        }
    }
}
