import UIKit

extension Notification.Name {
    static let myDouyinModeDidChange = Notification.Name("MyDouyin.ModeDidChange")
    static let myDouyinSettingsDidChange = Notification.Name("MyDouyin.SettingsDidChange")
    static let myDouyinAudioDidChange = Notification.Name("MyDouyin.AudioDidChange")
    static let myDouyinLibraryDidChange = Notification.Name("MyDouyin.LibraryDidChange")
    static let myDouyinCompanionDidChange = Notification.Name("MyDouyin.CompanionDidChange")
    static let myDouyinCoreStateDidChange = Notification.Name("MyDouyin.CoreStateDidChange")
}

/// Bridge from AppStore / MiniAudioBar / AppRouter into the native audio player engine.
@MainActor
protocol AudioPlaybackControlling: AnyObject {
    func start(card: MediaCard, episodeIndex: Int)
    func togglePlayPause()
    func seek(seconds: Int)
    func selectEpisode(index: Int)
    func setSpeed(_ speed: Float)
    func stop()
}

/// Central single-source-of-truth state container on `@MainActor`.
@MainActor
final class AppStore {
    static let shared = AppStore(repository: MockMediaRepository.shared)

    let repository: MediaRepository

    /// Live Go core transport, attached once `CoreRuntime.shared.start()` succeeds.
    private(set) var coreClient: CoreClient?
    private(set) var coreRepository: CoreMediaRepository?
    private(set) var coreState: CoreRuntimeState = .stopped
    var isCoreReady: Bool { coreClient != nil }

    /// Native audio playback controller (implemented by `AudioPlaybackManager` in Wave 2B).
    var audioPlaybackDelegate: (any AudioPlaybackControlling)?

    func attachCore(state: CoreRuntimeState, client: CoreClient?, repository: CoreMediaRepository?) {
        self.coreState = state
        self.coreClient = client
        self.coreRepository = repository
        NotificationCenter.default.post(name: .myDouyinCoreStateDidChange, object: self)
    }

    func updateActiveAudio(_ state: AudioTrackState?) {
        activeAudio = state
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    private(set) var activeMode: ModeID = .douyin
    private(set) var rememberedModes: [ModeGroup: ModeID] = [
        .shortVideo: .douyin,
        .hongguo: .hongguo,
        .videoCommunity: .bili,
        .vodDrama: .renren,
        .liveHub: .live,
        .readListen: .fanqie,
    ]
    private(set) var selectedChannelByMode: [ModeID: String] = [:]
    private(set) var hongguoFilter: String = "双星"
    private(set) var hongguoCompactList: Bool = false

    var settings = AppSettings() {
        didSet {
            NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
        }
    }

    private(set) var modeStatuses: [ModeID: ModeStatusInfo]
    private(set) var watchHistory: [MediaCard]
    private(set) var collections: [MediaCard]
    private(set) var bookshelf: [MediaCard]
    private(set) var tvboxSources: [TvboxSourceItem]
    private(set) var companions: [CompanionDevice]
    private(set) var recentSearches: [String] = ["乐山跷脚牛肉", "我只是个开乐坊的", "人生切割术", "4K 航拍"]

    /// Persistent background audio track (Ximalaya / audiobook) powering the floating mini bar.
    private(set) var activeAudio: AudioTrackState?

    init(repository: MediaRepository) {
        self.repository = repository
        self.modeStatuses = repository.modeStatuses()
        self.watchHistory = repository.initialHistory()
        self.collections = repository.initialCollections()
        self.bookshelf = repository.initialBookshelf()
        self.tvboxSources = repository.tvboxSources()
        self.companions = repository.companions()
    }

    var visibleGroups: [ModeGroup] {
        ModeGroup.allCases.filter { !visibleModes(in: $0).isEmpty }
    }

    func visibleModes(in group: ModeGroup) -> [ModeID] {
        let filtered = group.modes.filter { !settings.hiddenModes.contains($0) }
        return filtered
    }

    func primaryMode(for group: ModeGroup) -> ModeID {
        let visible = visibleModes(in: group)
        if let current = rememberedModes[group], visible.contains(current) {
            return current
        }
        return visible.first ?? group.modes[0]
    }

    func selectMode(_ mode: ModeID) {
        activeMode = mode
        rememberedModes[mode.group] = mode
        NotificationCenter.default.post(name: .myDouyinModeDidChange, object: self)
    }

    func selectOrCycleGroup(_ group: ModeGroup) {
        let visible = visibleModes(in: group)
        guard !visible.isEmpty else { return }
        if activeMode.group == group, visible.count > 1, let idx = visible.firstIndex(of: activeMode) {
            let next = visible[(idx + 1) % visible.count]
            selectMode(next)
        } else {
            selectMode(primaryMode(for: group))
        }
    }

    func activeChannelId(for mode: ModeID) -> String {
        if let saved = selectedChannelByMode[mode] {
            return saved
        }
        return repository.channels(for: mode).first?.id ?? "default"
    }

    func selectChannel(_ channelId: String, for mode: ModeID) {
        selectedChannelByMode[mode] = channelId
    }

    func setHongguoFilter(_ value: String) {
        hongguoFilter = value
    }

    func toggleHongguoLayout() {
        hongguoCompactList.toggle()
    }

    func cycleAppearance() {
        let all = AppAppearanceMode.allCases
        let next = all[(all.firstIndex(of: settings.appearance)! + 1) % all.count]
        settings.appearance = next
    }

    func toggleModeVisibility(_ mode: ModeID) -> Bool {
        let allVisible = ModeID.allCases.filter { !settings.hiddenModes.contains($0) }
        if !settings.hiddenModes.contains(mode) && allVisible.count <= 1 {
            return false
        }
        if settings.hiddenModes.contains(mode) {
            settings.hiddenModes.remove(mode)
        } else {
            settings.hiddenModes.insert(mode)
            if activeMode == mode, let fallback = ModeID.allCases.first(where: { !settings.hiddenModes.contains($0) }) {
                selectMode(fallback)
            }
        }
        return true
    }

    func toggleSignIn(for mode: ModeID) {
        guard var status = modeStatuses[mode] else { return }
        status.signedIn.toggle()
        status.accountName = status.signedIn ? "\(mode.label)用户" : ""
        modeStatuses[mode] = status
        NotificationCenter.default.post(name: .myDouyinSettingsDidChange, object: self)
    }

    // MARK: - Library & History

    func recordHistory(_ card: MediaCard) {
        watchHistory.removeAll { $0.id == card.id && $0.source == card.source }
        watchHistory.insert(card, at: 0)
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func removeHistory(_ card: MediaCard) {
        watchHistory.removeAll { $0.id == card.id && $0.source == card.source }
        NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
    }

    func toggleCollection(_ card: MediaCard) -> Bool {
        if let idx = collections.firstIndex(where: { $0.id == card.id && $0.source == card.source }) {
            collections.remove(at: idx)
            NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
            return false
        } else {
            collections.insert(card, at: 0)
            NotificationCenter.default.post(name: .myDouyinLibraryDidChange, object: self)
            return true
        }
    }

    func isCollected(_ card: MediaCard) -> Bool {
        collections.contains { $0.id == card.id && $0.source == card.source }
    }

    func addRecentSearch(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentSearches.removeAll { $0 == trimmed }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 12 {
            recentSearches = Array(recentSearches.prefix(12))
        }
    }

    func clearRecentSearches() {
        recentSearches.removeAll()
    }

    // MARK: - Audio Bar State (Ximalaya)

    func startAudio(from card: MediaCard, episodeIndex: Int = 0) {
        recordHistory(card)
        if let delegate = audioPlaybackDelegate {
            delegate.start(card: card, episodeIndex: episodeIndex)
            return
        }
        activeAudio = repository.audioTrack(for: card)
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func toggleAudioPlayPause() {
        if let delegate = audioPlaybackDelegate {
            delegate.togglePlayPause()
            return
        }
        guard var track = activeAudio else { return }
        track.isPlaying.toggle()
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func updateAudioProgress(seconds: Int) {
        if let delegate = audioPlaybackDelegate {
            delegate.seek(seconds: seconds)
            return
        }
        guard var track = activeAudio else { return }
        track.currentSec = min(max(0, seconds), track.durationSec)
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func selectAudioEpisode(index: Int) {
        if let delegate = audioPlaybackDelegate {
            delegate.selectEpisode(index: index)
            return
        }
        guard var track = activeAudio, index >= 0, index < track.playlist.count else { return }
        track.currentIndex = index
        track.currentSec = 0
        track.isPlaying = true
        activeAudio = AudioTrackState(
            card: track.card,
            trackTitle: track.playlist[index].title,
            albumTitle: track.albumTitle,
            anchor: track.anchor,
            isPlaying: true,
            currentSec: 0,
            durationSec: track.playlist[index].durationSec,
            speed: track.speed,
            transcriptLines: track.transcriptLines,
            playlist: track.playlist,
            currentIndex: index
        )
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func updateAudioSpeed(_ speed: Float) {
        if let delegate = audioPlaybackDelegate {
            delegate.setSpeed(speed)
            return
        }
        guard var track = activeAudio else { return }
        track.speed = speed
        activeAudio = track
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    func dismissAudio() {
        if let delegate = audioPlaybackDelegate {
            delegate.stop()
            return
        }
        activeAudio = nil
        NotificationCenter.default.post(name: .myDouyinAudioDidChange, object: self)
    }

    // MARK: - Companion Actions

    func activateCompanion(id: String) {
        companions = companions.map { peer in
            CompanionDevice(
                id: peer.id,
                name: peer.name,
                host: peer.host,
                port: peer.port,
                version: peer.version,
                online: peer.online,
                active: peer.id == id,
                capabilities: peer.capabilities,
                lastSyncText: peer.id == id ? "刚刚同步" : peer.lastSyncText
            )
        }
        NotificationCenter.default.post(name: .myDouyinCompanionDidChange, object: self)
    }

    func addManualCompanion(name: String, host: String, port: Int) {
        let peer = CompanionDevice(
            id: "peer-\(UUID().uuidString.prefix(6))",
            name: name.isEmpty ? "伴侣 \(host)" : name,
            host: host,
            port: port,
            version: "v0.3.12",
            online: true,
            active: true,
            capabilities: ["账号加密同步", "TVBox T3 引擎", "历史续播"],
            lastSyncText: "刚刚配对"
        )
        companions = [peer] + companions.map {
            CompanionDevice(id: $0.id, name: $0.name, host: $0.host, port: $0.port, version: $0.version, online: $0.online, active: false, capabilities: $0.capabilities, lastSyncText: $0.lastSyncText)
        }
        NotificationCenter.default.post(name: .myDouyinCompanionDidChange, object: self)
    }
}
