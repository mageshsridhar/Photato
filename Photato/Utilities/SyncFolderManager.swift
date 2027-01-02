import Foundation

/// Live `NSFilePresenter` watching a connected iCloud Drive folder for remote edits from other devices.
nonisolated private final class SyncFolderPresenter: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let onChange: @Sendable () -> Void

    init(folderURL: URL, onChange: @escaping @Sendable () -> Void) {
        self.presentedItemURL = folderURL
        let queue = OperationQueue()
        queue.name = "com.mageshsridhar.photato.syncPresenter"
        queue.maxConcurrentOperationCount = 1
        self.presentedItemOperationQueue = queue
        self.onChange = onChange
        super.init()
    }

    func presentedItemDidChange() {
        onChange()
    }

    func presentedSubitemDidAppear(at url: URL) {
        onChange()
    }

    func presentedSubitemDidChange(at url: URL) {
        onChange()
    }

    func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        onChange()
        completionHandler(nil)
    }
}

/// Manages a user-selected persistent security-scoped sync folder (e.g. `iCloud Drive/Photato`)
/// across iPhone, iPad, and Mac — works on a free Apple ID with zero servers or CloudKit entitlements.
final class SyncFolderManager {
    private static let bookmarkKey = "photato.syncFolderBookmark.v1"
    private static let folderNameKey = "photato.syncFolderName.v1"

    private(set) var activeURL: URL?
    private(set) var folderName: String?
    private var isAccessingSecurityScope = false
    private var presenter: SyncFolderPresenter?

    isolated deinit {
        stopWatching()
        stopAccessingCurrentURL()
    }

    /// Resolves a previously bookmarked folder on launch and starts security-scoped access.
    @discardableResult
    func restoreBookmarkedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else {
            return nil
        }

        do {
            var isStale = false
            #if os(macOS)
            let url = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #else
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            #endif

            let accessed = url.startAccessingSecurityScopedResource()
            stopAccessingCurrentURL()
            activeURL = url
            isAccessingSecurityScope = accessed
            folderName = url.lastPathComponent.isEmpty
                ? (UserDefaults.standard.string(forKey: Self.folderNameKey) ?? "iCloud Drive")
                : url.lastPathComponent

            if isStale {
                try? persistBookmark(for: url)
            }
            return url
        } catch {
            clearStoredBookmark()
            return nil
        }
    }

    /// Connects a newly chosen folder from `.fileImporter`, persisting its security-scoped bookmark.
    func connect(url: URL) throws -> URL {
        let accessed = url.startAccessingSecurityScopedResource()
        do {
            try persistBookmark(for: url)
        } catch {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
            throw error
        }

        stopWatching()
        stopAccessingCurrentURL()
        activeURL = url
        isAccessingSecurityScope = accessed
        let name = url.lastPathComponent.isEmpty ? "iCloud Drive" : url.lastPathComponent
        folderName = name
        UserDefaults.standard.set(name, forKey: Self.folderNameKey)
        return url
    }

    func disconnect() {
        stopWatching()
        stopAccessingCurrentURL()
        activeURL = nil
        folderName = nil
        clearStoredBookmark()
    }

    func startWatching(onChange: @escaping @Sendable () -> Void) {
        stopWatching()
        guard let url = activeURL else { return }
        let newPresenter = SyncFolderPresenter(folderURL: url, onChange: onChange)
        NSFileCoordinator.addFilePresenter(newPresenter)
        presenter = newPresenter
    }

    func stopWatching() {
        if let presenter {
            NSFileCoordinator.removeFilePresenter(presenter)
            self.presenter = nil
        }
    }

    private func persistBookmark(for url: URL) throws {
        #if os(macOS)
        let data = try url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #else
        let data = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        #endif
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
    }

    private func clearStoredBookmark() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.folderNameKey)
    }

    private func stopAccessingCurrentURL() {
        if isAccessingSecurityScope, let activeURL {
            activeURL.stopAccessingSecurityScopedResource()
        }
        isAccessingSecurityScope = false
    }
}
