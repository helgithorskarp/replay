import Foundation

/// Where readers can reach the people behind the app. A row that would lead
/// nowhere is not drawn. This repository is public: never put a personal
/// address here.
enum AppLinks {
    /// An email address or a web page, the same one as on the App Store page.
    static let supportAddress = "https://github.com/helgithorskarp/replay/issues"
    /// The web copy of the privacy policy that App Store Connect asks for.
    static let privacyPolicyAddress =
        "https://github.com/helgithorskarp/replay/blob/main/ReplayApp/UI/Legal/PrivacyPolicy.md"

    /// The agreement every app without one of its own is licensed under.
    static let appleStandardAgreement = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    )

    static var contact: URL? { mail(to: supportAddress) ?? web(supportAddress) }
    /// Where the Contact row leads, for whoever wants to know before a tap.
    static var contactPlace: String? {
        contact.map { $0.scheme == "mailto" ? supportAddress : $0.host() ?? "" }
    }
    static var privacyPolicy: URL? { web(privacyPolicyAddress) }

    static func mail(to address: String) -> URL? {
        guard address.contains("@") else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: Wordmark.name)]
        return components.url
    }

    static func web(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https",
              url.host() != nil else { return nil }
        return url
    }
}
