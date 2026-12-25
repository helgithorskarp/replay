import Foundation

/// Where readers can reach the people behind Replay. Both are empty until the
/// owner has a public address for each, and a row that would lead nowhere is
/// not drawn. This repository is public: never put a personal address here.
enum AppLinks {
    /// An email address, such as the one on the App Store page.
    static let supportAddress = ""
    /// The web copy of the privacy policy that App Store Connect asks for.
    static let privacyPolicyAddress = ""

    /// The agreement every app without one of its own is licensed under.
    static let appleStandardAgreement = URL(
        string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    )

    static var contact: URL? { mail(to: supportAddress) }
    static var privacyPolicy: URL? { web(privacyPolicyAddress) }

    static func mail(to address: String) -> URL? {
        guard address.contains("@") else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [URLQueryItem(name: "subject", value: "Replay")]
        return components.url
    }

    static func web(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https",
              url.host() != nil else { return nil }
        return url
    }
}
