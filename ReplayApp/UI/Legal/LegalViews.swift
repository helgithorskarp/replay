import ReplayCore
import SwiftUI

enum LegalDocument: String, Identifiable {
    case privacy, terms

    var id: String { rawValue }

    var title: String {
        switch self {
        case .privacy: "Privacy policy"
        case .terms: "Terms"
        }
    }

    var text: LegalText {
        switch self {
        case .privacy: .privacyPolicy()
        case .terms: .terms()
        }
    }
}

/// A document that ships inside the app, so it can be read offline.
struct LegalTextView: View {
    let document: LegalDocument

    var body: some View {
        let text = document.text
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(text.sections.indices, id: \.self) { index in
                    let section = text.sections[index]
                    VStack(alignment: .leading, spacing: 10) {
                        if let title = section.title {
                            Text(title)
                                .font(.headline)
                                .padding(.bottom, -6)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.paragraphs, id: \.self) { paragraph in
                            Text(paragraph)
                                .foregroundStyle(ReplayStyle.secondInk)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        switch document {
                        case .privacy:
                            OutwardLink("Contact", to: AppLinks.contact)
                            OutwardLink("This policy on the web", to: AppLinks.privacyPolicy)
                        case .terms:
                            OutwardLink(
                                "Apple’s standard agreement", to: AppLinks.appleStandardAgreement
                            )
                        }
                    }
                    .frame(minHeight: ReplayStyle.button)
                }
                if let day = text.updated {
                    Text("Last updated \(SpokenDate.day(day))")
                        .font(ReplayStyle.small)
                        .foregroundStyle(.secondary)
                }
            }
            .lineSpacing(2)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.horizontal)
            .padding(.vertical, 16)
        }
        .scrollEdgeEffectStyle(.hard, for: .top)
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .floatsOverThePhotograph()
    }
}

/// A line of its own that opens in the browser, or in Mail.
private struct OutwardLink: View {
    let words: String
    let address: URL?

    init(_ words: String, to address: URL?) {
        self.words = words
        self.address = address
    }

    var body: some View {
        if let address {
            Link(destination: address) { OutwardLabel(words) }
        }
    }
}

/// Everybody whose work is in the app: the musicians first, then the maps.
struct CreditsView: View {
    @State private var credits: Credits?

    var body: some View {
        List {
            if let credits {
                Section {} header: {
                    Text("Every song is a shorter version of the original, matched in loudness to the others.")
                        .font(ReplayStyle.body)
                        .foregroundStyle(ReplayStyle.secondInk)
                }
                ForEach(credits.musicians) { musician in
                    Section {
                        ForEach(musician.albums) { AlbumCredit(album: $0) }
                        ForEach(musician.licences) {
                            OutwardLink($0.name, to: AppLinks.web($0.address))
                        }
                    } header: {
                        CreditHeader(name: musician.name)
                    }
                    .rowOnGlass()
                }
                ForEach(credits.notices) { notice in
                    Section {
                        Text(notice.text)
                        ForEach(notice.links) {
                            OutwardLink($0.name, to: AppLinks.web($0.address))
                        }
                    } header: {
                        CreditHeader(name: notice.title)
                    }
                    .rowOnGlass()
                }
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .navigationTitle("Credits and licences")
        .navigationBarTitleDisplayMode(.inline)
        .floatsOverThePhotograph()
        .task { credits = try? Credits.load() }
    }
}

private struct CreditHeader: View {
    let name: String

    var body: some View {
        Text(name).foregroundStyle(ReplayStyle.ink)
    }
}

/// The songs from one album, and the way to the page they come from.
private struct AlbumCredit: View {
    let album: Credits.Album

    var body: some View {
        if let source = AppLinks.web(album.source) {
            Link(destination: source) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(album.titles, id: \.self) { Text($0) }
                    OutwardLabel(album.name)
                        .font(ReplayStyle.body)
                        .foregroundStyle(ReplayStyle.quietInk)
                }
            }
        }
    }
}
