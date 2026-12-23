import UIKit
import UniformTypeIdentifiers

/// Hands a page address to the app. The app looks for its feed, because only it holds the token.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let message = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        message.numberOfLines = 0
        message.textAlignment = .center
        message.font = .preferredFont(forTextStyle: .headline)
        message.adjustsFontForContentSizeCategory = true
        message.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            message.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor)
        ])
        Task { await hand() }
    }

    private func hand() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }),
              let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            message.text = String(localized: "Share a web address to follow a feed.")
            try? await Task.sleep(for: .seconds(1.6))
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        AppGroup.leave(address: url.absoluteString)
        message.text = String(localized: "Open Five to follow this site.")
        try? await Task.sleep(for: .seconds(1.6))
        extensionContext?.completeRequest(returningItems: nil)
    }
}
