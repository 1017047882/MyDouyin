import AVFoundation
import AVKit
import UIKit

/// Timing rules shared by the video and audio players, kept pure so tests can pin them.
enum PlaybackMath {
    /// Where a VOD stream starts: the resume point, or past the intro when skipping it.
    static func startPosition(resumeSec: Int, skipIntroSec: Int, skipIntro: Bool, isLive: Bool) -> Int {
        guard !isLive else { return 0 }
        let resume = max(0, resumeSec)
        if skipIntro, skipIntroSec > 0, resume < skipIntroSec { return skipIntroSec }
        return resume
    }

    /// Whether playback reached the outro the core marked, which counts as the end.
    static func reachedOutro(positionSec: Double, durationSec: Double, skipOutroSec: Int, skipOutro: Bool, isLive: Bool) -> Bool {
        guard !isLive, skipOutro, skipOutroSec > 0, durationSec > Double(skipOutroSec) else { return false }
        return positionSec >= durationSec - Double(skipOutroSec)
    }

    /// A finite whole second inside `0...duration` (any non-negative value when the duration is unknown).
    static func clampedSeconds(_ value: Double, durationSec: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        guard durationSec.isFinite, durationSec > 0 else { return Int(value) }
        return Int(min(value, durationSec))
    }

    static func clampedRate(_ rate: Float) -> Float {
        min(max(rate, 0.5), 2.0)
    }

    /// The player volume for the core's loudness gain. `AVPlayer.volume` and `AVAudioMix` both
    /// stop at 1, so a gain above 1 plays at full volume rather than boosting.
    static func playerVolume(gain: Float, loudnessNorm: Bool, isLive: Bool) -> Float {
        guard loudnessNorm, !isLive, gain.isFinite, gain > 0 else { return 1 }
        return min(gain, 1)
    }
}

extension Notification.Name {
    /// A player started with sound and the others should pause. `object` is the poster's group:
    /// players in one group (the tiles of a live grid) keep playing together.
    static let myDouyinPlaybackWillStart = Notification.Name("MyDouyin.PlaybackWillStart")
}

/// A view whose layer is the player's `AVPlayerLayer`.
final class PlayerVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// What to ask the core to play.
struct PlaybackRequest: Hashable, Sendable {
    var card: MediaCard
    var routeId: String = ""
    var episodeIndex: Int = 0
    var episodeId: String = ""
    var quality: String = ""
    var audioQuality: String = ""
    var keepLive: Bool = false
}

struct PlaybackState: Equatable {
    var isLoading = false
    var isBuffering = false
    /// The user's intent: true while playing or waiting to play.
    var isPlaying = false
    /// The first video frame is on screen, so the cover can go.
    var isReadyForDisplay = false
    var currentSec: Double = 0
    var durationSec: Double = 0
    var videoSize: CGSize = .zero
    var errorMessage: String?
    var session: PlaySessionData?
}

/// One video stream from the core on an `AVPlayer`: resolves the session, plays it, reports
/// progress and always releases the core's session (and its loopback proxy) when done.
@MainActor
final class PlaybackEngine {
    static let progressInterval: TimeInterval = 5

    let videoView = PlayerVideoView()
    var onStateChange: ((PlaybackState) -> Void)?
    /// The stream ended, or reached the outro the core marked.
    var onEnded: (() -> Void)?

    private(set) var state = PlaybackState() {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    private(set) var request: PlaybackRequest?
    /// A finished download playing locally; Retry reattaches it instead of asking the core.
    private var offlineSession: PlaySessionData?
    private(set) var rate: Float = 1

    var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    /// Keeps the sound going when the app leaves the screen or the phone locks (听抖音); otherwise
    /// iOS pauses a video player in the background.
    var continuesInBackground: Bool {
        get { player.audiovisualBackgroundPlaybackPolicy == .continuesIfPossible }
        set { player.audiovisualBackgroundPlaybackPolicy = newValue ? .continuesIfPossible : .automatic }
    }

    /// Engines sharing a group do not pause each other; by default each engine is its own group.
    weak var group: AnyObject?

    private let store: AppStore
    private let player = AVPlayer()
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var pendingStartSec: Int?
    private var endedFired = false
    private var lastReport = Date.distantPast
    private var observations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private nonisolated(unsafe) var timeObserver: Any?
    private nonisolated(unsafe) var noteTokens: [NSObjectProtocol] = []
    private nonisolated(unsafe) var exclusivityToken: NSObjectProtocol?
    private var pip: AVPictureInPictureController?

    init(store: AppStore) {
        self.store = store
        rate = PlaybackMath.clampedRate(store.settings.defaultSpeed)
        player.automaticallyWaitsToMinimizeStalling = true
        videoView.playerLayer.player = player
        videoView.playerLayer.videoGravity = .resizeAspect
        observations = [
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.syncPlayerStatus() }
            },
            videoView.playerLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
                Task { @MainActor in self?.syncPlayerStatus() }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        exclusivityToken = NotificationCenter.default.addObserver(forName: .myDouyinPlaybackWillStart, object: nil, queue: .main) { [weak self] note in
            let poster = note.object.map { ObjectIdentifier($0 as AnyObject) }
            MainActor.assumeIsolated {
                guard let self, poster != ObjectIdentifier(self.group ?? self) else { return }
                self.pause()
            }
        }
    }

    deinit {
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        if let exclusivityToken { NotificationCenter.default.removeObserver(exclusivityToken) }
    }

    /// Tells the other players to pause, unless this one is muted.
    private func claimAudio() {
        guard !player.isMuted else { return }
        NotificationCenter.default.post(name: .myDouyinPlaybackWillStart, object: group ?? self)
    }

    /// The position the player is at right now, in seconds.
    var currentSeconds: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }

    // MARK: - Opening

    /// Asks the core for `request` and plays it, closing the stream before. `startAt` overrides
    /// the session's resume point. Without a core this is a preview: the state stays idle.
    func open(_ request: PlaybackRequest, startAt: Int? = nil, autoplay: Bool = true) {
        releaseSession(flush: true)
        generation += 1
        let token = generation
        self.request = request
        offlineSession = nil
        state = PlaybackState(isLoading: store.coreRepository != nil, isPlaying: autoplay)
        guard let repository = store.coreRepository else { return }
        let client = store.coreClient
        loadTask = Task { [weak self] in
            do {
                let session = try await repository.play(
                    request.card, routeId: request.routeId, episodeIndex: request.episodeIndex,
                    episodeId: request.episodeId, quality: request.quality, audioQuality: request.audioQuality,
                    keepLive: request.keepLive
                )
                guard let self, token == self.generation, !Task.isCancelled else {
                    if let client, !session.sessionId.isEmpty { try? await client.closePlay(sessionId: session.sessionId) }
                    return
                }
                self.attach(session, startAt: startAt)
            } catch {
                guard let self, token == self.generation, !(error is CancellationError) else { return }
                self.state.isLoading = false
                self.state.errorMessage = Self.message(for: error)
            }
        }
    }

    /// Plays a finished download from disk or the core's local HLS bundle, without /api/v1/play.
    /// A nil `session` (the file is gone) shows the error instead.
    func openOffline(_ session: PlaySessionData?, card: MediaCard, startAt: Int? = nil) {
        releaseSession(flush: true)
        generation += 1
        request = PlaybackRequest(card: card)
        offlineSession = session
        state = PlaybackState(isLoading: session != nil, isPlaying: true)
        guard let session else {
            state.errorMessage = "离线文件已不存在，请在片库「离线下载」里重新下载"
            return
        }
        attach(session, startAt: startAt)
    }

    /// Opens the last request again, for a Retry button.
    func retry() {
        let position = state.currentSec > 1 ? Int(state.currentSec) : nil
        if let offlineSession, let request {
            openOffline(offlineSession, card: request.card, startAt: position)
            return
        }
        guard let request else { return }
        open(request, startAt: position)
    }

    /// Reopens the current stream at another quality, route or episode, keeping the position for a quality change.
    func reopen(_ change: (inout PlaybackRequest) -> Void, keepPosition: Bool) {
        guard var next = request else { return }
        change(&next)
        let position = keepPosition && !(state.session?.card.isLive ?? false) ? Int(currentSeconds) : nil
        open(next, startAt: position, autoplay: state.isPlaying)
    }

    private func attach(_ session: PlaySessionData, startAt: Int?) {
        state.session = session
        state.durationSec = Double(session.durationSec)
        guard let url = session.streamURL else {
            state.isLoading = false
            state.errorMessage = "内核没有返回可播放的地址"
            return
        }
        Self.activateAudioSession(mode: .moviePlayback)
        var options: [String: Any] = [:]
        if !session.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = session.headers }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        if session.card.isLive { item.preferredForwardBufferDuration = 4 }
        observe(item)
        endedFired = false
        lastReport = Date()
        pendingStartSec = startAt ?? PlaybackMath.startPosition(
            resumeSec: session.resumePositionSec, skipIntroSec: session.skipIntroSec,
            skipIntro: store.settings.skipIntroOutro, isLive: session.card.isLive
        )
        player.replaceCurrentItem(with: item)
        applyVolume()
        if state.isPlaying {
            claimAudio()
            player.playImmediately(atRate: rate)
        }
        if pip == nil, AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: videoView.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
        }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations = [
            item.observe(\.status) { [weak self] _, _ in
                Task { @MainActor in self?.itemStatusChanged() }
            },
            item.observe(\.presentationSize) { [weak self] item, _ in
                let size = item.presentationSize
                Task { @MainActor in
                    guard let self, size.width > 0, size.height > 0, self.state.videoSize != size else { return }
                    self.state.videoSize = size
                }
            },
        ]
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        noteTokens = [
            NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireEnded() }
            },
            NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fail("播放中断，请重试") }
            },
        ]
    }

    private func itemStatusChanged() {
        guard let item = player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            state.isLoading = false
            if item.presentationSize.width > 0, item.presentationSize.height > 0 {
                state.videoSize = item.presentationSize
            }
            if let start = pendingStartSec, start > 0 {
                player.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            pendingStartSec = nil
            syncPlayerStatus()
        case .failed:
            fail(item.error?.localizedDescription ?? "无法播放这个视频")
        default:
            break
        }
    }

    private func fail(_ message: String) {
        state.isLoading = false
        state.isBuffering = false
        state.errorMessage = message
    }

    // MARK: - Controls

    func play() {
        state.isPlaying = true
        if endedFired, state.session?.card.isLive == false {
            endedFired = false
            player.seek(to: .zero)
        }
        claimAudio()
        player.playImmediately(atRate: rate)
    }

    func pause() {
        guard state.isPlaying else { return }
        state.isPlaying = false
        player.pause()
        reportProgress(flush: true)
    }

    func togglePlayPause() {
        state.isPlaying ? pause() : play()
    }

    func seek(to seconds: Double) {
        let target = max(0, seconds)
        endedFired = false
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        state.currentSec = target
    }

    func setRate(_ newRate: Float) {
        rate = PlaybackMath.clampedRate(newRate)
        if state.isPlaying, player.currentItem != nil { player.rate = rate }
    }

    func setVideoGravity(_ gravity: AVLayerVideoGravity) {
        videoView.playerLayer.videoGravity = gravity
    }

    /// Re-reads the loudness setting.
    func applyVolume() {
        guard let session = state.session else { return }
        player.volume = PlaybackMath.playerVolume(gain: session.volumeGain, loudnessNorm: store.settings.loudnessNorm, isLive: session.card.isLive)
    }

    /// Starts or stops picture in picture; false when this device cannot do it.
    @discardableResult
    func togglePictureInPicture() -> Bool {
        guard let pip, pip.isPictureInPicturePossible || pip.isPictureInPictureActive else { return false }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
        return true
    }

    /// Flushes progress, releases the core's session and empties the player.
    func close() {
        releaseSession(flush: true)
        generation += 1
        request = nil
        offlineSession = nil
        state = PlaybackState()
    }

    // MARK: - Progress

    private func tick() {
        guard let item = player.currentItem, let session = state.session else { return }
        let position = currentSeconds
        let itemDuration = item.duration.seconds
        let duration = itemDuration.isFinite && itemDuration > 0 ? itemDuration : Double(session.durationSec)
        state.currentSec = position
        state.durationSec = duration
        guard state.isPlaying, !endedFired else { return }
        if PlaybackMath.reachedOutro(
            positionSec: position, durationSec: duration, skipOutroSec: session.skipOutroSec,
            skipOutro: store.settings.skipIntroOutro, isLive: session.card.isLive
        ) {
            fireEnded()
            return
        }
        if Date().timeIntervalSince(lastReport) >= Self.progressInterval {
            reportProgress()
        }
    }

    private func syncPlayerStatus() {
        state.isBuffering = state.isPlaying && player.currentItem != nil && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        state.isReadyForDisplay = videoView.playerLayer.isReadyForDisplay
    }

    private func fireEnded() {
        guard !endedFired else { return }
        endedFired = true
        reportProgress(finished: true, flush: true)
        player.pause()
        state.isPlaying = false
        onEnded?()
    }

    private func reportProgress(finished: Bool = false, flush: Bool = false) {
        // A download plays offline: no history entry, nothing for the core to report to the site.
        guard let session = state.session, let request, !session.card.isLive, offlineSession == nil,
              let client = store.coreClient, let repository = store.coreRepository else { return }
        lastReport = Date()
        let position = PlaybackMath.clampedSeconds(finished ? state.durationSec : currentSeconds, durationSec: state.durationSec)
        let duration = PlaybackMath.clampedSeconds(state.durationSec, durationSec: 0)
        let report = Self.progressReport(
            session: session, origin: repository.wireCard(request.card), requestedEpisode: request.episodeIndex,
            positionSec: position, durationSec: duration, finished: finished, flush: flush
        )
        Task { try? await client.reportProgress(report) }
    }

    /// The core's progress report: the card the user opened, refreshed from the session.
    static func progressReport(
        session: PlaySessionData, origin: CoreMediaCard, requestedEpisode: Int,
        positionSec: Int, durationSec: Int, finished: Bool, flush: Bool
    ) -> CoreProgressReport {
        var card = origin
        if !session.card.title.isEmpty { card.title = session.card.title }
        if !session.card.subtitle.isEmpty { card.subtitle = session.card.subtitle }
        if !session.card.author.isEmpty { card.author = session.card.author }
        card.isLive = session.card.isLive
        card.isVertical = session.card.isVertical || origin.isVertical
        card.durationSec = durationSec
        card.progressSec = positionSec
        if !session.episodes.isEmpty {
            card.episode = session.currentEpisodeIndex + 1
            card.totalEpisodes = session.episodes.count
        }
        return CoreProgressReport(
            sessionId: session.sessionId,
            source: CoreModeID(rawValue: session.card.rawSourceID ?? origin.source.rawValue),
            id: session.card.id.isEmpty ? origin.id : session.card.id,
            episodeIndex: session.episodes.isEmpty ? requestedEpisode : session.currentEpisodeIndex,
            ref: origin.ref,
            positionSec: positionSec,
            durationSec: durationSec,
            finished: finished,
            flush: flush,
            card: card
        )
    }

    // MARK: - Teardown

    /// Flushes progress for the current session and tells the core to drop it.
    private func releaseSession(flush: Bool) {
        loadTask?.cancel()
        loadTask = nil
        if flush, !endedFired { reportProgress(flush: true) }
        if let id = state.session?.sessionId, !id.isEmpty, let client = store.coreClient {
            Task { try? await client.closePlay(sessionId: id) }
        }
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservations.removeAll()
        noteTokens.forEach(NotificationCenter.default.removeObserver)
        noteTokens.removeAll()
        pendingStartSec = nil
        state.session = nil
    }

    // MARK: - Interactions

    /// Sends `action` for `card` to the core and returns the new action state.
    static func interact(_ action: PlayAction, on: Bool, card: MediaCard, client: CoreClient) async throws -> PlayActionState {
        let wire = try await client.interact(CoreInteraction(
            source: CoreModeID(rawValue: card.rawSourceID ?? card.source.rawValue),
            id: card.id, authorId: card.authorId, action: action, on: on
        ))
        return PlayActionState(
            canLike: wire.canLike, liked: wire.liked, canCollect: wire.canCollect, collected: wire.collected,
            canFollow: wire.canFollow, followed: wire.followed, coined: wire.coined,
            likeCount: Int(clamping: wire.likeCount),
            coinCount: Int(clamping: wire.coinCount),
            favoriteCount: Int(clamping: wire.favoriteCount),
            shareCount: Int(clamping: wire.shareCount),
            commentCount: Int(clamping: wire.commentCount)
        )
    }

    /// A failed interaction as a toast: a login hint when the site needs an account.
    static func interactionFailure(_ error: Error, source: ModeID) -> String {
        if case .server(_, let detail) = error as? CoreClientError, detail.action == .login {
            return "需要先在「设置 → 账号」登录\(source.label)"
        }
        return "操作失败：\(message(for: error))"
    }

    static func activateAudioSession(mode: AVAudioSession.Mode) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: mode)
        try? session.setActive(true)
    }

    static func message(for error: Error) -> String {
        if let core = error as? CoreClientError, let text = core.errorDescription { return text }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain { return "连接内核失败：\(ns.localizedDescription)" }
        return error.localizedDescription
    }
}
