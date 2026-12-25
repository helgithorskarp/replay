import Foundation

/// A bundled document: `## ` starts a section, a blank line ends a paragraph.
/// The files are plain Markdown so the same text can be put on the web. The
/// one with a date carries it as its last line, "Last updated 25 December 2026".
struct LegalText: Equatable {
    struct Section: Equatable {
        var title: String?
        var paragraphs: [String]
    }

    var sections: [Section]
    /// The day it was last changed, for a page to write the way its reader does.
    var updated: Date?

    init(_ source: String) {
        sections = []
        for block in source.components(separatedBy: "\n\n") {
            let text = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("## ") {
                sections.append(Section(title: String(text.dropFirst(3)), paragraphs: []))
            } else if text.hasPrefix(Self.dated) {
                updated = try? Date(
                    String(text.dropFirst(Self.dated.count)), strategy: Self.day
                )
            } else if !text.isEmpty {
                if sections.isEmpty { sections.append(Section(title: nil, paragraphs: [])) }
                sections[sections.count - 1].paragraphs.append(text)
            }
        }
    }

    private static let dated = "Last updated "
    private static let day = Date.ParseStrategy(
        format: "\(day: .defaultDigits) \(month: .wide) \(year: .defaultDigits)",
        locale: Locale(identifier: "en_GB"), timeZone: .current
    )

    static func bundled(_ name: String, in bundle: Bundle = .main) -> LegalText {
        guard let url = bundle.url(forResource: name, withExtension: "md"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else {
            assertionFailure("\(name).md is not in the app")
            return LegalText("")
        }
        return LegalText(source)
    }

    /// The purchase is described only in a build that sells one.
    static func privacyPolicy(sellsUnlock: Bool = UnlockSwitch.isOn) -> LegalText {
        var policy = bundled("PrivacyPolicy")
        if sellsUnlock {
            policy.sections += bundled("PrivacyPolicyPurchase").sections
        }
        return policy
    }

    static func terms() -> LegalText { bundled("Terms") }
}
