import AppKit

enum BareumSourceOffer {
    static func credits(url: URL, korean: Bool) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(string: korean ? "소스 코드 · AGPL-3.0" : "Source code · AGPL-3.0",
                                  attributes: [.link: url, .paragraphStyle: paragraph])
    }

    @MainActor
    static func showAbout(korean: Bool) {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let url = BareumIdentity.sourceURL {
            options[.credits] = credits(url: url, korean: korean)
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
    }
}
