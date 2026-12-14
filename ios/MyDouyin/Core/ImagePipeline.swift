import CryptoKit
import Foundation
import UIKit

enum ImagePipelineError: Error, Equatable {
    case badStatus(Int)
    case undecodable
}

/// Decoded images by cache key. NSCache is thread-safe (Apple's NSCache docs), which
/// lets cells read it synchronously from the main thread while the pipeline fills it.
private final class ImageMemoryCache: @unchecked Sendable {
    private let cache = NSCache<NSString, UIImage>()

    init(costLimit: Int) {
        cache.totalCostLimit = costLimit
    }

    subscript(key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ image: UIImage, for key: String, cost: Int) {
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

/// Loads cover and avatar images: core image-proxy URLs on loopback without the
/// system proxy and with the core's token, HEIC decoded natively, a memory cache
/// and a bounded disk cache in Caches/ImageCache.
actor ImagePipeline {
    static let shared = ImagePipeline()

    /// HEIC first: the core then sends Hongguo's HEIC covers as they are instead of transcoding them.
    static let acceptHeader = "image/heic, image/jpeg, image/png, */*"

    private var endpoint: CoreEndpoint?
    private let loopbackSession: URLSession
    private let remoteSession: URLSession
    private let memory = ImageMemoryCache(costLimit: 64 << 20)
    private let diskDirectory: URL
    private let diskLimitBytes: Int
    private var diskBytes: Int?
    private var inFlight: [String: Task<UIImage, any Error>] = [:]

    init(
        diskDirectory: URL? = nil,
        diskLimitBytes: Int = 200 << 20,
        configuration: URLSessionConfiguration = .default
    ) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.diskDirectory = diskDirectory ?? caches.appending(path: "ImageCache", directoryHint: .isDirectory)
        self.diskLimitBytes = diskLimitBytes
        remoteSession = URLSession(configuration: configuration)
        loopbackSession = URLSession(configuration: CoreClient.loopbackConfiguration(configuration.copy() as! URLSessionConfiguration))
    }

    /// The running core, whose image URLs get its bearer token.
    func configure(endpoint: CoreEndpoint?) {
        self.endpoint = endpoint
    }

    /// The image if it is already in memory, for a cell to show at once without a fade.
    nonisolated func cachedImage(for url: URL) -> UIImage? {
        memory[Self.cacheKey(url)]
    }

    func image(for url: URL) async throws -> UIImage {
        let key = Self.cacheKey(url)
        if let image = memory[key] { return image }
        if let running = inFlight[key] { return try await running.value }
        // Not tied to the caller: a cell scrolled away still fills the cache for the next one.
        let task = Task { try await self.load(url, key: key) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private func load(_ url: URL, key: String) async throws -> UIImage {
        let file = diskDirectory.appending(path: key)
        if let data = try? Data(contentsOf: file), let image = await Self.decode(data) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            memory.set(image, for: key, cost: data.count)
            return image
        }
        var request = URLRequest(url: url)
        request.setValue(Self.acceptHeader, forHTTPHeaderField: "Accept")
        let loopback = Self.isLoopback(url)
        if loopback, let endpoint, isCoreURL(url, endpoint: endpoint) {
            request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await (loopback ? loopbackSession : remoteSession).data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ImagePipelineError.badStatus(http.statusCode)
        }
        guard let image = await Self.decode(data) else { throw ImagePipelineError.undecodable }
        memory.set(image, for: key, cost: data.count)
        store(data, at: file)
        return image
    }

    private static func decode(_ data: Data) async -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }

    // MARK: - Disk

    private func store(_ data: Data, at file: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        let total = (diskBytes ?? measureDisk()) + data.count
        diskBytes = total
        if total > diskLimitBytes {
            trimDisk()
        }
    }

    private func measureDisk() -> Int {
        diskEntries().reduce(0) { $0 + $1.size }
    }

    private func diskEntries() -> [(url: URL, size: Int, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: keys)) ?? []
        return files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { return nil }
            return (file, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
        }
    }

    /// Deletes the least recently used files down to three quarters of the limit.
    private func trimDisk() {
        var entries = diskEntries().sorted { $0.date < $1.date }
        var total = entries.reduce(0) { $0 + $1.size }
        let target = diskLimitBytes / 4 * 3
        while total > target, !entries.isEmpty {
            let oldest = entries.removeFirst()
            try? FileManager.default.removeItem(at: oldest.url)
            total -= oldest.size
        }
        diskBytes = total
    }

    // MARK: - URLs

    private func isCoreURL(_ url: URL, endpoint: CoreEndpoint) -> Bool {
        guard let base = URL(string: endpoint.apiBaseUrl) else { return false }
        return url.host == base.host && url.port == base.port
    }

    private static func isLoopback(_ url: URL) -> Bool {
        switch url.host?.lowercased() {
        case "127.0.0.1", "localhost", "::1", "[::1]": return true
        default: return false
        }
    }

    /// The URL without its `token`, which changes on every core start, hashed into a file name.
    static func cacheKey(_ url: URL) -> String {
        var stable = url.absoluteString
        if var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = components.percentEncodedQueryItems {
            let kept = items.filter { $0.name != "token" }
            components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
            stable = components.string ?? stable
        }
        return SHA256.hash(data: Data(stable.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
