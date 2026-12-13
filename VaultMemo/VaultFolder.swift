import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum VaultError: LocalizedError {
    case empty, selectFolder
    var errorDescription: String? {
        switch self {
        case .empty: "Record or enter a sentence before saving."
        case .selectFolder: "Choose your vault folder again in Files to restore write access."
        }
    }
}

actor VaultFolder {
    private let defaults: UserDefaults
    private let bookmarkKey = "vaultBookmark"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func select(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw VaultError.selectFolder }
        defer { url.stopAccessingSecurityScopedResource() }
        try remember(url)
    }

    private func remember(_ url: URL) throws {
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                        relativeTo: nil)
        defaults.set(data, forKey: bookmarkKey)
    }

    func name() throws -> String? {
        guard defaults.data(forKey: bookmarkKey) != nil else { return nil }
        return try withFolder { $0.lastPathComponent }
    }

    private func withFolder<T>(_ body: (URL) throws -> T) throws -> T {
        guard let data = defaults.data(forKey: bookmarkKey) else { throw VaultError.selectFolder }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard url.startAccessingSecurityScopedResource() else { throw VaultError.selectFolder }
        defer { url.stopAccessingSecurityScopedResource() }
        if stale { try remember(url) }
        return try body(url)
    }

    func save(_ text: String, tasks: Bool) throws -> String {
        let date = Date()
        let note = try MarkdownNote.render(text, tasks: tasks, date: date)
        return try withFolder { try Self.write(note, to: $0, date: date) }
    }

    static func write(_ note: String, to folder: URL, date: Date) throws -> String {
        let stamp = date.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let name = "Voice Memo \(stamp) \(UUID().uuidString).md"
        let target = folder.appendingPathComponent(name)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: target, options: [], error: &coordinationError) { url in
            result = Result {
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try Data(note.utf8).write(to: url, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
        return name
    }
}

struct FolderPicker: UIViewControllerRepresentable {
    var onSelection: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSelection) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected: (URL?) -> Void
        init(_ selected: @escaping (URL?) -> Void) { self.selected = selected }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            selected(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { selected(nil) }
    }
}
