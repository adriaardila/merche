import SwiftUI

struct LanguagePicker: View {
    @Bindable var preferences = LanguagePreferences.shared

    var body: some View {
        LabeledContent(tr("Idioma")) {
            LanguageMenu(selection: $preferences.selection, system: preferences.system,
                         automatic: tr("Automático (%@)", preferences.system.name))
                .fixedSize()
        }
    }
}

// SwiftUI Picker drops option images on macOS 15.
private struct LanguageMenu: NSViewRepresentable {
    @Binding var selection: Language?
    let system: Language
    let automatic: String

    final class Coordinator: NSObject {
        let selection: Binding<Language?>

        init(_ selection: Binding<Language?>) { self.selection = selection }

        @objc func select(_ button: NSPopUpButton) {
            selection.wrappedValue = button.selectedItem?.representedObject as? Language
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($selection) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.select(_:))
        button.addItem(withTitle: automatic)
        button.menu?.addItem(.separator())
        for language in Language.allCases {
            button.addItem(withTitle: language.name)
            button.lastItem?.representedObject = language
            button.lastItem?.image = language.flag
        }
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        button.setAccessibilityLabel(tr("Idioma"))
        button.item(at: 0)?.title = automatic
        button.item(at: 0)?.image = system.flag
        button.selectItem(withTitle: selection?.name ?? automatic)
        button.invalidateIntrinsicContentSize()
    }
}

private extension Language {
    var emoji: String? {
        switch self {
        case .es: "🇪🇸"
        case .en: "🇬🇧"
        case .fr: "🇫🇷"
        case .pt: "🇵🇹"
        case .ca: nil
        case .de: "🇩🇪"
        }
    }

    var flag: NSImage {
        let size = NSSize(width: 22, height: 18)
        return NSImage(size: size, flipped: false) { rect in
            if let emoji = self.emoji {
                let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 17)])
                text.draw(at: NSPoint(x: (rect.width - text.size().width) / 2, y: (rect.height - text.size().height) / 2))
            } else {
                // The Catalan flag has no dedicated emoji.
                let height: CGFloat = 1.5
                let background = NSRect(x: 0, y: (rect.height - 9 * height) / 2, width: rect.width, height: 9 * height)
                NSBezierPath(roundedRect: background, xRadius: 1.5, yRadius: 1.5).addClip()
                NSColor(srgbRed: 1, green: 0.81, blue: 0, alpha: 1).setFill()
                background.fill()
                NSColor(srgbRed: 0.86, green: 0.08, blue: 0.12, alpha: 1).setFill()
                for band in [1, 3, 5, 7] {
                    NSRect(x: 0, y: background.minY + CGFloat(band) * height, width: background.width, height: height).fill()
                }
            }
            return true
        }
    }
}
