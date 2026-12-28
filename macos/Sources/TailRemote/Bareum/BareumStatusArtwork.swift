import AppKit

enum BareumStatusArtwork {
    @MainActor
    static func image() -> NSImage? {
        let label = BareumIdentity.productName
        guard let url = Bundle.main.url(forResource: "BareumStatus", withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "checkmark.rectangle", accessibilityDescription: label)
        }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }
}
