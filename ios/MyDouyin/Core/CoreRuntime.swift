import CFNetwork
import Foundation
import UIKit
#if canImport(MyDouyinCore)
import MyDouyinCore
#endif

/// Where the Go core is.
enum CoreRuntimeState: Sendable, Equatable {
    case stopped
    case running(CoreEndpoint)
    /// MyDouyinCore.xcframework is not linked into this build.
    case unavailable
    case failed(String)

    var endpoint: CoreEndpoint? {
        if case .running(let endpoint) = self { return endpoint }
        return nil
    }
}

/// Starts, trims and stops the in-process Go core through its C ABI
/// (`MyDouyinCoreStart/Stop/Trim/FreeString`). An external endpoint (a core
/// started elsewhere, or a test server) skips the C calls.
actor CoreRuntime {
    static let shared = CoreRuntime()

    private let externalEndpoint: CoreEndpoint?
    private(set) var state: CoreRuntimeState = .stopped
    private var memoryWarningObserver: (any NSObjectProtocol)?

    init(externalEndpoint: CoreEndpoint? = nil) {
        self.externalEndpoint = externalEndpoint
    }

    /// Starts the core once; later calls answer the running state.
    @discardableResult
    func start() async -> CoreRuntimeState {
        if case .running = state { return state }
        if let externalEndpoint {
            state = .running(externalEndpoint)
            await ImagePipeline.shared.configure(endpoint: externalEndpoint)
            return state
        }
        #if canImport(MyDouyinCore)
        do {
            let paths = try Self.directories()
            let config = await Self.startConfig()
            let configJSON = String(decoding: try CoreJSON.encoder().encode(config), as: UTF8.self)
            let raw = paths.data.withCString { data in
                paths.cache.withCString { cache in
                    configJSON.withCString { json in
                        MyDouyinCoreStart(
                            UnsafeMutablePointer(mutating: data),
                            UnsafeMutablePointer(mutating: cache),
                            UnsafeMutablePointer(mutating: json)
                        )
                    }
                }
            }
            guard let raw else {
                state = .failed("内核没有返回启动信息")
                return state
            }
            let infoJSON = String(cString: raw)
            MyDouyinCoreFreeString(raw)
            let endpoint = try CoreJSON.decoder().decode(CoreEndpoint.self, from: Data(infoJSON.utf8))
            if !endpoint.error.isEmpty {
                state = .failed(endpoint.error)
            } else {
                state = .running(endpoint)
                await ImagePipeline.shared.configure(endpoint: endpoint)
                observeMemoryWarnings()
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
        return state
        #else
        state = .unavailable
        return state
        #endif
    }

    func stop() async {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
            self.memoryWarningObserver = nil
        }
        guard case .running = state else { return }
        #if canImport(MyDouyinCore)
        if externalEndpoint == nil {
            MyDouyinCoreStop()
        }
        #endif
        state = .stopped
        await ImagePipeline.shared.configure(endpoint: nil)
    }

    /// Asks the core to drop caches; `level` follows Android's onTrimMemory levels.
    func trim(level: Int) {
        guard case .running = state, externalEndpoint == nil else { return }
        #if canImport(MyDouyinCore)
        MyDouyinCoreTrim(Int32(clamping: level))
        #endif
    }

    private func observeMemoryWarnings() {
        guard memoryWarningObserver == nil else { return }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { await self?.trim(level: 15) }
        }
    }

    // MARK: - Start inputs

    /// Application Support (private to the user, 0700) and Caches/MyDouyinCore.
    private static func directories() throws -> (data: String, cache: String) {
        let fm = FileManager.default
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path)
        let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "MyDouyinCore", directoryHint: .isDirectory)
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        return (support.path, caches.path)
    }

    private static let deviceIDKey = "MyDouyinCore.deviceId"

    private static func startConfig() async -> CoreStartConfig {
        let defaults = UserDefaults.standard
        let deviceID: String
        if let saved = defaults.string(forKey: deviceIDKey), !saved.isEmpty {
            deviceID = saved
        } else {
            deviceID = UUID().uuidString.lowercased()
            defaults.set(deviceID, forKey: deviceIDKey)
        }
        let deviceName = await MainActor.run { UIDevice.current.name }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return CoreStartConfig(
            deviceId: deviceID,
            deviceName: deviceName,
            appVersion: version + "-ios",
            systemProxy: currentSystemProxyURL(),
            enableRemoteWeb: false
        )
    }

    /// The system HTTP proxy as "http://host:port", or "" when there is none or only a PAC file.
    nonisolated static func currentSystemProxyURL() -> String {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return ""
        }
        return proxyURL(fromSystemSettings: settings)
    }

    nonisolated static func proxyURL(fromSystemSettings settings: [String: Any]) -> String {
        let enabled = (settings[kCFNetworkProxiesHTTPEnable as String] as? NSNumber)?.boolValue ?? false
        guard enabled,
              let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String,
              !host.trimmingCharacters(in: .whitespaces).isEmpty,
              let port = (settings[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue,
              port > 0 else {
            return ""
        }
        let bracketed = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "http://\(bracketed):\(port)"
    }
}
