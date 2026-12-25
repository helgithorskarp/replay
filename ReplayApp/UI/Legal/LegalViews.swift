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
        let sections = document.text.sections
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(sections.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 8) {
                        if let title = sections[index].title {
                            Text(title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(sections[index].paragraphs, id: \.self) { paragraph in
                            Text(paragraph)
                                .font(.body)
                                .foregroundStyle(sections[index].title == nil ? .secondary : .primary)
                        }
                    }
                }
                switch document {
                case .privacy:
                    if let contact = AppLinks.contact {
                        Link(
                            "Questions: \(AppLinks.name(of: AppLinks.supportAddress))",
                            destination: contact
                        )
                    }
                    if let web = AppLinks.privacyPolicy {
                        Link("This policy on the web", destination: web)
                    }
                case .terms:
                    if let agreement = AppLinks.appleStandardAgreement {
                        Link("Apple’s standard agreement", destination: agreement)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CreditsView: View {
    @State private var credits: Credits?

    var body: some View {
        List {
            if let credits {
                ForEach(credits.notices) { notice in
                    Section(notice.title) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(notice.text)
                            Text(notice.licence)
                                .foregroundStyle(.secondary)
                            ForEach(notice.links, id: \.self) { address in
                                Text(verbatim: address)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
                ForEach(Credits.Licence.allCases) { licence in
                    let songs = credits.songs(under: licence)
                    if !songs.isEmpty {
                        Section {
                            ForEach(songs) { SongCredit(song: $0) }
                        } header: {
                            Text("Music, \(licence.name)")
                        } footer: {
                            Text(verbatim: licence.address)
                                .textSelection(.enabled)
                        }
                    }
                }
                Section {
                } footer: {
                    Text("Each song is a shorter version of the original, matched in loudness to the others.")
                }
            }
        }
        .navigationTitle("Credits and licences")
        .navigationBarTitleDisplayMode(.inline)
        .task { credits = try? Credits.load() }
    }
}

private struct SongCredit: View {
    let song: Credits.Song

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(song.title)
            Text(song.artist)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(verbatim: song.source)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(song.title), \(song.artist), \(song.licence?.name ?? "")")
    }
}
