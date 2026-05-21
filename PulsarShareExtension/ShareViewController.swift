import Cocoa
import UniformTypeIdentifiers

final class ShareViewController: NSViewController {
    private var didStartImport = false

    override func loadView() {
        let label = NSTextField(labelWithString: "Opening in Pulsar...")
        label.alignment = .center
        label.font = .systemFont(ofSize: NSFont.systemFontSize)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 90))
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        view = container
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !didStartImport else { return }
        didStartImport = true
        openFirstSharedFile()
    }

    private func openFirstSharedFile() {
        let attachments = extensionContext?.inputItems
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] } ?? []

        guard let provider = attachments.first(where: acceptsSharedFile(_:)) else {
            complete()
            return
        }

        let typeIdentifier = preferredTypeIdentifier(for: provider)
        provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { [weak self] item, _ in
            DispatchQueue.main.async {
                self?.handleLoadedItem(item)
            }
        }
    }

    private func acceptsSharedFile(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        || provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier)
        || provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
    }

    private func preferredTypeIdentifier(for provider: NSItemProvider) -> String {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return UTType.fileURL.identifier
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) {
            return UTType.audio.identifier
        }

        return UTType.movie.identifier
    }

    private func handleLoadedItem(_ item: NSSecureCoding?) {
        if let fileURL = item as? URL {
            openInPulsar(fileURL)
            return
        }

        if let data = item as? Data,
           let fileURL = URL(dataRepresentation: data, relativeTo: nil) {
            openInPulsar(fileURL)
            return
        }

        complete()
    }

    private func openInPulsar(_ fileURL: URL) {
        var components = URLComponents()
        components.scheme = "pulsar"
        components.host = "open"
        components.queryItems = [
            URLQueryItem(name: "url", value: fileURL.absoluteString)
        ]

        guard let pulsarURL = components.url else {
            complete()
            return
        }

        extensionContext?.open(pulsarURL) { [weak self] _ in
            self?.complete()
        }
    }

    private func complete() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
