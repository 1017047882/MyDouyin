import Foundation

// MARK: - Wire (internal/core/plugin_market.go and modeAISearch)

struct CorePluginMarketItem: Codable, Sendable, Hashable {
    var id: String
    @Lenient var label: String = ""
    @Lenient var description: String = ""
    @Lenient var author: String = ""
    @Lenient var version: String = ""
    @Lenient var installedVersion: String = ""
    /// "not_installed", "installed" or "update_available".
    @Lenient var state: String = ""
    @Lenient var accentColor: String = ""
    @Lenient var capabilities: [String] = []
    @Lenient var official: Bool = false
}

struct CorePluginMarketResponse: Codable, Sendable, Hashable {
    @Lenient var plugins: [CorePluginMarketItem] = []
}

struct CoreAISearchRequest: Codable, Sendable, Hashable {
    var prompt: String
}

struct CoreAISearchResponse: Codable, Sendable, Hashable {
    @Lenient var answer: String = ""
    @Lenient var items: [CoreMediaCard] = []
}

// MARK: - Domain

/// What a plugin declares it can do (internal/plugin Cap* names). Names the app does not know are dropped.
enum PluginCapability: String, Hashable, Sendable {
    case home
    case catalog
    case shortDrama = "short_drama"
    case calendar
    case detail
    case search
    case suggest
    case danmaku
    case aiSearch = "ai_search"
    case cookieAuth = "cookie_auth"

    static func parse(_ names: [String]) -> Set<PluginCapability> {
        Set(names.compactMap { PluginCapability(rawValue: $0.lowercased()) })
    }

    /// The chip the market shows; nil for what every plugin has.
    var marketLabel: String? {
        switch self {
        case .aiSearch: return "AI 找片"
        case .search: return "搜索"
        case .shortDrama: return "短剧"
        case .calendar: return "追剧表"
        case .danmaku: return "弹幕"
        case .cookieAuth: return "账号登录"
        case .home, .catalog, .detail, .suggest: return nil
        }
    }
}

enum PluginInstallState: Hashable, Sendable {
    case notInstalled
    case installed(version: String)
    case updateAvailable(installed: String, latest: String)
    case installing
}

struct PluginMarketEntry: Hashable, Sendable {
    let id: String
    let label: String
    let summary: String
    let author: String
    let version: String
    let accentHex: String
    let capabilities: Set<PluginCapability>
    let official: Bool
    var state: PluginInstallState

    /// The app's mode page for this plugin; nil when the app has none.
    var mode: ModeID? {
        ModeID(rawValue: id).flatMap { $0.isPlugin ? $0 : nil }
    }

    init?(wire: CorePluginMarketItem) {
        switch wire.state {
        case "not_installed": state = .notInstalled
        case "installed": state = .installed(version: wire.installedVersion)
        case "update_available": state = .updateAvailable(installed: wire.installedVersion, latest: wire.version)
        default: return nil
        }
        id = wire.id
        label = wire.label.isEmpty ? wire.id : wire.label
        summary = wire.description
        author = wire.author
        version = wire.version
        accentHex = wire.accentColor
        capabilities = PluginCapability.parse(wire.capabilities)
        official = wire.official
    }
}

/// POST /api/v1/modes/{mode}/ai_search: the plugin's answer and the titles it found.
struct PluginAISearchResult: Sendable {
    let answer: String
    let section: SearchSectionData
}

extension CoreMediaRepository {
    func aiSearch(prompt: String, mode: ModeID) async throws -> PluginAISearchResult {
        let response = try await client.aiSearch(mode: CoreModeID(mode), prompt: prompt)
        return PluginAISearchResult(
            answer: response.answer,
            section: SearchSectionData(
                id: "ai_search:\(mode.rawValue)", source: mode, title: "AI 找片 · \(mode.label)",
                items: response.items.map(card)
            )
        )
    }
}

extension AppStore {
    /// A plugin mode is only shown once the core has it installed; built-in modes always are.
    func isInstalled(_ mode: ModeID) -> Bool {
        guard mode.isPlugin, let installedPlugins else { return true }
        return installedPlugins[mode.rawValue] != nil
    }

    func pluginCapabilities(of mode: ModeID) -> Set<PluginCapability> {
        installedPlugins?[mode.rawValue] ?? []
    }

    func pluginMarket() async throws -> [PluginMarketEntry] {
        try await client().pluginMarket().compactMap(PluginMarketEntry.init(wire:))
    }

    /// Installs or updates the market's plugin, then reloads the modes it adds.
    func installPlugin(id: String) async throws {
        try await client().installMarketPlugin(id: id)
        await reloadPlugins()
    }

    func uninstallPlugin(id: String) async throws {
        try await client().removePlugin(id: id)
        await reloadPlugins()
    }

    func aiSearch(prompt: String, in mode: ModeID) async throws -> PluginAISearchResult {
        _ = try await client()
        guard let coreRepository else { throw AppStoreError.coreUnavailable(coreStateDescription) }
        return try await coreRepository.aiSearch(prompt: prompt, mode: mode)
    }
}
