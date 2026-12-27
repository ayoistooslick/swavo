import UIKit
import UniformTypeIdentifiers

/// SWAVO share extension: receives photos, videos, files and links from any app's share sheet,
/// copies them into the shared App Group container and records them in the SWAVO inbox. The
/// main app drains the inbox when it becomes active and sends the items to a paired device.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let counter = Counter()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "Preparing items for SWAVO…"
        label.font = .preferredFont(forTextStyle: .headline)
        label.numberOfLines = 0
        label.textAlignment = .center
        spinner.startAnimating()
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
        collect()
    }

    private func collect() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finish(0)
            return
        }
        let container = ShareInbox.containerURL()
        let batch = container.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        let group = DispatchGroup()
        let lock = NSLock()
        var savedRels: [String] = []

        func save(_ name: String, _ write: (URL) -> Bool) {
            let safe = name.replacingOccurrences(of: "/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
            let target = batch.appendingPathComponent(safe.isEmpty ? "shared-\(self.counter.next())" : safe)
            if write(target) {
                let rel = target.path.replacingOccurrences(of: container.path + "/", with: "")
                lock.lock()
                savedRels.append(rel)
                lock.unlock()
            }
        }

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        var url: URL?
                        if let d = data as? Data { url = URL(dataRepresentation: d, relativeTo: nil) }
                        else if let u = data as? URL { url = u }
                        else if let s = data as? String { url = URL(string: s) }
                        guard let src = url else { return }
                        let scoped = src.startAccessingSecurityScopedResource()
                        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
                        save(src.lastPathComponent) { target in
                            (try? FileManager.default.copyItem(at: src, to: target)) != nil
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) ||
                            provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    let isMovie = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) &&
                        !provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                    let typeId = isMovie ? UTType.movie.identifier : UTType.image.identifier
                    group.enter()
                    provider.loadFileRepresentation(forTypeIdentifier: typeId) { src, _ in
                        defer { group.leave() }
                        guard let src = src else { return }
                        let ext = src.pathExtension.isEmpty ? (isMovie ? "mov" : "jpg") : src.pathExtension
                        let name = src.lastPathComponent.isEmpty ? "shared-\(self.counter.next()).\(ext)" : src.lastPathComponent
                        save(name.contains(".") ? name : "\(name).\(ext)") { target in
                            (try? FileManager.default.copyItem(at: src, to: target)) != nil
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    group.enter()
                    provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                        defer { group.leave() }
                        guard let text = (data as? String) ?? (data as? Data).flatMap({ String(data: $0, encoding: .utf8) }) else { return }
                        save("shared-\(self.counter.next()).txt") { target in
                            (try? Data(text.utf8).write(to: target)) != nil
                        }
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            ShareInbox.record(savedRels)
            self?.finish(savedRels.count)
        }
    }

    private func finish(_ count: Int) {
        spinner.stopAnimating()
        if count > 0 {
            label.text = "\(count) item(s) queued for SWAVO. Open SWAVO to send them to your paired device."
        } else {
            label.text = "Nothing to share. Select photos, videos or files."
        }
        let delay: TimeInterval = count > 0 ? 0.4 : 1.6
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }
}

/// Small thread-safe counter for generated file names.
final class Counter {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
