import AppKit

@MainActor
final class BareumOriginalBanner: NSStackView {
    private static var lastReading = BareumOriginalPresence()
    private static var reading: Task<Void, Never>?

    private let panel = NSView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?

    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        orientation = .vertical
        alignment = .width
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.23).cgColor
        panel.layer?.cornerRadius = 8
        addArrangedSubview(panel)
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(label)
        label.pinEdges(to: panel, horizontal: 12, vertical: 8)
        render()
    }

    required init?(coder: NSCoder) { nil }

    static func configureStatusItem(_ item: NSStatusItem) {
        item.button?.toolTip = BareumIdentity.productName
        startRead()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        timer?.invalidate()
        timer = nil
        guard let window else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window
        )
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in self.poll() }
        }
        refresh()
    }

    @objc private func windowBecameKey(_ notification: Notification) { refresh() }

    private func poll() {
        // 닫힌 창은 다시 열 때 갱신한다.
        guard window?.isVisible == true, window?.isMiniaturized == false else { return }
        refresh()
    }

    private static func startRead() {
        guard reading == nil else { return }
        reading = Task {
            lastReading = await BareumOriginalPresence.read()
            reading = nil
        }
    }

    private func refresh() {
        Self.startRead()
        render()
        Task { [weak self] in
            await Self.reading?.value
            self?.render()
        }
    }

    private func render() {
        let message = Self.lastReading.message(korean: AppLanguage.shared.resolvedCode == "ko")
        label.stringValue = message ?? ""
        panel.isHidden = message == nil
    }
}
