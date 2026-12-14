import AVFoundation
import UIKit

@MainActor
final class LongPlayerViewController: UIViewController {

    private var card: MediaCard
    private var episodeIndex: Int
    /// Opened without an episode: the stream waits for the detail's resume episode.
    private let startsAtResume: Bool
    private let store: AppStore
    private let router: AppRouting
    private var detail: MediaDetailData
    /// A finished download playing from disk or the core's local bundle: no /api/v1/play, no detail fetch.
    private let offlineDownload: CoreDownloadItem?

    private var selectedRouteIndex: Int = 0
    private var playbackSpeed: Float
    private var isHUDVisible: Bool = true
    private var isScrubbing: Bool = false
    /// Local like / follow, used only without a core (catalogue preview).
    private var isLiked: Bool = false
    private var isFollowed: Bool = false
    private var isDescriptionExpanded: Bool = false

    // Playback
    private lazy var engine: PlaybackEngine = makeEngine()
    private lazy var danmakuEngine = DanmakuEngine(store: store)
    /// The core's like / collect / follow state for the card on stage.
    private var actions: PlayActionState?
    private var loadedSessionId = ""
    private var subtitleTrack: SubtitleTrack?
    private var subtitleItem: SubtitleTrackItem?
    private var subtitleTask: Task<Void, Never>?
    private var commentsLoadedFor = ""
    private var commentsNextCursor = ""
    private var commentsHasMore = false
    private var commentsTotalCount = 0
    private var commentsCanPost: Bool?
    private var commentSortNewest = false
    private var commentReplyTarget: CommentItem?
    private var isPostingComment = false
    private var isLoadingComments = false
    private var commentsError: String?
    /// The core answered `unsupported` for this card's comments (plugins such as 懂片帝, TVBox, live).
    private var commentsUnsupported = false
    /// The comment rows on screen, so a like updates its row in place.
    private var commentRowViews: [String: CommentRowView] = [:]
    private var commentEmotes: [EmotePackageItem] = []
    private let commentEmoteButton = UIButton(type: .system)
    private var liveChatItems: [CoreDanmakuItem] = []
    /// The stage fills the screen without rotating: vertical videos, and iPad / Mac.
    private var fillsScreen = false
    private var danmakuSessionId = ""
    private var lastPlayingVisual: Bool?
    /// Extra live streams of the grid, by room index; the main `engine` plays the room it opened with.
    private var extraLiveEngines: [Int: PlaybackEngine] = [:]
    private var liveTileHosts: [Int: UIView] = [:]
    private var liveTileArt: [Int: MediaArtworkView] = [:]

    private var playback: PlaybackState { engine.state }
    private var session: PlaySessionData? { engine.state.session }
    private var isPlaying: Bool { engine.state.isPlaying }
    private var currentSeconds: Int { Int(engine.state.currentSec) }
    private var totalSeconds: Int { max(Int(engine.state.durationSec), session?.durationSec ?? card.durationSec, 1) }

    // Live multi-grid state
    private var liveLayout: LiveGridLayout
    private var liveRooms: [MediaCard] = []
    private var activeLiveTileIndex: Int = 0

    // Portrait lower tab state: 0 = 简介, 1 = 评论
    private var activeTabIndex: Int = 0
    private var comments: [CommentItem] = []

    // MARK: - Stage Views

    private let stageContainer = UIView()
    private let singleStageArtwork = MediaArtworkView()
    private let videoHost = UIView()
    private let stageSpinner = UIActivityIndicatorView(style: .large)
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private let liveGridContainer = UIView()
    private let danmakuLayerView = UIView()

    private let subtitleContainer = UIView()
    private let subtitleZhLabel = UILabel()
    private let subtitleEnLabel = UILabel()
    private var subtitleBottomConstraint: NSLayoutConstraint!

    private let hudOverlay = LongPlayerPassThroughView()
    private let topScrim = GradientView(
        colors: [UIColor(white: 0, alpha: 0.72), UIColor(white: 0, alpha: 0.28), .clear],
        locations: [0.0, 0.55, 1.0]
    )
    private let bottomScrim = GradientView(
        colors: [.clear, UIColor(white: 0, alpha: 0.45), UIColor(white: 0, alpha: 0.84)],
        locations: [0.0, 0.48, 1.0]
    )
    private var topScrimHeight: NSLayoutConstraint!
    private var bottomScrimHeight: NSLayoutConstraint!

    private let topBar = UIStackView()
    private let backButton = UIButton(type: .system)
    private let stageTitleLabel = UILabel()
    private let stageEpisodePill = PillBadgeView()
    private let liveGridButton = UIButton(type: .system)
    private let pipButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private let fullscreenButton = UIButton(type: .system)

    private let centerPlayBadge = UIImageView()

    private let bottomBar = UIStackView()
    private let scrubRow = UIStackView()
    private let controlsRow = UIStackView()
    private let controlsSpacer = UIView()
    private let liveScrubSpacer = UIView()
    private let playPauseButton = UIButton(type: .system)
    private let nextEpisodeButton = UIButton(type: .system)
    private let scrubber = LongPlayerScrubberView()
    private let timeLabel = UILabel()
    private let danmakuToggleButton = UIButton(type: .system)
    private let qualityButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let episodesSheetButton = UIButton(type: .system)
    private var lastBottomBarFullscreen: Bool?

    // Stage layout constraints for portrait vs landscape
    private var stagePortraitTop: NSLayoutConstraint!
    private var stagePortraitHeight: NSLayoutConstraint!
    private var stagePortraitMultiHeight: NSLayoutConstraint!
    private var stageLandscapeTop: NSLayoutConstraint!
    private var stageLandscapeBottom: NSLayoutConstraint!

    // MARK: - Portrait Detail Panel

    private let portraitDetailContainer = UIView()
    private let tabBarContainer = UIView()
    private let tabButtonsStack = UIStackView()
    private var tabButtons: [UIButton] = []
    private let tabUnderline = UIView()
    private var tabUnderlineCenterX: NSLayoutConstraint!
    private var tabUnderlineWidth: NSLayoutConstraint!
    private let danmakuPillControl = UIControl()
    private let danmakuPillLabel = UILabel()
    private let danmakuPillIcon = UIImageView()

    private let detailScrollView = UIScrollView()
    private let detailContentStack = UIStackView()

    // Inline sticky comment compose bar (visible on 评论 tab)
    private let commentFooterBackdrop = UIView()
    private let commentFooterContainer = UIView()
    private let commentReplyBar = UIView()
    private let commentReplyLabel = UILabel()
    private let commentInputRow = UIStackView()
    private let commentInputField = UITextField()
    private let commentSendButton = UIButton(type: .system)
    private let commentReadOnlyLabel = UILabel()

    private nonisolated(unsafe) var hudHideTimer: Timer?

    private static let postableCommentSources: Set<ModeID> = [.douyin, .bili, .tiktok]

    private var accentColor: UIColor { Theme.accent(for: card.source) }
    private var isLiveMode: Bool { card.isLive || card.source == .live }
    private var isCinemaVODMode: Bool { [.renren, .dongpian, .tvbox].contains(card.source) }
    private var supportsCreatorProfile: Bool { [.bili, .youtube, .douyin, .tiktok].contains(card.source) && !card.authorId.isEmpty }

    private var displayedChapters: [ChapterMarkerItem] {
        if let chapters = session?.chapters, !chapters.isEmpty { return chapters }
        if store.usesMockData, card.source == .youtube {
            return [
                ChapterMarkerItem(title: "开场概览", startSec: 0, endSec: 210),
                ChapterMarkerItem(title: "媒体引擎架构", startSec: 210, endSec: 540),
                ChapterMarkerItem(title: "零拷贝硬解管线", startSec: 540, endSec: 980),
                ChapterMarkerItem(title: "功耗与码率实测", startSec: 980, endSec: 1620),
            ]
        }
        return []
    }

    private var showsInlineCommentCompose: Bool {
        guard !isLiveMode else { return false }
        return store.coreRepository != nil && (commentsCanPost ?? Self.postableCommentSources.contains(card.source))
    }

    private var seasonRoute: MediaRoute? {
        detail.routes.first { $0.id == "season" && $0.episodes.count > 1 }
    }

    private var displayedComments: [CommentItem] {
        let pinned = comments.filter(\.isPinned)
        let normal = comments.filter { !$0.isPinned }
        if commentSortNewest {
            return pinned + normal.sorted { $0.timeText > $1.timeText }
        }
        return pinned + normal
    }

    private var currentEpisodes: [EpisodeItem] {
        if let session, !session.episodes.isEmpty { return session.episodes }
        guard detail.routes.indices.contains(selectedRouteIndex) else {
            return detail.routes.first?.episodes ?? []
        }
        return detail.routes[selectedRouteIndex].episodes
    }

    /// Routes to switch between: the session's (with the active one marked), else the detail's.
    private var routeOptions: [MediaRoute] {
        if let session, !session.routes.isEmpty {
            return session.routes.map { MediaRoute(id: $0.id, name: $0.label, qualityHint: "", episodes: []) }
        }
        return detail.routes
    }

    private var useGrid: Bool { isLiveMode && liveLayout != .single && liveRooms.count >= 2 }

    // MARK: - Init

    init(card: MediaCard, episodeIndex: Int?, multiLive: Bool, store: AppStore, router: AppRouting, offlineDownload: CoreDownloadItem? = nil, initialTab: Int = 0) {
        self.card = card
        self.episodeIndex = max(0, episodeIndex ?? 0)
        self.startsAtResume = episodeIndex == nil && offlineDownload == nil
        self.store = store
        self.router = router
        self.offlineDownload = offlineDownload
        self.activeTabIndex = max(0, min(1, initialTab))
        // Without a core the catalogue fills the page; with one the real detail loads in viewDidLoad.
        let loadedDetail = store.coreRepository == nil ? store.repository.detail(for: card) : Self.emptyDetail(for: card)
        self.detail = loadedDetail
        self.comments = loadedDetail.comments
        self.isFollowed = loadedDetail.followed
        self.playbackSpeed = PlaybackMath.clampedRate(store.settings.defaultSpeed)
        self.liveLayout = multiLive ? .quad : .single
        super.init(nibName: nil, bundle: nil)

        if (card.source == .live || multiLive) && store.coreRepository == nil {
            var rooms = store.repository.feed(mode: .live, channelId: "all", filterChip: nil).gridItems
            if !rooms.contains(where: { $0.id == card.id }) {
                rooms.insert(card, at: 0)
            }
            self.liveRooms = Array(rooms.prefix(4))
            self.activeLiveTileIndex = self.liveRooms.firstIndex(where: { $0.id == card.id }) ?? 0
        } else if card.source == .live || multiLive {
            self.liveRooms = [card]
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        hudHideTimer?.invalidate()
    }

    /// What the card alone tells; `seasons` keeps the season row up while a season switch loads.
    private static func emptyDetail(for card: MediaCard, seasons: [SeasonItem] = []) -> MediaDetailData {
        MediaDetailData(
            card: card, seriesTitle: card.title, seriesMeta: "", studioName: card.author, description: card.subtitle,
            year: "", area: "", tags: [], actors: [], castMembers: [], seasons: seasons, activeSeasonIndex: 0,
            originalNovelCard: nil, routes: [], resumeRouteId: "", resumeEpisodeIndex: 0, resumePositionSec: 0,
            collected: false, followed: false, related: [], comments: []
        )
    }

    private func makeEngine() -> PlaybackEngine {
        let engine = PlaybackEngine(store: store)
        engine.group = self
        engine.setRate(playbackSpeed)
        engine.onStateChange = { [weak self] state in self?.playbackStateChanged(state) }
        engine.onEnded = { [weak self] in self?.playbackEnded() }
        return engine
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        setupStage()
        setupPortraitDetailPanel()
        applyOrientationLayout(for: view.bounds.size)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        refreshPortraitTabAppearance()
        rebuildPortraitTabContent()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LongPlayerViewController, _) in
            self.refreshDynamicChrome()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange),
            name: .myDouyinLibraryDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsDidChange),
            name: .myDouyinSettingsDidChange,
            object: store
        )

        if startsAtResume && !isLiveMode {
            loadDetail(thenPlay: true)
        } else {
            startStream()
            if offlineDownload == nil { loadDetail() }
        }
        if isLiveMode { loadLiveRooms() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        store.recordHistory(card)
        scheduleAutoHideHUD()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        hudHideTimer?.invalidate()
        if isBeingDismissed {
            closeAllPlayback()
        } else {
            engine.pause()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyOrientationLayout(for: view.bounds.size)
        updateTabUnderline(animated: false)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in
            self.applyOrientationLayout(for: size)
            self.view.layoutIfNeeded()
        }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        traitCollection.userInterfaceIdiom == .phone ? .allButUpsideDown : .all
    }

    override var prefersStatusBarHidden: Bool { isFullscreen }
    override var prefersHomeIndicatorAutoHidden: Bool { isFullscreen }

    // MARK: - Fullscreen

    private var isFullscreen: Bool {
        isFullscreen(at: view.bounds.size)
    }

    /// A phone turned sideways plays full screen; an iPad or Mac window in landscape is only wide.
    private func isFullscreen(at size: CGSize) -> Bool {
        fillsScreen || traitCollection.userInterfaceIdiom == .phone && size.width > size.height
    }

    private var isVerticalVideo: Bool {
        let size = engine.state.videoSize
        if size.width > 0, size.height > 0 { return size.height > size.width }
        return session?.card.isVertical ?? card.isVertical
    }

    /// A landscape video on a phone turns the phone sideways; a vertical one, or any on iPad / Mac,
    /// fills the screen where it is.
    @objc private func didTapFullscreen() {
        if isFullscreen {
            exitFullscreen()
        } else if traitCollection.userInterfaceIdiom == .phone, !isVerticalVideo {
            requestOrientation(.landscapeRight)
        } else {
            setFillsScreen(true)
        }
    }

    private func exitFullscreen() {
        if fillsScreen {
            setFillsScreen(false)
        } else {
            requestOrientation(.portrait)
        }
    }

    private func setFillsScreen(_ on: Bool) {
        fillsScreen = on
        UIView.animate(withDuration: 0.25) {
            self.applyOrientationLayout(for: self.view.bounds.size)
            self.view.layoutIfNeeded()
        }
    }

    /// Turns the window; where it cannot turn, the stage fills the screen instead.
    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        guard let scene = view.window?.windowScene else { return }
        setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] _ in
            Task { @MainActor in self?.setFillsScreen(mask != .portrait) }
        }
    }

    // MARK: - Stage Setup

    private func setupStage() {
        stageContainer.overrideUserInterfaceStyle = .dark
        stageContainer.backgroundColor = .black
        stageContainer.clipsToBounds = true
        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stageContainer)

        videoHost.isUserInteractionEnabled = false
        videoHost.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(videoHost)

        singleStageArtwork.applyContinuousCorners(0)
        singleStageArtwork.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(singleStageArtwork)

        stageSpinner.color = UIColor(white: 1, alpha: 0.85)
        stageSpinner.hidesWhenStopped = true
        stageSpinner.translatesAutoresizingMaskIntoConstraints = false

        errorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        errorLabel.textColor = .white
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 3
        var retryConfig = UIButton.Configuration.filled()
        retryConfig.baseBackgroundColor = UIColor(white: 1, alpha: 0.18)
        retryConfig.baseForegroundColor = .white
        retryConfig.cornerStyle = .capsule
        retryConfig.title = "重试"
        let retryButton = UIButton(configuration: retryConfig)
        retryButton.addTarget(self, action: #selector(didTapRetry), for: .touchUpInside)
        errorStack.axis = .vertical
        errorStack.alignment = .center
        errorStack.spacing = 10
        errorStack.isHidden = true
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.translatesAutoresizingMaskIntoConstraints = false

        liveGridContainer.backgroundColor = .black
        liveGridContainer.translatesAutoresizingMaskIntoConstraints = false
        liveGridContainer.isHidden = true
        stageContainer.addSubview(liveGridContainer)

        danmakuLayerView.backgroundColor = .clear
        danmakuLayerView.clipsToBounds = true
        danmakuLayerView.isUserInteractionEnabled = false
        danmakuLayerView.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(danmakuLayerView)
        danmakuEngine.overlay.frame = danmakuLayerView.bounds
        danmakuEngine.overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        danmakuLayerView.addSubview(danmakuEngine.overlay)

        // Tap surface (below HUD controls so buttons still receive touches, except in live quad mode)
        let tapOverlay = UIView()
        tapOverlay.backgroundColor = .clear
        tapOverlay.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(tapOverlay)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleStageSingleTap))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleStageDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)
        tapOverlay.addGestureRecognizer(singleTap)
        tapOverlay.addGestureRecognizer(doubleTap)

        // Bilingual subtitle pill
        subtitleContainer.backgroundColor = UIColor(white: 0.0, alpha: 0.66)
        subtitleContainer.applyContinuousCorners(8)
        subtitleContainer.isUserInteractionEnabled = false
        subtitleContainer.translatesAutoresizingMaskIntoConstraints = false

        subtitleZhLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        subtitleZhLabel.textColor = .white
        subtitleZhLabel.textAlignment = .center
        subtitleZhLabel.numberOfLines = 1

        subtitleEnLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        subtitleEnLabel.textColor = UIColor(white: 1.0, alpha: 0.76)
        subtitleEnLabel.textAlignment = .center
        subtitleEnLabel.numberOfLines = 1

        let subStack = UIStackView(arrangedSubviews: [subtitleZhLabel, subtitleEnLabel])
        subStack.axis = .vertical
        subStack.spacing = 2
        subStack.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(subStack)
        stageContainer.addSubview(subtitleContainer)

        // HUD Overlay
        hudOverlay.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(hudOverlay)

        hudOverlay.addSubview(topScrim)
        hudOverlay.addSubview(bottomScrim)
        topScrimHeight = topScrim.heightAnchor.constraint(equalToConstant: 62)
        bottomScrimHeight = bottomScrim.heightAnchor.constraint(equalToConstant: 60)
        NSLayoutConstraint.activate([
            topScrim.topAnchor.constraint(equalTo: hudOverlay.topAnchor),
            topScrim.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor),
            topScrim.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor),
            topScrimHeight,
            bottomScrim.bottomAnchor.constraint(equalTo: hudOverlay.bottomAnchor),
            bottomScrim.leadingAnchor.constraint(equalTo: hudOverlay.leadingAnchor),
            bottomScrim.trailingAnchor.constraint(equalTo: hudOverlay.trailingAnchor),
            bottomScrimHeight,
        ])

        // Center pause indicator
        centerPlayBadge.image = UIImage(
            systemName: "play.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 50, weight: .regular)
        )
        centerPlayBadge.tintColor = UIColor(white: 1.0, alpha: 0.90)
        centerPlayBadge.alpha = 0
        centerPlayBadge.isUserInteractionEnabled = false
        centerPlayBadge.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(centerPlayBadge)
        stageContainer.addSubview(stageSpinner)
        stageContainer.addSubview(errorStack)

        setupHUDTopBar()
        setupHUDBottomBar()

        stagePortraitTop = stageContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        stagePortraitHeight = stageContainer.heightAnchor.constraint(equalToConstant: 244)
        stagePortraitMultiHeight = stageContainer.heightAnchor.constraint(equalTo: stageContainer.widthAnchor, multiplier: 9.0 / 16.0, constant: 96)
        stageLandscapeTop = stageContainer.topAnchor.constraint(equalTo: view.topAnchor)
        stageLandscapeBottom = stageContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        subtitleBottomConstraint = subtitleContainer.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -68)

        NSLayoutConstraint.activate([
            stageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            singleStageArtwork.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            singleStageArtwork.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            singleStageArtwork.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            singleStageArtwork.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            videoHost.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            videoHost.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            videoHost.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            videoHost.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            stageSpinner.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            stageSpinner.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),

            errorStack.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
            errorStack.leadingAnchor.constraint(greaterThanOrEqualTo: stageContainer.leadingAnchor, constant: 32),
            errorStack.trailingAnchor.constraint(lessThanOrEqualTo: stageContainer.trailingAnchor, constant: -32),

            liveGridContainer.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 48),
            liveGridContainer.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            liveGridContainer.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            liveGridContainer.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -48),

            danmakuLayerView.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 6),
            danmakuLayerView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            danmakuLayerView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            danmakuLayerView.heightAnchor.constraint(equalTo: stageContainer.heightAnchor, multiplier: 0.50),

            tapOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            tapOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            tapOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            tapOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            subStack.topAnchor.constraint(equalTo: subtitleContainer.topAnchor, constant: 5),
            subStack.bottomAnchor.constraint(equalTo: subtitleContainer.bottomAnchor, constant: -5),
            subStack.leadingAnchor.constraint(equalTo: subtitleContainer.leadingAnchor, constant: 10),
            subStack.trailingAnchor.constraint(equalTo: subtitleContainer.trailingAnchor, constant: -10),
            subtitleContainer.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            subtitleContainer.leadingAnchor.constraint(greaterThanOrEqualTo: stageContainer.leadingAnchor, constant: 16),
            subtitleContainer.trailingAnchor.constraint(lessThanOrEqualTo: stageContainer.trailingAnchor, constant: -16),
            subtitleBottomConstraint,

            hudOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            hudOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            hudOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            hudOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            centerPlayBadge.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            centerPlayBadge.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),
        ])

        // Keep liveGridContainer interactive above tapOverlay when in multi-live grid
        stageContainer.bringSubviewToFront(liveGridContainer)
        stageContainer.bringSubviewToFront(danmakuLayerView)
        stageContainer.bringSubviewToFront(subtitleContainer)
        stageContainer.bringSubviewToFront(hudOverlay)
        stageContainer.bringSubviewToFront(centerPlayBadge)
        stageContainer.bringSubviewToFront(stageSpinner)
        stageContainer.bringSubviewToFront(errorStack)
    }

    private func setupHUDTopBar() {
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 4
        topBar.translatesAutoresizingMaskIntoConstraints = false
        hudOverlay.addSubview(topBar)

        configurePlainHUDIcon(backButton, systemName: "chevron.backward", size: 17)
        backButton.addTarget(self, action: #selector(didTapBack), for: .touchUpInside)

        stageTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        stageTitleLabel.textColor = .white
        stageTitleLabel.lineBreakMode = .byTruncatingTail
        stageTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configurePlainHUDIcon(liveGridButton, systemName: "square.grid.2x2", size: 16)
        liveGridButton.addTarget(self, action: #selector(didTapCycleLiveGrid), for: .touchUpInside)

        configurePlainHUDIcon(pipButton, systemName: "pip.enter", size: 16)
        pipButton.addTarget(self, action: #selector(didTapPiP), for: .touchUpInside)

        configurePlainHUDIcon(moreButton, systemName: "ellipsis", size: 16)
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        topBar.addArrangedSubview(backButton)
        topBar.addArrangedSubview(stageTitleLabel)
        topBar.addArrangedSubview(stageEpisodePill)
        topBar.addArrangedSubview(UIView())
        topBar.addArrangedSubview(liveGridButton)
        topBar.addArrangedSubview(pipButton)
        topBar.addArrangedSubview(moreButton)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: hudOverlay.topAnchor, constant: 2),
            topBar.leadingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.leadingAnchor, constant: 6),
            topBar.trailingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.trailingAnchor, constant: -6),
            topBar.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    private func setupHUDBottomBar() {
        bottomBar.axis = .vertical
        bottomBar.spacing = 2
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        hudOverlay.addSubview(bottomBar)

        // Row 1 (portrait: single Bilibili row; landscape: scrubber + clock above controlsRow)
        scrubRow.axis = .horizontal
        scrubRow.alignment = .center
        scrubRow.spacing = 8

        applyScrubberStyle()
        scrubber.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrubber.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scrubber.addTarget(self, action: #selector(scrubberBegin), for: .touchDown)
        scrubber.addTarget(self, action: #selector(scrubberChanged), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(scrubberEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        liveScrubSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        liveScrubSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        liveScrubSpacer.isUserInteractionEnabled = false

        timeLabel.font = Theme.Font.tabularMeta(size: 11, weight: .semibold)
        timeLabel.textColor = .white
        timeLabel.layer.shadowColor = UIColor.black.cgColor
        timeLabel.layer.shadowOpacity = 0.65
        timeLabel.layer.shadowRadius = 2
        timeLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        // Row 2 (landscape / fullscreen only)
        controlsRow.axis = .horizontal
        controlsRow.alignment = .center
        controlsRow.spacing = 4

        configurePlainHUDIcon(playPauseButton, systemName: "pause.fill", size: 16, minSide: 38)
        playPauseButton.setContentHuggingPriority(.required, for: .horizontal)
        playPauseButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        playPauseButton.addTarget(self, action: #selector(didTapPlayPause), for: .touchUpInside)

        configurePlainHUDIcon(nextEpisodeButton, systemName: "forward.end.fill", size: 15, minSide: 38)
        nextEpisodeButton.setContentHuggingPriority(.required, for: .horizontal)
        nextEpisodeButton.addTarget(self, action: #selector(didTapNextEpisode), for: .touchUpInside)

        configureHUDTextButton(danmakuToggleButton, title: "弹幕")
        danmakuToggleButton.addTarget(self, action: #selector(didTapDanmakuToggle), for: .touchUpInside)

        configureHUDTextButton(qualityButton, title: selectedQualityLabel)
        qualityButton.addTarget(self, action: #selector(didTapQualitySheet), for: .touchUpInside)

        configureHUDTextButton(speedButton, title: formatSpeed(playbackSpeed))
        speedButton.addTarget(self, action: #selector(didTapSpeedCycle), for: .touchUpInside)

        configureHUDTextButton(episodesSheetButton, title: "选集")
        episodesSheetButton.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

        configurePlainHUDIcon(fullscreenButton, systemName: "viewfinder", size: 16, minSide: 38)
        fullscreenButton.setContentHuggingPriority(.required, for: .horizontal)
        fullscreenButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        fullscreenButton.accessibilityLabel = "全屏"
        fullscreenButton.addTarget(self, action: #selector(didTapFullscreen), for: .touchUpInside)

        bottomBar.addArrangedSubview(scrubRow)
        bottomBar.addArrangedSubview(controlsRow)

        NSLayoutConstraint.activate([
            bottomBar.leadingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.leadingAnchor, constant: 6),
            bottomBar.trailingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.trailingAnchor, constant: -6),
            bottomBar.bottomAnchor.constraint(equalTo: hudOverlay.bottomAnchor, constant: -2),
        ])
    }

    private func arrangeHUDBottomBar(fullscreen: Bool) {
        guard lastBottomBarFullscreen != fullscreen else { return }
        lastBottomBarFullscreen = fullscreen
        scrubRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        controlsRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if fullscreen {
            scrubRow.spacing = 10
            scrubRow.addArrangedSubview(scrubber)
            scrubRow.addArrangedSubview(liveScrubSpacer)
            scrubRow.addArrangedSubview(timeLabel)

            controlsRow.isHidden = false
            controlsRow.addArrangedSubview(playPauseButton)
            controlsRow.addArrangedSubview(nextEpisodeButton)
            controlsRow.addArrangedSubview(controlsSpacer)
            controlsRow.addArrangedSubview(danmakuToggleButton)
            controlsRow.addArrangedSubview(qualityButton)
            controlsRow.addArrangedSubview(speedButton)
            controlsRow.addArrangedSubview(episodesSheetButton)
            controlsRow.addArrangedSubview(fullscreenButton)
        } else {
            controlsRow.isHidden = true
            scrubRow.spacing = 8
            scrubRow.addArrangedSubview(playPauseButton)
            scrubRow.addArrangedSubview(scrubber)
            scrubRow.addArrangedSubview(liveScrubSpacer)
            scrubRow.addArrangedSubview(timeLabel)
            scrubRow.addArrangedSubview(fullscreenButton)
        }
    }

    private func applyScrubberStyle() {
        let accent = card.source == .bili ? UIColor(hex: 0xFB7299) : accentColor
        scrubber.minimumTrackTintColor = accent
        scrubber.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.42)
    }

    private func configurePlainHUDIcon(_ button: UIButton, systemName: String, size: CGFloat, minSide: CGFloat = 40) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: systemName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        )
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        button.configuration = config
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.55
        button.layer.shadowRadius = 2.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: minSide),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: minSide),
        ])
    }

    private func configureHUDTextButton(_ button: UIButton, title: String) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
        config.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        button.configuration = config
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
    }

    // MARK: - Portrait Detail Panel

    private var commentCountDisplay: String {
        if let count = actions?.commentCount, count > 0 { return MediaFormat.compactCount(count) }
        if commentsTotalCount > 0 { return MediaFormat.compactCount(commentsTotalCount) }
        if let count = detail.card.extra["commentCount"]?.intValue, count > 0 { return MediaFormat.compactCount(count) }
        if !card.commentCountText.isEmpty { return card.commentCountText }
        return comments.isEmpty ? "" : "\(comments.count)"
    }

    /// With a core, only what the site offers for this video, once its session says so; demo data offers all.
    private func offers(_ action: PlayAction) -> Bool {
        guard store.coreClient != nil else { return true }
        guard let actions else { return false }
        return action.isOffered(by: actions, source: card.source)
    }

    private var isFollowingAuthor: Bool { actions?.canFollow == true ? actions!.followed : isFollowed }
    private var isLikedNow: Bool { actions?.liked ?? isLiked }
    private var isCollectedNow: Bool { actions?.canCollect == true ? actions!.collected : store.isCollected(card) }

    private func setupPortraitDetailPanel() {
        portraitDetailContainer.backgroundColor = PlayerPalette.panelBg
        portraitDetailContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(portraitDetailContainer)

        tabBarContainer.backgroundColor = PlayerPalette.panelBg
        tabBarContainer.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(tabBarContainer)

        tabButtonsStack.axis = .horizontal
        tabButtonsStack.alignment = .center
        tabButtonsStack.distribution = .fill
        tabButtonsStack.spacing = 24
        tabButtonsStack.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabButtonsStack)

        for idx in 0..<2 {
            let btn = UIButton(type: .custom)
            btn.tag = idx
            btn.contentEdgeInsets = UIEdgeInsets(top: 10, left: 2, bottom: 10, right: 2)
            btn.addTarget(self, action: #selector(didTapPortraitTab(_:)), for: .touchUpInside)
            tabButtons.append(btn)
            tabButtonsStack.addArrangedSubview(btn)
        }

        // Right-side Bilibili-style Danmaku toggle capsule
        danmakuPillControl.backgroundColor = PlayerPalette.wellBg
        danmakuPillControl.applyContinuousCorners(14)
        danmakuPillControl.layer.borderWidth = 0.5
        danmakuPillControl.layer.borderColor = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        danmakuPillControl.translatesAutoresizingMaskIntoConstraints = false
        danmakuPillControl.addTarget(self, action: #selector(didTapDanmakuToggle), for: .touchUpInside)
        tabBarContainer.addSubview(danmakuPillControl)

        danmakuPillLabel.font = .systemFont(ofSize: 12, weight: .regular)
        danmakuPillLabel.textColor = Theme.textSecondary
        danmakuPillLabel.isUserInteractionEnabled = false

        let pillDivider = UIView()
        pillDivider.backgroundColor = Theme.hairline
        pillDivider.isUserInteractionEnabled = false
        pillDivider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pillDivider.widthAnchor.constraint(equalToConstant: 0.5),
            pillDivider.heightAnchor.constraint(equalToConstant: 13),
        ])

        danmakuPillIcon.contentMode = .scaleAspectFit
        danmakuPillIcon.isUserInteractionEnabled = false
        danmakuPillIcon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            danmakuPillIcon.widthAnchor.constraint(equalToConstant: 18),
            danmakuPillIcon.heightAnchor.constraint(equalToConstant: 18),
        ])

        let pillStack = UIStackView(arrangedSubviews: [danmakuPillLabel, pillDivider, danmakuPillIcon])
        pillStack.axis = .horizontal
        pillStack.alignment = .center
        pillStack.spacing = 8
        pillStack.isUserInteractionEnabled = false
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        danmakuPillControl.addSubview(pillStack)

        let hairline = UIView()
        hairline.backgroundColor = Theme.hairline
        hairline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(hairline)

        tabUnderline.backgroundColor = accentColor
        tabUnderline.applyContinuousCorners(1.25)
        tabUnderline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabUnderline)

        tabUnderlineCenterX = tabUnderline.centerXAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: 32)
        tabUnderlineWidth = tabUnderline.widthAnchor.constraint(equalToConstant: 24)

        detailScrollView.showsVerticalScrollIndicator = false
        detailScrollView.alwaysBounceVertical = true
        detailScrollView.keyboardDismissMode = .interactive
        detailScrollView.delegate = self
        detailScrollView.contentInset = UIEdgeInsets(top: 12, left: 0, bottom: 36, right: 0)
        detailScrollView.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(detailScrollView)

        detailContentStack.axis = .vertical
        detailContentStack.spacing = 12
        detailContentStack.translatesAutoresizingMaskIntoConstraints = false
        detailScrollView.addSubview(detailContentStack)

        setupInlineCommentFooter()

        NSLayoutConstraint.activate([
            portraitDetailContainer.topAnchor.constraint(equalTo: stageContainer.bottomAnchor),
            portraitDetailContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            portraitDetailContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            portraitDetailContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            tabBarContainer.topAnchor.constraint(equalTo: portraitDetailContainer.topAnchor),
            tabBarContainer.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            tabBarContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            tabBarContainer.heightAnchor.constraint(equalToConstant: 44),

            tabButtonsStack.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: Theme.Space.lg),
            tabButtonsStack.centerYAnchor.constraint(equalTo: tabBarContainer.centerYAnchor),
            tabButtonsStack.trailingAnchor.constraint(lessThanOrEqualTo: danmakuPillControl.leadingAnchor, constant: -10),

            danmakuPillControl.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor, constant: -Theme.Space.lg),
            danmakuPillControl.centerYAnchor.constraint(equalTo: tabBarContainer.centerYAnchor),
            danmakuPillControl.heightAnchor.constraint(equalToConstant: 28),

            pillStack.topAnchor.constraint(equalTo: danmakuPillControl.topAnchor),
            pillStack.bottomAnchor.constraint(equalTo: danmakuPillControl.bottomAnchor),
            pillStack.leadingAnchor.constraint(equalTo: danmakuPillControl.leadingAnchor, constant: 12),
            pillStack.trailingAnchor.constraint(equalTo: danmakuPillControl.trailingAnchor, constant: -10),

            hairline.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),

            tabUnderlineCenterX,
            tabUnderlineWidth,
            tabUnderline.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            tabUnderline.heightAnchor.constraint(equalToConstant: 2.5),

            detailScrollView.topAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            detailScrollView.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            detailScrollView.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            detailScrollView.bottomAnchor.constraint(equalTo: portraitDetailContainer.bottomAnchor),

            detailContentStack.topAnchor.constraint(equalTo: detailScrollView.contentLayoutGuide.topAnchor),
            detailContentStack.leadingAnchor.constraint(equalTo: detailScrollView.frameLayoutGuide.leadingAnchor, constant: Theme.Space.lg),
            detailContentStack.trailingAnchor.constraint(equalTo: detailScrollView.frameLayoutGuide.trailingAnchor, constant: -Theme.Space.lg),
            detailContentStack.bottomAnchor.constraint(equalTo: detailScrollView.contentLayoutGuide.bottomAnchor),
        ])
    }

    private func setupInlineCommentFooter() {
        commentFooterBackdrop.backgroundColor = PlayerPalette.panelBg
        commentFooterBackdrop.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(commentFooterBackdrop)

        commentFooterContainer.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(commentFooterContainer)

        let topLine = UIView()
        topLine.backgroundColor = Theme.hairline
        topLine.translatesAutoresizingMaskIntoConstraints = false
        commentFooterContainer.addSubview(topLine)

        commentReplyLabel.font = Theme.Font.meta()
        commentReplyLabel.textColor = Theme.textSecondary
        commentReplyLabel.lineBreakMode = .byTruncatingTail
        commentReplyLabel.translatesAutoresizingMaskIntoConstraints = false

        let clearReply = UIButton(type: .system)
        clearReply.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReply.tintColor = Theme.textTertiary
        clearReply.accessibilityLabel = "取消回复"
        clearReply.translatesAutoresizingMaskIntoConstraints = false
        clearReply.addAction(UIAction { [weak self] _ in self?.setInlineReplyTarget(nil) }, for: .touchUpInside)
        commentReplyBar.addSubview(commentReplyLabel)
        commentReplyBar.addSubview(clearReply)

        commentInputField.placeholder = "发一条友善的评论"
        commentInputField.font = .systemFont(ofSize: 14, weight: .regular)
        commentInputField.textColor = Theme.textPrimary
        commentInputField.backgroundColor = PlayerPalette.inputBg
        commentInputField.applyContinuousCorners(18)
        commentInputField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        commentInputField.leftViewMode = .always
        commentInputField.clearButtonMode = .whileEditing
        commentInputField.returnKeyType = .send
        commentInputField.enablesReturnKeyAutomatically = true
        commentInputField.delegate = self
        commentInputField.translatesAutoresizingMaskIntoConstraints = false
        commentInputField.addAction(UIAction { [weak self] _ in self?.refreshInlineSendButton() }, for: .editingChanged)

        commentSendButton.translatesAutoresizingMaskIntoConstraints = false
        commentSendButton.setContentHuggingPriority(.required, for: .horizontal)
        commentSendButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        commentSendButton.addAction(UIAction { [weak self] _ in self?.postInlineComment() }, for: .touchUpInside)
        commentInputRow.axis = .horizontal
        commentInputRow.alignment = .center
        commentInputRow.spacing = 10
        var emoteConfig = UIButton.Configuration.plain()
        emoteConfig.image = UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        emoteConfig.baseForegroundColor = Theme.textSecondary
        emoteConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        commentEmoteButton.configuration = emoteConfig
        commentEmoteButton.accessibilityLabel = "表情"
        commentEmoteButton.isHidden = true
        commentEmoteButton.addAction(UIAction { [weak self] _ in self?.toggleCommentEmotes() }, for: .touchUpInside)

        commentInputRow.addArrangedSubview(commentInputField)
        commentInputRow.addArrangedSubview(commentEmoteButton)
        commentInputRow.addArrangedSubview(commentSendButton)

        commentReadOnlyLabel.text = "当前内容评论为只读浏览"
        commentReadOnlyLabel.font = Theme.Font.meta()
        commentReadOnlyLabel.textColor = Theme.textTertiary
        commentReadOnlyLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [commentReplyBar, commentInputRow, commentReadOnlyLabel])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        commentFooterContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            commentFooterBackdrop.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor),
            commentFooterBackdrop.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            commentFooterBackdrop.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            commentFooterBackdrop.bottomAnchor.constraint(equalTo: portraitDetailContainer.bottomAnchor),

            commentFooterContainer.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            commentFooterContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            commentFooterContainer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            topLine.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor),
            topLine.leadingAnchor.constraint(equalTo: commentFooterContainer.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: commentFooterContainer.trailingAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 0.5),

            stack.topAnchor.constraint(equalTo: commentFooterContainer.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: commentFooterContainer.leadingAnchor, constant: Theme.Space.lg),
            stack.trailingAnchor.constraint(equalTo: commentFooterContainer.trailingAnchor, constant: -Theme.Space.lg),
            stack.bottomAnchor.constraint(equalTo: commentFooterContainer.bottomAnchor, constant: -8),

            commentReplyLabel.leadingAnchor.constraint(equalTo: commentReplyBar.leadingAnchor, constant: 4),
            commentReplyLabel.centerYAnchor.constraint(equalTo: commentReplyBar.centerYAnchor),
            clearReply.leadingAnchor.constraint(greaterThanOrEqualTo: commentReplyLabel.trailingAnchor, constant: 8),
            clearReply.trailingAnchor.constraint(equalTo: commentReplyBar.trailingAnchor),
            clearReply.topAnchor.constraint(equalTo: commentReplyBar.topAnchor),
            clearReply.bottomAnchor.constraint(equalTo: commentReplyBar.bottomAnchor),
            clearReply.widthAnchor.constraint(equalToConstant: 28),
            clearReply.heightAnchor.constraint(equalToConstant: 24),

            commentInputField.heightAnchor.constraint(equalToConstant: 36),
        ])
        refreshInlineCommentFooter()
    }

    private func refreshDynamicChrome() {
        danmakuPillControl.layer.borderColor = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        applyScrubberStyle()
        refreshDanmakuAndSubtitleVisuals()
        refreshPortraitTabAppearance()
        rebuildPortraitTabContent()
    }

    private func refreshInlineCommentFooter() {
        let visible = activeTabIndex == 1 && !isLiveMode && !commentsUnsupported && !isFullscreen
        commentFooterBackdrop.isHidden = !visible
        commentFooterContainer.isHidden = !visible
        let bottomInset: CGFloat = visible ? 72 : 36
        detailScrollView.contentInset = UIEdgeInsets(top: activeTabIndex == 1 ? 8 : 12, left: 0, bottom: bottomInset, right: 0)
        detailScrollView.verticalScrollIndicatorInsets.bottom = visible ? 60 : 0
        if !visible, commentInputField.isFirstResponder {
            commentInputField.resignFirstResponder()
        }
        let canPost = showsInlineCommentCompose
        commentInputRow.isHidden = !canPost
        commentReadOnlyLabel.isHidden = canPost
        commentReplyBar.isHidden = !canPost || commentReplyTarget == nil
        if let target = commentReplyTarget {
            commentReplyLabel.text = "回复 @\(target.author)"
            commentInputField.placeholder = "回复 @\(target.author)…"
        } else {
            commentInputField.placeholder = "发一条友善的评论"
        }
        refreshInlineSendButton()
    }

    private var inlineCommentDraft: String {
        (commentInputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func refreshInlineSendButton() {
        let hasText = !inlineCommentDraft.isEmpty
        commentSendButton.isHidden = !hasText && !isPostingComment && !commentInputField.isFirstResponder
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = accentColor
        cfg.baseForegroundColor = Theme.accentOnFillInk(for: card.source)
        cfg.title = "发送"
        cfg.showsActivityIndicator = isPostingComment
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        commentSendButton.configuration = cfg
        commentSendButton.isEnabled = !isPostingComment && hasText
        commentInputField.isEnabled = !isPostingComment
    }

    private func toggleCommentEmotes() {
        commentInputField.toggleEmoteKeyboard(EmoteKeyboardView(
            packages: commentEmotes,
            onInsert: { [weak self] text in self?.commentInputField.insertEmote(text) },
            onDelete: { [weak self] in self?.commentInputField.deleteEmoteBackward() }
        ))
        refreshCommentEmoteButton()
    }

    private func refreshCommentEmoteButton() {
        commentEmoteButton.isHidden = commentEmotes.isEmpty
        commentEmoteButton.configuration?.image = UIImage(
            systemName: commentInputField.inputView == nil ? "face.smiling" : "keyboard",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        )
    }

    /// The site's emote panel, fetched when the comments open; the button stays hidden without one.
    private func loadCommentEmotes() {
        let target = card
        Task { [weak self] in
            guard let self else { return }
            let packages = await EmotePanelCache.packages(for: target, store: self.store)
            guard self.card == target else { return }
            self.commentEmotes = packages
            self.refreshCommentEmoteButton()
        }
    }

    private func setInlineReplyTarget(_ item: CommentItem?) {
        commentReplyTarget = item
        refreshInlineCommentFooter()
        if item != nil {
            commentInputField.becomeFirstResponder()
        }
    }

    private func postInlineComment() {
        let text = inlineCommentDraft
        guard let repository = store.coreRepository, !text.isEmpty, !isPostingComment else { return }
        let parent = commentReplyTarget
        isPostingComment = true
        refreshInlineSendButton()
        let targetCard = card
        Task { [weak self] in
            do {
                let posted = try await repository.postComment(on: targetCard, episodeId: nil, text: text, replyId: parent?.id, replyToReplyId: nil)
                guard let self, self.card == targetCard else { return }
                self.commentInputField.text = ""
                self.commentReplyTarget = nil
                self.commentInputField.resignFirstResponder()
                if let parent, let index = self.comments.firstIndex(where: { $0.id == parent.id }) {
                    var reply = posted.asReply
                    if reply.id.isEmpty { reply = CommentReplyItem(id: "\(parent.id)-mine-\(self.comments[index].replies.count)", author: posted.author, text: posted.text, timeText: posted.timeText) }
                    self.comments[index].replies.insert(reply, at: 0)
                    self.comments[index].replyCount += 1
                } else {
                    self.comments.insert(posted, at: 0)
                    self.commentsTotalCount += 1
                }
                ToastPresenter.show("评论已发布", in: self)
                self.refreshPortraitTabTitles()
                self.rebuildPortraitTabContent()
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: targetCard.source), in: self)
            }
            guard let self else { return }
            self.isPostingComment = false
            self.refreshInlineCommentFooter()
        }
    }

    private var selectedQualityLabel: String {
        session?.qualities.first(where: \.active)?.label ?? (isLiveMode ? "原画" : "自动")
    }

    private func applyOrientationLayout(for size: CGSize) {
        let isLandscape = size.width > size.height || fillsScreen
        let useMultiGrid = useGrid
        portraitDetailContainer.isHidden = isLandscape
        let fullscreen = isFullscreen(at: size)
        var fsCfg = fullscreenButton.configuration
        fsCfg?.image = UIImage(
            systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "viewfinder",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        fullscreenButton.configuration = fsCfg
        fullscreenButton.accessibilityLabel = fullscreen ? "退出全屏" : "全屏"

        stageTitleLabel.isHidden = !fullscreen
        stageEpisodePill.isHidden = isLiveMode ? false : (!fullscreen || currentEpisodes.count <= 1)
        arrangeHUDBottomBar(fullscreen: fullscreen)
        topScrimHeight.constant = fullscreen ? 84 : 62
        bottomScrimHeight.constant = fullscreen ? 104 : 60
        subtitleBottomConstraint.constant = isHUDVisible ? (fullscreen ? -82 : -44) : -12
        refreshInlineCommentFooter()

        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()

        if isLandscape {
            stagePortraitTop.isActive = false
            stagePortraitHeight.isActive = false
            stagePortraitMultiHeight.isActive = false
            stageLandscapeTop.isActive = true
            stageLandscapeBottom.isActive = true
        } else {
            stageLandscapeTop.isActive = false
            stageLandscapeBottom.isActive = false
            stagePortraitTop.isActive = true
            updatePortraitStageHeight(for: size, animated: false)
            stagePortraitHeight.isActive = !useMultiGrid
            stagePortraitMultiHeight.isActive = useMultiGrid
        }
    }

    /// Gives landscape 16:9 streams an exact 16:9 stage (matching official Bilibili) and expands
    /// smoothly for vertical or square videos instead of boxing them into 16:9.
    private func updatePortraitStageHeight(for size: CGSize, animated: Bool) {
        guard size.width > 0, size.height > 0, size.width <= size.height, !useGrid else { return }
        let ratio: CGFloat
        let vSize = engine.state.videoSize
        if vSize.width > 0 && vSize.height > 0 {
            ratio = vSize.height / vSize.width
        } else if let s = session {
            if s.card.isVertical {
                ratio = 16.0 / 9.0
            } else if s.aspectRatio > 0 {
                ratio = 1.0 / CGFloat(s.aspectRatio)
            } else {
                ratio = 9.0 / 16.0
            }
        } else if card.isVertical || card.aspect == .vertical || card.aspect == .portrait {
            ratio = 1.15
        } else {
            ratio = 9.0 / 16.0
        }

        let target: CGFloat
        if ratio > 0.72 {
            let maxPortrait = round(size.height * 0.56)
            target = min(maxPortrait, max(280, round(size.width * min(ratio, 1.25))))
        } else {
            target = max(210, round(size.width * 9.0 / 16.0))
        }

        guard abs(stagePortraitHeight.constant - target) > 1.5 else { return }
        stagePortraitHeight.constant = target
        if animated && isViewLoaded && view.window != nil {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
            }
        }
    }

    // MARK: - Stage Content Refresh

    private func refreshStageContent() {
        stageTitleLabel.text = card.title
        applyScrubberStyle()
        tabUnderline.backgroundColor = accentColor

        if isLiveMode {
            let liveText = card.viewerCountText.isEmpty ? "LIVE" : "LIVE · \(card.viewerCountText)"
            stageEpisodePill.configure(text: liveText, fill: Theme.positive, ink: .white)
            stageEpisodePill.isHidden = false
            liveGridButton.isHidden = false
            nextEpisodeButton.isHidden = true
            speedButton.isHidden = true
            episodesSheetButton.isHidden = true
            scrubber.isHidden = true
            liveScrubSpacer.isHidden = false
            scrubRow.isHidden = liveLayout != .single
            timeLabel.text = "LIVE · 实时直连"
        } else {
            let epTitle = currentEpisodes.indices.contains(episodeIndex)
                ? currentEpisodes[episodeIndex].title
                : "第\(episodeIndex + 1)集"
            stageEpisodePill.configure(text: epTitle, fill: UIColor(white: 1.0, alpha: 0.18), ink: .white)
            stageEpisodePill.isHidden = !isFullscreen || currentEpisodes.count <= 1
            liveGridButton.isHidden = true
            nextEpisodeButton.isHidden = currentEpisodes.count <= 1
            speedButton.isHidden = false
            episodesSheetButton.isHidden = currentEpisodes.count <= 1
            scrubber.isHidden = false
            liveScrubSpacer.isHidden = true
            scrubRow.isHidden = false
            scrubber.minimumValue = 0
            scrubber.maximumValue = Float(totalSeconds)
            scrubber.value = Float(currentSeconds)
            timeLabel.text = "\(MediaFormat.clock(currentSeconds))/\(MediaFormat.clock(totalSeconds))"
        }

        singleStageArtwork.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            showBottomScrim: false,
            coverURL: session?.card.coverURL ?? card.coverURL
        )

        rebuildLiveGridIfNeeded()
        applyOrientationLayout(for: view.bounds.size)
        refreshDanmakuAndSubtitleVisuals()
        refreshPlayButtonVisual()
        refreshControlLabels()
    }

    private func rebuildLiveGridIfNeeded() {
        let useGrid = useGrid
        liveGridContainer.isHidden = !useGrid
        singleStageArtwork.isHidden = useGrid
        videoHost.isHidden = useGrid
        topScrim.isHidden = useGrid
        bottomScrim.isHidden = useGrid

        liveGridContainer.subviews.forEach { $0.removeFromSuperview() }
        liveTileHosts.removeAll()
        liveTileArt.removeAll()
        defer { syncLiveEngines() }
        guard useGrid else { return }

        let rooms = Array(liveRooms.prefix(liveLayout == .quad ? 4 : 3))

        if liveLayout == .quad {
            let vStack = UIStackView()
            vStack.axis = .vertical
            vStack.distribution = .fillEqually
            vStack.spacing = 2
            vStack.translatesAutoresizingMaskIntoConstraints = false
            liveGridContainer.addSubview(vStack)

            let topRow = UIStackView()
            topRow.axis = .horizontal
            topRow.distribution = .fillEqually
            topRow.spacing = 2

            let bottomRow = UIStackView()
            bottomRow.axis = .horizontal
            bottomRow.distribution = .fillEqually
            bottomRow.spacing = 2

            for (idx, room) in rooms.enumerated() {
                let tile = makeLiveGridTile(room: room, index: idx)
                if idx < 2 {
                    topRow.addArrangedSubview(tile)
                } else {
                    bottomRow.addArrangedSubview(tile)
                }
            }
            vStack.addArrangedSubview(topRow)
            vStack.addArrangedSubview(bottomRow)

            NSLayoutConstraint.activate([
                vStack.topAnchor.constraint(equalTo: liveGridContainer.topAnchor),
                vStack.leadingAnchor.constraint(equalTo: liveGridContainer.leadingAnchor),
                vStack.trailingAnchor.constraint(equalTo: liveGridContainer.trailingAnchor),
                vStack.bottomAnchor.constraint(equalTo: liveGridContainer.bottomAnchor),
            ])
        } else {
            // 1 + 2 split layout: main stream on left (65%), two stacked secondary streams on right (35%)
            let hStack = UIStackView()
            hStack.axis = .horizontal
            hStack.spacing = 2
            hStack.translatesAutoresizingMaskIntoConstraints = false
            liveGridContainer.addSubview(hStack)

            let mainTile = makeLiveGridTile(room: rooms[activeLiveTileIndex % rooms.count], index: activeLiveTileIndex % rooms.count)
            let sideStack = UIStackView()
            sideStack.axis = .vertical
            sideStack.distribution = .fillEqually
            sideStack.spacing = 2

            for (idx, room) in rooms.enumerated() where idx != activeLiveTileIndex % rooms.count {
                sideStack.addArrangedSubview(makeLiveGridTile(room: room, index: idx))
            }

            hStack.addArrangedSubview(mainTile)
            hStack.addArrangedSubview(sideStack)

            NSLayoutConstraint.activate([
                hStack.topAnchor.constraint(equalTo: liveGridContainer.topAnchor),
                hStack.leadingAnchor.constraint(equalTo: liveGridContainer.leadingAnchor),
                hStack.trailingAnchor.constraint(equalTo: liveGridContainer.trailingAnchor),
                hStack.bottomAnchor.constraint(equalTo: liveGridContainer.bottomAnchor),
                mainTile.widthAnchor.constraint(equalTo: hStack.widthAnchor, multiplier: 0.65),
            ])
        }
    }

    private func makeLiveGridTile(room: MediaCard, index: Int) -> UIControl {
        let tile = UIControl()
        tile.tag = index
        tile.clipsToBounds = true
        tile.addTarget(self, action: #selector(didTapLiveGridTile(_:)), for: .touchUpInside)

        let isActive = index == activeLiveTileIndex

        let host = UIView()
        host.isUserInteractionEnabled = false
        host.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(host)
        liveTileHosts[index] = host

        let art = MediaArtworkView()
        art.isUserInteractionEnabled = false
        art.applyContinuousCorners(0)
        let tag = [room.categoryTag, room.viewerCountText].filter { !$0.isEmpty }.joined(separator: " · ")
        art.configure(
            mood: room.artworkMood,
            monogram: room.artworkMonogram,
            topLeftText: tag.isEmpty ? nil : tag,
            topLeftAccent: isActive ? Theme.positive : UIColor(white: 0.08, alpha: 0.72),
            bottomRightText: isActive ? "主声道" : "点击切音",
            showBottomScrim: true,
            coverURL: room.coverURL
        )
        art.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(art)
        liveTileArt[index] = art

        let nameLabel = UILabel()
        nameLabel.text = room.author
        nameLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(nameLabel)

        tile.layer.borderWidth = isActive ? 2.5 : 0.5
        tile.layer.borderColor = isActive
            ? Theme.positive.cgColor
            : UIColor(white: 1.0, alpha: 0.16).cgColor

        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: tile.topAnchor),
            host.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: tile.bottomAnchor),

            art.topAnchor.constraint(equalTo: tile.topAnchor),
            art.leadingAnchor.constraint(equalTo: tile.leadingAnchor),
            art.trailingAnchor.constraint(equalTo: tile.trailingAnchor),
            art.bottomAnchor.constraint(equalTo: tile.bottomAnchor),

            nameLabel.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 8),
            nameLabel.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -8),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: tile.trailingAnchor, constant: -64),
        ])
        return tile
    }

    private func refreshDanmakuAndSubtitleVisuals() {
        let danmakuOn = store.settings.danmakuEnabled && !useGrid
        danmakuLayerView.isHidden = !danmakuOn
        danmakuEngine.applySettings()

        var dmConfig = danmakuToggleButton.configuration
        dmConfig?.baseForegroundColor = store.settings.danmakuEnabled ? accentColor : UIColor(white: 1.0, alpha: 0.65)
        dmConfig?.attributedTitle = AttributedString(
            store.settings.danmakuEnabled ? "弹幕·开" : "弹幕·关",
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        danmakuToggleButton.configuration = dmConfig

        let showDanmakuPill = session?.danmaku.supported ?? [.bili, .renren, .dongpian, .live].contains(card.source)
        danmakuPillControl.isHidden = !showDanmakuPill
        danmakuPillLabel.text = store.settings.danmakuEnabled ? "弹幕已开" : "弹幕已关"
        danmakuPillLabel.textColor = store.settings.danmakuEnabled ? Theme.textSecondary : Theme.textTertiary
        danmakuPillIcon.image = makeDanmakuBadgeIcon(enabled: store.settings.danmakuEnabled, accent: accentColor)
        danmakuPillControl.accessibilityLabel = store.settings.danmakuEnabled ? "弹幕已开启，点击关闭" : "弹幕已关闭，点击开启"

        refreshSubtitleCue()
        subtitleBottomConstraint.constant = isHUDVisible ? (isFullscreen ? -82 : -44) : -12
    }

    /// Shows the cue at the current position, or hides the pill between cues.
    private func refreshSubtitleCue() {
        let cue = store.settings.subtitlesEnabled && !useGrid ? subtitleTrack?.cue(at: playback.currentSec) : nil
        subtitleContainer.isHidden = cue == nil
        subtitleZhLabel.text = cue?.primaryText
        subtitleZhLabel.numberOfLines = 2
        let secondary = store.settings.subtitlesBilingual ? cue?.secondaryText : nil
        subtitleEnLabel.text = secondary
        subtitleEnLabel.isHidden = secondary == nil
    }

    private func refreshPlayButtonVisual() {
        var config = playPauseButton.configuration
        config?.image = UIImage(
            systemName: isPlaying ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        playPauseButton.configuration = config
        UIView.animate(withDuration: 0.18) {
            self.centerPlayBadge.alpha = self.isPlaying ? 0 : 1
        }
    }

    private func refreshControlLabels() {
        var qConfig = qualityButton.configuration
        qConfig?.attributedTitle = AttributedString(
            selectedQualityLabel,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        qualityButton.configuration = qConfig

        var sConfig = speedButton.configuration
        sConfig?.attributedTitle = AttributedString(
            formatSpeed(playbackSpeed),
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        speedButton.configuration = sConfig

        var gridConfig = liveGridButton.configuration
        gridConfig?.image = UIImage(
            systemName: liveLayout == .single ? "square.grid.2x2" : "rectangle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        gridConfig?.baseForegroundColor = liveLayout == .single ? .white : Theme.positive
        liveGridButton.configuration = gridConfig
    }

    private func rebuildMoreMenu() {
        var actions: [UIMenuElement] = []

        actions.append(UIAction(
            title: "清晰度 · \(selectedQualityLabel)",
            image: UIImage(systemName: "sparkles.tv")
        ) { [weak self] _ in
            self?.didTapQualitySheet()
        })

        if !isLiveMode {
            let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
            let speedItems = speeds.map { rate in
                UIAction(title: formatSpeed(rate), state: abs(playbackSpeed - rate) < 0.05 ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    self.playbackSpeed = rate
                    self.engine.setRate(rate)
                    self.store.settings.defaultSpeed = rate
                    self.refreshControlLabels()
                    self.rebuildMoreMenu()
                    ToastPresenter.show("播放倍速：\(self.formatSpeed(rate))", in: self)
                }
            }
            actions.append(UIMenu(title: "播放倍速 · \(formatSpeed(playbackSpeed))", image: UIImage(systemName: "gauge.with.dots.needle.67percent"), children: speedItems))

            let tracks = session?.subtitles ?? []
            if !tracks.isEmpty {
                let enabled = store.settings.subtitlesEnabled
                var items = [UIAction(title: "关闭字幕", state: enabled ? .off : .on) { [weak self] _ in
                    guard let self else { return }
                    self.store.settings.subtitlesEnabled = false
                    self.refreshDanmakuAndSubtitleVisuals()
                    self.rebuildMoreMenu()
                }]
                items += tracks.map { track in
                    UIAction(title: track.label.isEmpty ? track.language : track.label,
                             state: enabled && track == self.subtitleItem ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        self.store.settings.subtitlesEnabled = true
                        self.selectSubtitle(track)
                    }
                }
                actions.append(UIMenu(title: "字幕轨道", image: UIImage(systemName: "captions.bubble"), children: items))
            }

            actions.append(UIAction(
                title: store.settings.subtitlesBilingual ? "仅显示中文字幕" : "开启中英双语字幕",
                image: UIImage(systemName: "text.bubble")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.subtitlesBilingual.toggle()
                self.refreshDanmakuAndSubtitleVisuals()
                self.rebuildMoreMenu()
            })

            actions.append(UIAction(
                title: store.settings.autoplayNext ? "关闭自动连播" : "开启自动连播",
                image: UIImage(systemName: "play.square.stack")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.autoplayNext.toggle()
                ToastPresenter.show(self.store.settings.autoplayNext ? "已开启自动连播下一集" : "已关闭自动连播", in: self)
                self.rebuildMoreMenu()
            })

            actions.append(UIAction(
                title: store.settings.skipIntroOutro ? "关闭跳过片头片尾" : "开启跳过片头片尾",
                image: UIImage(systemName: "forward.frame")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.skipIntroOutro.toggle()
                ToastPresenter.show(self.store.settings.skipIntroOutro ? "已开启跳过片头片尾" : "已关闭跳过片头片尾", in: self)
                self.rebuildMoreMenu()
            })
        }

        if !isLiveMode, offlineDownload == nil, !store.usesMockData {
            actions.append(UIAction(title: "离线下载", image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                self?.downloadCurrentEpisode()
            })
        }

        actions.append(UIAction(
            title: "分享视频",
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            guard let self else { return }
            self.shareCurrentMedia(from: self.moreButton)
        })

        moreButton.menu = UIMenu(children: actions)
    }

    // MARK: - Portrait Tab Content

    private func refreshPortraitTabTitles() {
        guard tabButtons.count >= 2 else { return }
        let hideSecondTab = !isLiveMode && commentsUnsupported
        tabButtons[1].isHidden = hideSecondTab
        if hideSecondTab, activeTabIndex == 1 {
            didTapPortraitTab(tabButtons[0])
            return
        }
        refreshPortraitTabAppearance()
        tabBarContainer.layoutIfNeeded()
        updateTabUnderline(animated: false)
    }

    private func refreshPortraitTabAppearance() {
        guard tabButtons.count >= 2 else { return }
        let overviewSelected = activeTabIndex == 0
        let activeInk = accentColor.resolvedColor(with: traitCollection)
        let idleInk = Theme.textSecondary.resolvedColor(with: traitCollection)
        let countIdleInk = Theme.textTertiary.resolvedColor(with: traitCollection)
        tabButtons[0].setAttributedTitle(NSAttributedString(
            string: "简介",
            attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: overviewSelected ? .semibold : .regular),
                .foregroundColor: overviewSelected ? activeInk : idleInk,
            ]
        ), for: .normal)

        let commentsSelected = activeTabIndex == 1
        let tabTitleStr = isLiveMode ? "弹幕" : "评论"
        let commentsTitle = NSMutableAttributedString(
            string: tabTitleStr,
            attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: commentsSelected ? .semibold : .regular),
                .foregroundColor: commentsSelected ? activeInk : idleInk,
            ]
        )
        let countText: String
        if isLiveMode {
            let liveCount = liveChatItems.isEmpty && store.usesMockData ? Self.mockLiveChatItems.count : liveChatItems.count
            countText = liveCount > 0 ? "\(liveCount)" : ""
        } else {
            countText = commentCountDisplay
        }
        if !countText.isEmpty {
            commentsTitle.append(NSAttributedString(
                string: " \(countText)",
                attributes: [
                    .font: Theme.Font.tabularMeta(size: 11.5, weight: commentsSelected ? .semibold : .regular),
                    .foregroundColor: commentsSelected ? activeInk : countIdleInk,
                ]
            ))
        }
        tabButtons[1].setAttributedTitle(commentsTitle, for: .normal)
        tabUnderline.backgroundColor = activeInk
    }

    private func updateTabUnderline(animated: Bool) {
        guard tabButtons.indices.contains(activeTabIndex), !tabButtons[activeTabIndex].isHidden else { return }
        let btn = tabButtons[activeTabIndex]
        guard btn.bounds.width > 0 else { return }
        let rect = btn.convert(btn.bounds, to: tabBarContainer)
        let lineW: CGFloat = activeTabIndex == 0 ? 22 : min(max(rect.width * 0.56, 26), 44)
        tabUnderlineWidth.constant = lineW
        tabUnderlineCenterX.constant = rect.midX
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                self.tabBarContainer.layoutIfNeeded()
            }
        }
    }

    private func rebuildPortraitTabContent() {
        commentRowViews.removeAll()
        detailContentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        refreshInlineCommentFooter()
        if activeTabIndex == 0 {
            buildOverviewTab()
        } else {
            buildCommentsTab()
        }
    }

    private func extraString(_ key: String) -> String {
        if let v = detail.card.extra[key]?.stringValue, !v.isEmpty { return v }
        if let v = card.extra[key]?.stringValue, !v.isEmpty { return v }
        return ""
    }

    private func extraInt(_ key: String) -> Int {
        if let v = detail.card.extra[key]?.intValue, v > 0 { return v }
        if let v = card.extra[key]?.intValue, v > 0 { return v }
        return 0
    }

    private func buildOverviewTab() {
        // 1. Official Bilibili-style Top Header Row (Creator Bar for Bili/YouTube/Live; Cinema Bar for Renren/Dongpian/TVBox)
        if isCinemaVODMode {
            let cinemaHeader = makeCinemaHeaderRow()
            detailContentStack.addArrangedSubview(cinemaHeader)
            detailContentStack.setCustomSpacing(10, after: cinemaHeader)
        } else {
            let authorBar = makeCreatorHeaderRow()
            detailContentStack.addArrangedSubview(authorBar)
            detailContentStack.setCustomSpacing(10, after: authorBar)
        }

        // 2. Expandable Title + Unified Stats Line (Score · Views · Danmaku · Year/Area/PublishTime)
        let titleBlock = UIStackView()
        titleBlock.axis = .vertical
        titleBlock.spacing = 6

        let titleTrigger = PlayerPressControl()
        titleTrigger.backgroundColor = .clear
        titleTrigger.addTarget(self, action: #selector(didTapToggleDescription), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.numberOfLines = isDescriptionExpanded ? 0 : 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.lineSpacing = 3
        let titleAttr = NSMutableAttributedString()
        let badgeText = card.badge.trimmingCharacters(in: .whitespacesAndNewlines)
        if !badgeText.isEmpty, badgeText.count <= 8, !isLiveMode {
            titleAttr.append(NSAttributedString(attachment: makeInlineTagAttachment(text: badgeText, accent: accentColor, includeFlame: badgeText.contains("热门"))))
            titleAttr.append(NSAttributedString(string: " "))
        }
        titleAttr.append(NSAttributedString(
            string: card.title,
            attributes: [
                .font: UIFont.systemFont(ofSize: 16.5, weight: .semibold),
                .foregroundColor: Theme.textPrimary,
                .paragraphStyle: titleParagraph,
            ]
        ))
        titleLabel.attributedText = titleAttr

        let chevron = UIImageView(
            image: UIImage(
                systemName: isDescriptionExpanded ? "chevron.up" : "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            )
        )
        chevron.tintColor = Theme.textTertiary
        chevron.contentMode = .scaleAspectFit
        chevron.isUserInteractionEnabled = false
        chevron.translatesAutoresizingMaskIntoConstraints = false

        titleTrigger.addSubview(titleLabel)
        titleTrigger.addSubview(chevron)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: titleTrigger.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: titleTrigger.leadingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: titleTrigger.bottomAnchor),

            chevron.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 10),
            chevron.trailingAnchor.constraint(equalTo: titleTrigger.trailingAnchor),
            chevron.topAnchor.constraint(equalTo: titleLabel.topAnchor, constant: 4),
            chevron.widthAnchor.constraint(equalToConstant: 14),
            chevron.heightAnchor.constraint(equalToConstant: 14),
        ])

        titleBlock.addArrangedSubview(titleTrigger)

        // Compact stats line directly below title (★ score · ▶ views · 💬 danmaku · year/area/publish time)
        let resolvedScore = detail.card.score.isEmpty ? card.score : detail.card.score
        let viewCount = extraString("viewCount").isEmpty ? card.viewerCountText : extraString("viewCount")
        let danmakuCount = extraString("danmakuCount")
        let pubTime = extraString("pubTime").isEmpty ? card.publishedText : extraString("pubTime")
        var tailMetaParts: [String] = []
        if isCinemaVODMode {
            if !detail.year.isEmpty { tailMetaParts.append(detail.year) }
            if !detail.area.isEmpty { tailMetaParts.append(detail.area) }
            if currentEpisodes.count > 1, !badgeText.contains("集") {
                tailMetaParts.append("共\(currentEpisodes.count)集")
            }
            if tailMetaParts.isEmpty && !pubTime.isEmpty { tailMetaParts.append(pubTime) }
        } else if !pubTime.isEmpty {
            tailMetaParts.append(pubTime)
        }
        let tailMeta = tailMetaParts.joined(separator: " · ")

        if !resolvedScore.isEmpty || !viewCount.isEmpty || !danmakuCount.isEmpty || !tailMeta.isEmpty {
            let statsRow = UIStackView()
            statsRow.axis = .horizontal
            statsRow.alignment = .center
            statsRow.spacing = 12

            if !resolvedScore.isEmpty {
                statsRow.addArrangedSubview(makeScoreMiniStatView(score: resolvedScore))
            }
            if !viewCount.isEmpty {
                statsRow.addArrangedSubview(makeMiniStatView(symbol: "play.rectangle", text: viewCount))
            }
            if !danmakuCount.isEmpty {
                statsRow.addArrangedSubview(makeMiniStatView(symbol: "text.bubble", text: danmakuCount))
            }
            if !tailMeta.isEmpty {
                let pubLabel = UILabel()
                pubLabel.text = tailMeta
                pubLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
                pubLabel.textColor = Theme.textTertiary
                pubLabel.lineBreakMode = .byTruncatingTail
                statsRow.addArrangedSubview(pubLabel)
            }
            statsRow.addArrangedSubview(UIView())
            titleBlock.addArrangedSubview(statsRow)
        }

        if isDescriptionExpanded {
            let trimmedDesc = detail.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDesc.isEmpty {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = 4.5
                let descLabel = UILabel()
                descLabel.attributedText = NSAttributedString(
                    string: trimmedDesc,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                        .foregroundColor: Theme.textSecondary,
                        .paragraphStyle: paragraph,
                    ]
                )
                descLabel.numberOfLines = 0
                titleBlock.addArrangedSubview(descLabel)
            }
            var creditsLines: [String] = []
            if isCinemaVODMode, !card.author.isEmpty {
                creditsLines.append("导演：\(card.author)")
            }
            if !detail.actors.isEmpty {
                let names = detail.actors.prefix(6).joined(separator: " / ")
                if names != card.author {
                    creditsLines.append("主演：\(names)")
                }
            }
            if !creditsLines.isEmpty {
                let creditsLabel = UILabel()
                creditsLabel.text = creditsLines.joined(separator: "\n")
                creditsLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
                creditsLabel.textColor = Theme.textTertiary
                creditsLabel.numberOfLines = 3
                titleBlock.addArrangedSubview(creditsLabel)
            }
        }

        detailContentStack.addArrangedSubview(titleBlock)
        detailContentStack.setCustomSpacing(10, after: titleBlock)

        // 3. Official Bilibili-style Filled Action Bar (unified across all modes with real capabilities only)
        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.alignment = .center
        actionsRow.spacing = 0

        let resolvedLikeCount = actions.flatMap { $0.likeCount > 0 ? $0.likeCount : nil } ?? extraInt("likeCount")
        let resolvedCoinCount = actions.flatMap { $0.coinCount > 0 ? $0.coinCount : nil } ?? extraInt("coinCount")
        let resolvedFavCount = actions.flatMap { $0.favoriteCount > 0 ? $0.favoriteCount : nil } ?? extraInt("favoriteCount")
        let resolvedShareCount = actions.flatMap { $0.shareCount > 0 ? $0.shareCount : nil } ?? extraInt("shareCount")

        let offersCoin = actions.map { PlayAction.coin.isOffered(by: $0, source: card.source) } ?? false
        let offersTriple = actions.map { PlayAction.triple.isOffered(by: $0, source: card.source) } ?? false

        if offers(.like) {
            let liked = isLikedNow
            let likeText = resolvedLikeCount > 0 ? MediaFormat.compactCount(resolvedLikeCount) : card.likeCountText
            let likeCaption = likeText.isEmpty ? (liked ? "已赞" : "点赞") : likeText
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "hand.thumbsup.fill",
                caption: likeCaption,
                active: liked,
                action: #selector(didTapLikeAction)
            ))
        }

        if offersCoin {
            let coined = actions?.coined ?? false
            let coinCaption = resolvedCoinCount > 0 ? MediaFormat.compactCount(resolvedCoinCount) : "投币"
            actionsRow.addArrangedSubview(makeFilledActionItem(
                customImage: makeBiliCoinIcon(size: 22),
                caption: coinCaption,
                active: coined,
                action: #selector(didTapCoinAction)
            ))
        }

        // Every non-live mode can collect/追剧 (via core when supported, else local library).
        if !isLiveMode || offers(.collect) {
            let collected = isCollectedNow
            let defaultCollect = isCinemaVODMode && currentEpisodes.count > 1 ? (collected ? "已追剧" : "追剧") : (collected ? "已收藏" : "收藏")
            let favCaption = resolvedFavCount > 0 ? MediaFormat.compactCount(resolvedFavCount) : defaultCollect
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "star.fill",
                caption: favCaption,
                active: collected,
                action: #selector(didTapCollectAction)
            ))
        }

        if offersTriple {
            let tripled = isLikedNow && (actions?.coined ?? false) && isCollectedNow
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: "flame.fill",
                caption: "三连",
                active: tripled,
                action: #selector(didTapTripleAction)
            ))
        }

        // For non-Bili VOD modes (YouTube / Renren / Dongpian / TVBox), surface real Quality/Route & Subtitles actions
        // directly in the Bilibili action row so every mode has a balanced, high-utility bar.
        if !isLiveMode && !offersTriple {
            let qualityCaption = selectedQualityLabel == "自动" && routeOptions.count > 1 ? "线路" : selectedQualityLabel
            actionsRow.addArrangedSubview(makeFilledActionItem(
                symbol: routeOptions.count > 1 ? "arrow.triangle.branch" : "sparkles.tv.fill",
                caption: qualityCaption,
                active: false,
                action: #selector(didTapQualitySheet)
            ))
            let hasSubtitles = !(session?.subtitles.isEmpty ?? true) || (store.usesMockData && (card.source == .youtube || card.source == .renren))
            if hasSubtitles {
                actionsRow.addArrangedSubview(makeFilledActionItem(
                    symbol: "captions.bubble.fill",
                    caption: store.settings.subtitlesEnabled ? "双语字幕" : "字幕",
                    active: store.settings.subtitlesEnabled,
                    action: #selector(didTapSubtitleToggleAction)
                ))
            }
        }

        let shareCaption = resolvedShareCount > 0 ? MediaFormat.compactCount(resolvedShareCount) : "分享"
        actionsRow.addArrangedSubview(makeFilledActionItem(
            symbol: "arrowshape.turn.up.right.fill",
            caption: shareCaption,
            active: false,
            action: #selector(didTapShareAction(_:))
        ))

        detailContentStack.addArrangedSubview(actionsRow)
        detailContentStack.setCustomSpacing(10, after: actionsRow)

        // 4. Bilibili UGC Collection / YouTube Playlist (合集) Bar
        if !isLiveMode, let season = seasonRoute {
            let bar = makeCollectionBar(route: season)
            detailContentStack.addArrangedSubview(bar)
            detailContentStack.setCustomSpacing(10, after: bar)
        }

        // 5. Video Chapters Strip (YouTube & Bilibili chapters)
        if !isLiveMode && !displayedChapters.isEmpty {
            let chapterStrip = makeChaptersStrip(chapters: displayedChapters)
            detailContentStack.addArrangedSubview(chapterStrip)
            detailContentStack.setCustomSpacing(10, after: chapterStrip)
        }

        // 6. Horizontal Video Tag Chips (matching official Bilibili tag pills)
        if !isLiveMode && !detail.tags.isEmpty {
            let tagsStrip = makeTagChipsStrip(tags: Array(detail.tags.prefix(12)))
            detailContentStack.addArrangedSubview(tagsStrip)
            detailContentStack.setCustomSpacing(10, after: tagsStrip)
        }

        // 7. Compact Live Layout Switcher (live mode only)
        if isLiveMode {
            let track = UIView()
            track.backgroundColor = PlayerPalette.wellBg
            track.applyContinuousCorners(10)
            track.translatesAutoresizingMaskIntoConstraints = false
            track.heightAnchor.constraint(equalToConstant: 38).isActive = true

            let segStack = UIStackView()
            segStack.axis = .horizontal
            segStack.distribution = .fillEqually
            segStack.spacing = 3
            segStack.translatesAutoresizingMaskIntoConstraints = false
            track.addSubview(segStack)

            NSLayoutConstraint.activate([
                segStack.topAnchor.constraint(equalTo: track.topAnchor, constant: 3),
                segStack.bottomAnchor.constraint(equalTo: track.bottomAnchor, constant: -3),
                segStack.leadingAnchor.constraint(equalTo: track.leadingAnchor, constant: 3),
                segStack.trailingAnchor.constraint(equalTo: track.trailingAnchor, constant: -3),
            ])

            for (idx, option) in LiveGridLayout.allCases.enumerated() {
                let selected = option == liveLayout
                let btn = UIButton(type: .system)
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = selected ? Theme.positive.withAlphaComponent(0.18) : .clear
                cfg.baseForegroundColor = selected ? Theme.positive : Theme.textSecondary
                cfg.cornerStyle = .fixed
                cfg.background.cornerRadius = 7
                cfg.contentInsets = .zero
                cfg.attributedTitle = AttributedString(
                    option.rawValue,
                    attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .medium)])
                )
                btn.configuration = cfg
                btn.applyContinuousCorners(7)
                btn.tag = idx
                btn.addTarget(self, action: #selector(didSelectLiveLayoutButton(_:)), for: .touchUpInside)
                segStack.addArrangedSubview(btn)
            }

            detailContentStack.addArrangedSubview(track)
        }

        // 8. Season Strip (multi-season series: Renren, Dongpian, TVBox)
        if !isLiveMode && detail.seasons.count > 1 {
            let seasonStrip = makeSeasonStrip()
            detailContentStack.addArrangedSubview(seasonStrip)
            detailContentStack.setCustomSpacing(10, after: seasonStrip)
        }

        // 9. Multi-Route Quick Switcher (TVBox / Dongpian multi-source routes)
        let playableRoutes = routeOptions.filter { $0.id != "season" }
        if !isLiveMode && playableRoutes.count > 1 {
            let routeBlock = makeInlineRoutesStrip(routes: playableRoutes)
            detailContentStack.addArrangedSubview(routeBlock)
            detailContentStack.setCustomSpacing(10, after: routeBlock)
        }

        // 10. Compact Episode Strip (non-live, multi-episode only)
        if !isLiveMode && currentEpisodes.count > 1 {
            let epBlock = UIStackView()
            epBlock.axis = .vertical
            epBlock.spacing = 8

            let epHeader = UIStackView()
            epHeader.axis = .horizontal
            epHeader.alignment = .center
            epHeader.spacing = 8

            let title = UILabel()
            title.text = "选集"
            title.font = .systemFont(ofSize: 14.5, weight: .semibold)
            title.textColor = Theme.textPrimary

            let countLabel = UILabel()
            countLabel.text = "共 \(currentEpisodes.count) 集"
            countLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
            countLabel.textColor = Theme.textTertiary

            var allCfg = UIButton.Configuration.plain()
            allCfg.baseForegroundColor = Theme.textSecondary
            allCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 0)
            allCfg.attributedTitle = AttributedString(
                "全部 ›",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .regular)])
            )
            let allBtn = UIButton(type: .system)
            allBtn.configuration = allCfg
            allBtn.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

            epHeader.addArrangedSubview(title)
            epHeader.addArrangedSubview(countLabel)
            epHeader.addArrangedSubview(UIView())
            epHeader.addArrangedSubview(allBtn)
            epBlock.addArrangedSubview(epHeader)

            let epScroll = UIScrollView()
            epScroll.showsHorizontalScrollIndicator = false
            epScroll.translatesAutoresizingMaskIntoConstraints = false
            epScroll.heightAnchor.constraint(equalToConstant: 34).isActive = true

            let epStack = UIStackView()
            epStack.axis = .horizontal
            epStack.spacing = 8
            epStack.translatesAutoresizingMaskIntoConstraints = false
            epScroll.addSubview(epStack)
            NSLayoutConstraint.activate([
                epStack.topAnchor.constraint(equalTo: epScroll.contentLayoutGuide.topAnchor),
                epStack.bottomAnchor.constraint(equalTo: epScroll.contentLayoutGuide.bottomAnchor),
                epStack.leadingAnchor.constraint(equalTo: epScroll.contentLayoutGuide.leadingAnchor),
                epStack.trailingAnchor.constraint(equalTo: epScroll.contentLayoutGuide.trailingAnchor),
                epStack.heightAnchor.constraint(equalTo: epScroll.frameLayoutGuide.heightAnchor),
            ])

            var selectedEpisodeBtn: UIButton?
            for ep in currentEpisodes.prefix(24) {
                let selected = ep.index == episodeIndex
                let btn = UIButton(type: .system)
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
                cfg.baseForegroundColor = selected ? accentColor : Theme.textPrimary
                cfg.cornerStyle = .fixed
                cfg.background.cornerRadius = 8
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
                cfg.attributedTitle = AttributedString(
                    ep.title,
                    attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 13, weight: selected ? .semibold : .regular)])
                )
                btn.configuration = cfg
                btn.applyContinuousCorners(8)
                btn.tag = ep.index
                btn.addTarget(self, action: #selector(didTapInlineEpisode(_:)), for: .touchUpInside)
                epStack.addArrangedSubview(btn)
                if selected { selectedEpisodeBtn = btn }
            }
            epBlock.addArrangedSubview(epScroll)
            if let targetBtn = selectedEpisodeBtn, episodeIndex > 0 {
                DispatchQueue.main.async { [weak epScroll, weak targetBtn] in
                    guard let scroll = epScroll, let btn = targetBtn else { return }
                    scroll.layoutIfNeeded()
                    let maxX = max(0, scroll.contentSize.width - scroll.bounds.width)
                    guard maxX > 0 else { return }
                    let desiredX = min(maxX, max(0, btn.frame.midX - scroll.bounds.width * 0.5))
                    scroll.setContentOffset(CGPoint(x: desiredX, y: 0), animated: false)
                }
            }

            detailContentStack.addArrangedSubview(epBlock)
            detailContentStack.setCustomSpacing(10, after: epBlock)
        }

        // 11. Official Bilibili-style Related Videos Feed (16:10 cover + 3-line metadata, up to 20 items)
        if !detail.related.isEmpty {
            let divider = makeAdaptiveHairline()
            detailContentStack.addArrangedSubview(divider)
            detailContentStack.setCustomSpacing(4, after: divider)

            let relBlock = UIStackView()
            relBlock.axis = .vertical
            relBlock.spacing = 0

            let items = Array(detail.related.prefix(20))
            for (idx, item) in items.enumerated() {
                let row = makeRelatedVideoRow(item: item, index: idx)
                relBlock.addArrangedSubview(row)
                if idx < items.count - 1 {
                    relBlock.addArrangedSubview(makeAdaptiveHairline())
                }
            }

            detailContentStack.addArrangedSubview(relBlock)
        }
    }

    private func makeCreatorHeaderRow() -> UIView {
        let authorBar = UIStackView()
        authorBar.axis = .horizontal
        authorBar.alignment = .center
        authorBar.spacing = 12

        let authorControl = PlayerPressControl()
        authorControl.backgroundColor = .clear
        authorControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        authorControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorControl.addTarget(self, action: #selector(didTapCreatorRow), for: .touchUpInside)

        let displayName = card.author.isEmpty ? (detail.studioName.isEmpty ? card.source.label : detail.studioName) : card.author
        let avatar = AvatarBadgeView()
        avatar.isUserInteractionEnabled = false
        avatar.configure(
            name: displayName,
            mood: card.artworkMood,
            fontSize: 14,
            avatarURL: session?.authorAvatarURL ?? detail.card.authorAvatarURL ?? card.authorAvatarURL
        )
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = UILabel()
        nameLabel.text = displayName
        nameLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        let isAuthorHighlighted = card.source == .bili || detail.card.extra["authorVip"]?.boolValue == true
        nameLabel.textColor = isAuthorHighlighted ? accentColor : Theme.textPrimary
        nameLabel.numberOfLines = 1
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let fansText = extraString("authorFans")
        let videosText = extraString("authorVideos")
        let authorMetaText: String
        if !fansText.isEmpty || !videosText.isEmpty {
            authorMetaText = [fansText, videosText].filter { !$0.isEmpty }.joined(separator: "  ")
        } else if isLiveMode {
            authorMetaText = [card.categoryTag, card.viewerCountText].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            authorMetaText = detail.seriesMeta
        }

        let metaLabel = UILabel()
        metaLabel.text = authorMetaText
        metaLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        metaLabel.textColor = Theme.textTertiary
        metaLabel.numberOfLines = 1
        metaLabel.isHidden = authorMetaText.isEmpty
        metaLabel.isUserInteractionEnabled = false
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        authorControl.addSubview(avatar)
        authorControl.addSubview(nameLabel)
        authorControl.addSubview(metaLabel)

        var authorConstraints: [NSLayoutConstraint] = [
            authorControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            avatar.leadingAnchor.constraint(equalTo: authorControl.leadingAnchor),
            avatar.centerYAnchor.constraint(equalTo: authorControl.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 38),
            avatar.heightAnchor.constraint(equalToConstant: 38),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),
        ]
        if authorMetaText.isEmpty {
            authorConstraints.append(nameLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor))
        } else {
            authorConstraints.append(contentsOf: [
                nameLabel.topAnchor.constraint(equalTo: avatar.topAnchor, constant: 1),
                metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
                metaLabel.bottomAnchor.constraint(equalTo: avatar.bottomAnchor, constant: -1),
                metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate(authorConstraints)

        let followed = isFollowingAuthor
        let followButton = UIButton(type: .system)
        var followCfg = UIButton.Configuration.filled()
        followCfg.baseBackgroundColor = followed ? PlayerPalette.wellBg : accentColor
        followCfg.baseForegroundColor = followed ? Theme.textSecondary : Theme.accentOnFillInk(for: card.source)
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        followCfg.attributedTitle = AttributedString(
            followed ? "已关注" : "+ 关注",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: followed ? .medium : .semibold)])
        )
        followButton.configuration = followCfg
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            followButton.heightAnchor.constraint(equalToConstant: 30),
            followButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        followButton.addTarget(self, action: #selector(didTapFollowAuthor), for: .touchUpInside)

        authorBar.addArrangedSubview(authorControl)
        if offers(.follow) { authorBar.addArrangedSubview(followButton) }
        return authorBar
    }

    private func makeCinemaHeaderRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12

        let infoControl = PlayerPressControl()
        infoControl.backgroundColor = .clear
        infoControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        infoControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        infoControl.addTarget(self, action: #selector(didTapToggleDescription), for: .touchUpInside)

        let poster = MediaArtworkView()
        poster.isUserInteractionEnabled = false
        poster.applyContinuousCorners(8)
        poster.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            showBottomScrim: false,
            coverURL: detail.card.coverURL ?? card.coverURL
        )
        poster.translatesAutoresizingMaskIntoConstraints = false

        let primaryText: String
        if !card.author.isEmpty {
            primaryText = "\(card.source.label) · 导演 \(card.author)"
        } else if !detail.actors.isEmpty {
            primaryText = "\(card.source.label) · \(detail.actors.prefix(2).joined(separator: " / "))"
        } else {
            primaryText = detail.studioName.isEmpty ? card.source.label : detail.studioName
        }

        let titleLbl = UILabel()
        titleLbl.text = primaryText
        titleLbl.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLbl.textColor = Theme.textPrimary
        titleLbl.numberOfLines = 1
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        var subParts: [String] = []
        if !card.categoryTag.isEmpty { subParts.append(card.categoryTag) }
        if !detail.area.isEmpty { subParts.append(detail.area) }
        if !detail.year.isEmpty { subParts.append(detail.year) }
        if detail.seasons.count > 1 {
            subParts.append("更新至 \(detail.seasons.count) 季")
        } else if currentEpisodes.count > 1 {
            subParts.append("全 \(currentEpisodes.count) 集")
        } else if !card.formattedDuration.isEmpty {
            subParts.append(card.formattedDuration)
        }
        var seen = Set<String>()
        let metaText = subParts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " · ")

        let metaLbl = UILabel()
        metaLbl.text = metaText
        metaLbl.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        metaLbl.textColor = Theme.textTertiary
        metaLbl.numberOfLines = 1
        metaLbl.isHidden = metaText.isEmpty
        metaLbl.isUserInteractionEnabled = false
        metaLbl.translatesAutoresizingMaskIntoConstraints = false

        infoControl.addSubview(poster)
        infoControl.addSubview(titleLbl)
        infoControl.addSubview(metaLbl)

        var constraints: [NSLayoutConstraint] = [
            infoControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            poster.leadingAnchor.constraint(equalTo: infoControl.leadingAnchor),
            poster.centerYAnchor.constraint(equalTo: infoControl.centerYAnchor),
            poster.widthAnchor.constraint(equalToConstant: 36),
            poster.heightAnchor.constraint(equalToConstant: 36),

            titleLbl.leadingAnchor.constraint(equalTo: poster.trailingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: infoControl.trailingAnchor),
        ]
        if metaText.isEmpty {
            constraints.append(titleLbl.centerYAnchor.constraint(equalTo: poster.centerYAnchor))
        } else {
            constraints.append(contentsOf: [
                titleLbl.topAnchor.constraint(equalTo: poster.topAnchor, constant: 1),
                metaLbl.leadingAnchor.constraint(equalTo: titleLbl.leadingAnchor),
                metaLbl.bottomAnchor.constraint(equalTo: poster.bottomAnchor, constant: -1),
                metaLbl.trailingAnchor.constraint(lessThanOrEqualTo: infoControl.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate(constraints)

        let collected = isCollectedNow
        let isSeries = currentEpisodes.count > 1
        let trackButton = UIButton(type: .system)
        var trackCfg = UIButton.Configuration.filled()
        trackCfg.baseBackgroundColor = collected ? PlayerPalette.wellBg : accentColor
        trackCfg.baseForegroundColor = collected ? Theme.textSecondary : Theme.accentOnFillInk(for: card.source)
        trackCfg.cornerStyle = .capsule
        trackCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        trackCfg.attributedTitle = AttributedString(
            collected ? (isSeries ? "已追剧" : "已收藏") : (isSeries ? "+ 追剧" : "+ 收藏"),
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: collected ? .medium : .semibold)])
        )
        trackButton.configuration = trackCfg
        trackButton.setContentHuggingPriority(.required, for: .horizontal)
        trackButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        trackButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            trackButton.heightAnchor.constraint(equalToConstant: 30),
            trackButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        trackButton.addTarget(self, action: #selector(didTapCollectAction), for: .touchUpInside)

        row.addArrangedSubview(infoControl)
        row.addArrangedSubview(trackButton)
        return row
    }

    private func makeChaptersStrip(chapters: [ChapterMarkerItem]) -> UIView {
        let block = UIStackView()
        block.axis = .vertical
        block.spacing = 6

        let header = UILabel()
        header.text = "章节 · 共 \(chapters.count) 段"
        header.font = .systemFont(ofSize: 13, weight: .semibold)
        header.textColor = Theme.textSecondary
        block.addArrangedSubview(header)

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        let now = currentSeconds
        for (idx, chapter) in chapters.prefix(24).enumerated() {
            let active = now >= chapter.startSec && (chapter.endSec <= chapter.startSec || now < chapter.endSec)
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = active ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = active ? accentColor : Theme.textPrimary
            cfg.cornerStyle = .fixed
            cfg.background.cornerRadius = 8
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            cfg.attributedTitle = AttributedString(
                "\(MediaFormat.clock(chapter.startSec))  \(chapter.title)",
                attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: active ? .semibold : .regular)])
            )
            btn.configuration = cfg
            btn.applyContinuousCorners(8)
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapChapterChip(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        block.addArrangedSubview(scroll)
        return block
    }

    private func makeInlineRoutesStrip(routes: [MediaRoute]) -> UIView {
        let block = UIStackView()
        block.axis = .vertical
        block.spacing = 6

        let header = UILabel()
        header.text = "播放线路"
        header.font = .systemFont(ofSize: 13.5, weight: .semibold)
        header.textColor = Theme.textPrimary
        block.addArrangedSubview(header)

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        for (idx, route) in routes.enumerated() {
            let selected = idx == selectedRouteIndex
            let label = route.qualityHint.isEmpty ? route.name : "\(route.name) · \(route.qualityHint)"
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = selected ? accentColor : Theme.textSecondary
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
            cfg.attributedTitle = AttributedString(
                label,
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .regular)])
            )
            btn.configuration = cfg
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapInlineRoute(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        block.addArrangedSubview(scroll)
        return block
    }

    private func makeScoreMiniStatView(score: String) -> UIView {
        let clean = score.trimmingCharacters(in: .whitespacesAndNewlines)
        let isHeat = clean.contains("热度")
        let icon = UIImageView(image: UIImage(
            systemName: isHeat ? "flame.fill" : "star.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        ))
        icon.tintColor = UIColor(hex: 0xF59E0B)
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = (isHeat || clean.hasSuffix("分")) ? clean : "\(clean)分"
        label.font = Theme.Font.tabularMeta(size: 12, weight: .semibold)
        label.textColor = traitCollection.userInterfaceStyle == .dark ? UIColor(hex: 0xFBBF24) : UIColor(hex: 0xB45309)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        return stack
    }

    private func makeCollectionBar(route: MediaRoute) -> UIControl {
        let control = PlayerPressControl()
        control.backgroundColor = PlayerPalette.wellBg
        control.applyContinuousCorners(8)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: 42).isActive = true
        control.addTarget(self, action: #selector(didTapCollectionBar), for: .touchUpInside)

        let rawTitle = extraString("seasonTitle")
        let displayTitle: String
        if !rawTitle.isEmpty {
            displayTitle = "合集 · \(rawTitle)"
        } else {
            displayTitle = route.name.replacingOccurrences(of: "合集·", with: "合集 · ")
        }

        let titleLabel = UILabel()
        titleLabel.text = displayTitle
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .medium)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let currentPos = (route.episodes.firstIndex { $0.id == card.id } ?? episodeIndex) + 1
        let icon = UIImageView(image: UIImage(
            systemName: "chart.bar.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        ))
        icon.tintColor = Theme.textTertiary
        icon.isUserInteractionEnabled = false

        let indexLabel = UILabel()
        indexLabel.text = "\(currentPos)/\(route.episodes.count)"
        indexLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        indexLabel.textColor = Theme.textSecondary
        indexLabel.isUserInteractionEnabled = false

        let arrow = UIImageView(image: UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ))
        arrow.tintColor = Theme.textTertiary
        arrow.isUserInteractionEnabled = false

        let rightStack = UIStackView(arrangedSubviews: [icon, indexLabel, arrow])
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 4
        rightStack.isUserInteractionEnabled = false
        rightStack.setContentHuggingPriority(.required, for: .horizontal)
        rightStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        control.addSubview(titleLabel)
        control.addSubview(rightStack)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -10),

            rightStack.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -12),
            rightStack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ])
        return control
    }

    private func makeTagChipsStrip(tags: [String]) -> UIView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        for tag in tags {
            let pill = UIView()
            pill.backgroundColor = PlayerPalette.wellBg
            pill.applyContinuousCorners(14)

            let icon = UIImageView(image: UIImage(
                systemName: "number",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            ))
            icon.tintColor = Theme.textTertiary

            let label = UILabel()
            label.text = tag
            label.font = .systemFont(ofSize: 12, weight: .regular)
            label.textColor = Theme.textSecondary

            let inner = UIStackView(arrangedSubviews: [icon, label])
            inner.axis = .horizontal
            inner.alignment = .center
            inner.spacing = 4
            inner.translatesAutoresizingMaskIntoConstraints = false
            pill.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: pill.topAnchor),
                inner.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
                inner.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
                inner.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            ])
            stack.addArrangedSubview(pill)
        }
        return scroll
    }

    private func makeRelatedVideoRow(item: MediaCard, index: Int) -> UIControl {
        let row = PlayerPressControl()
        row.backgroundColor = .clear
        row.tag = index
        row.addTarget(self, action: #selector(didTapRelatedCard(_:)), for: .touchUpInside)

        let thumb = MediaArtworkView()
        thumb.isUserInteractionEnabled = false
        thumb.applyContinuousCorners(6)
        thumb.configure(
            mood: item.artworkMood,
            monogram: item.artworkMonogram,
            bottomRightText: item.durationSec > 0 ? item.formattedDuration : nil,
            coverURL: item.coverURL
        )
        thumb.translatesAutoresizingMaskIntoConstraints = false

        let title = UILabel()
        title.text = item.title
        title.font = .systemFont(ofSize: 14.5, weight: .regular)
        title.textColor = Theme.textPrimary
        title.numberOfLines = 2
        title.lineBreakMode = .byTruncatingTail
        title.isUserInteractionEnabled = false
        title.translatesAutoresizingMaskIntoConstraints = false

        let authorRow = UIStackView()
        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 5
        authorRow.isUserInteractionEnabled = false

        if !item.badge.isEmpty {
            let tagLbl = PlayerPaddedBadgeLabel()
            tagLbl.text = item.badge
            tagLbl.font = .systemFont(ofSize: 10, weight: .medium)
            tagLbl.textColor = PlayerPalette.warmBadgeInk
            tagLbl.backgroundColor = PlayerPalette.warmBadgeBg
            tagLbl.setContentHuggingPriority(.required, for: .horizontal)
            tagLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
            authorRow.addArrangedSubview(tagLbl)
        } else if !item.author.isEmpty {
            let upIcon = UIImageView(image: UIImage(
                systemName: "person.crop.square",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .regular)
            ))
            upIcon.tintColor = Theme.textTertiary
            upIcon.setContentHuggingPriority(.required, for: .horizontal)
            authorRow.addArrangedSubview(upIcon)
        }

        let authorLbl = UILabel()
        authorLbl.text = item.author
        authorLbl.font = .systemFont(ofSize: 12, weight: .regular)
        authorLbl.textColor = Theme.textSecondary
        authorLbl.lineBreakMode = .byTruncatingTail
        authorLbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorRow.addArrangedSubview(authorLbl)
        authorRow.addArrangedSubview(UIView())

        let statsRow = UIStackView()
        statsRow.axis = .horizontal
        statsRow.alignment = .center
        statsRow.spacing = 12
        statsRow.isUserInteractionEnabled = false

        let relViews = item.extra["viewCount"]?.stringValue ?? item.viewerCountText
        let relDanmaku = item.extra["danmakuCount"]?.stringValue ?? ""
        if !item.score.isEmpty {
            statsRow.addArrangedSubview(makeScoreMiniStatView(score: item.score))
        }
        if !relViews.isEmpty {
            statsRow.addArrangedSubview(makeMiniStatView(symbol: "play.rectangle", text: relViews, fontSize: 11.5))
        }
        if !relDanmaku.isEmpty {
            statsRow.addArrangedSubview(makeMiniStatView(symbol: "text.bubble", text: relDanmaku, fontSize: 11.5))
        }
        let fallbackText = [item.publishedText, item.subtitle].first { !$0.isEmpty } ?? ""
        if relViews.isEmpty && relDanmaku.isEmpty && !fallbackText.isEmpty {
            let fallback = UILabel()
            fallback.text = fallbackText
            fallback.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
            fallback.textColor = Theme.textTertiary
            fallback.lineBreakMode = .byTruncatingTail
            statsRow.addArrangedSubview(fallback)
        }
        statsRow.addArrangedSubview(UIView())

        let bottomMeta = UIStackView(arrangedSubviews: [authorRow, statsRow])
        bottomMeta.axis = .vertical
        bottomMeta.spacing = 4
        bottomMeta.isUserInteractionEnabled = false
        bottomMeta.translatesAutoresizingMaskIntoConstraints = false
        statsRow.isHidden = item.score.isEmpty && relViews.isEmpty && relDanmaku.isEmpty && fallbackText.isEmpty

        row.addSubview(thumb)
        row.addSubview(title)
        row.addSubview(bottomMeta)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 106),

            thumb.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            thumb.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 140),
            thumb.heightAnchor.constraint(equalToConstant: 86),

            title.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 1),
            title.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(equalTo: row.trailingAnchor),

            bottomMeta.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            bottomMeta.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            bottomMeta.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -1),
        ])
        return row
    }

    private func makeMiniStatView(symbol: String, text: String, fontSize: CGFloat = 12) -> UIView {
        let icon = UIImageView(image: UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: fontSize - 1.5, weight: .regular)
        ))
        icon.tintColor = Theme.textTertiary
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let label = UILabel()
        label.text = text
        label.font = Theme.Font.tabularMeta(size: fontSize, weight: .regular)
        label.textColor = Theme.textTertiary
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.isUserInteractionEnabled = false
        return stack
    }

    private func buildCommentsTab() {
        if isLiveMode {
            buildLiveChatTab()
            return
        }
        loadCommentsIfNeeded()

        // 1. Official Bilibili Sort Header: 热门评论   ≡ 按热度
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center

        let heading = UILabel()
        heading.text = commentSortNewest ? "最新评论" : "热门评论"
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = Theme.textPrimary

        let sortBtn = UIButton(type: .system)
        var sortCfg = UIButton.Configuration.plain()
        sortCfg.image = UIImage(
            systemName: "line.3.horizontal.decrease",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        )
        sortCfg.imagePadding = 4
        sortCfg.baseForegroundColor = Theme.textSecondary
        sortCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 0)
        sortCfg.attributedTitle = AttributedString(
            commentSortNewest ? "按时间" : "按热度",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: .regular)])
        )
        sortBtn.configuration = sortCfg
        sortBtn.addTarget(self, action: #selector(didTapToggleCommentSort), for: .touchUpInside)

        headerRow.addArrangedSubview(heading)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(sortBtn)
        detailContentStack.addArrangedSubview(headerRow)
        detailContentStack.setCustomSpacing(2, after: headerRow)

        let listStack = UIStackView()
        listStack.axis = .vertical
        listStack.spacing = 0

        let items = displayedComments
        if items.isEmpty {
            let empty = UILabel()
            if let commentsError {
                empty.text = "评论加载失败：\(commentsError)"
                empty.numberOfLines = 2
            } else {
                empty.text = store.coreRepository == nil || commentsLoadedFor == card.id ? "还没有评论" : "评论加载中…"
            }
            empty.font = .systemFont(ofSize: 13.5, weight: .regular)
            empty.textColor = Theme.textTertiary
            empty.textAlignment = .center
            empty.heightAnchor.constraint(equalToConstant: 96).isActive = true
            listStack.addArrangedSubview(empty)
        }

        for (idx, item) in items.enumerated() {
            listStack.addArrangedSubview(makeCommentRow(item: item))
            if idx < items.count - 1 {
                listStack.addArrangedSubview(makeInsetHairline(leading: 48))
            }
        }

        if commentsHasMore {
            let footerBtn = UIButton(type: .system)
            var fCfg = UIButton.Configuration.plain()
            fCfg.baseForegroundColor = Theme.textSecondary
            fCfg.showsActivityIndicator = isLoadingComments
            fCfg.attributedTitle = AttributedString(
                isLoadingComments ? "正在加载更多评论…" : "加载更多评论",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .regular)])
            )
            footerBtn.configuration = fCfg
            footerBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
            footerBtn.addTarget(self, action: #selector(didTapLoadMoreComments), for: .touchUpInside)
            listStack.addArrangedSubview(footerBtn)
        }

        detailContentStack.addArrangedSubview(listStack)
    }

    private func makeCommentRow(item: CommentItem) -> UIView {
        let canReply = showsInlineCommentCompose
        let row = CommentRowView(
            content: CommentContent(item), accent: accentColor,
            accentInk: Theme.accentOnFillInk(for: card.source), canReply: canReply
        )
        if canReply {
            row.onReply = { [weak self] in self?.setInlineReplyTarget(item) }
        }
        row.onLike = { [weak self] in self?.toggleCommentLike(item.id) }
        row.onOpenImage = { [weak self] index in self?.openCommentImages(item.imageURLs, at: index) }
        row.onOpenLink = { [weak self] url in self?.openCommentLink(url) }
        if !item.replies.isEmpty || item.replyCount > 0 {
            row.footerStack.addArrangedSubview(makeRepliesPreview(item))
        }
        commentRowViews[item.id] = row
        return row
    }

    /// The grey box under a comment: its first replies, and 「共 N 条回复」, which opens the thread.
    private func makeRepliesPreview(_ item: CommentItem) -> UIView {
        let repliesWell = PlayerPressControl()
        repliesWell.backgroundColor = PlayerPalette.wellBg
        repliesWell.applyContinuousCorners(6)
        repliesWell.accessibilityLabel = "查看全部 \(max(item.replyCount, item.replies.count)) 条回复"
        repliesWell.addAction(UIAction { [weak self] _ in self?.openCommentThread(item) }, for: .touchUpInside)
        let repliesStack = UIStackView()
        repliesStack.axis = .vertical
        repliesStack.spacing = 6
        repliesStack.isUserInteractionEnabled = false
        repliesStack.translatesAutoresizingMaskIntoConstraints = false
        repliesWell.addSubview(repliesStack)
        NSLayoutConstraint.activate([
            repliesStack.topAnchor.constraint(equalTo: repliesWell.topAnchor, constant: 10),
            repliesStack.leadingAnchor.constraint(equalTo: repliesWell.leadingAnchor, constant: 12),
            repliesStack.trailingAnchor.constraint(equalTo: repliesWell.trailingAnchor, constant: -12),
            repliesStack.bottomAnchor.constraint(equalTo: repliesWell.bottomAnchor, constant: -10),
        ])

        let shown = Array(item.replies.prefix(2))
        for reply in shown {
            let label = UILabel()
            label.numberOfLines = 2
            func render() {
                let font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
                let text = NSMutableAttributedString(string: reply.author, attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5, weight: .medium), .foregroundColor: PlayerPalette.linkBlue,
                ])
                text.append(NSAttributedString(string: "：", attributes: [.font: font, .foregroundColor: Theme.textPrimary]))
                text.append(CommentRichText.make(
                    text: reply.text, segments: reply.segments, replyTo: reply.replyTo,
                    font: font, color: Theme.textPrimary, linkColor: PlayerPalette.linkBlue,
                    onEmotesLoaded: { [weak label] in if label != nil { render() } }
                ))
                if !reply.imageURLs.isEmpty {
                    text.append(NSAttributedString(string: " [图片]", attributes: [.font: font, .foregroundColor: PlayerPalette.linkBlue]))
                }
                label.attributedText = text
            }
            render()
            repliesStack.addArrangedSubview(label)
        }

        let total = max(item.replyCount, item.replies.count)
        if total > shown.count || shown.isEmpty {
            let more = UILabel()
            more.text = "共\(total)条回复 ›"
            more.font = .systemFont(ofSize: 13, weight: .medium)
            more.textColor = PlayerPalette.linkBlue
            repliesStack.addArrangedSubview(more)
        }
        return repliesWell
    }

    private func toggleCommentLike(_ id: String) {
        guard let repository = store.coreRepository, let before = comments.first(where: { $0.id == id }) else { return }
        let liked = !before.liked
        setCommentLike(id, liked: liked, count: max(0, before.likeCount + (liked ? 1 : -1)))
        let target = card
        Task { [weak self] in
            do {
                try await repository.likeComment(on: target, episodeId: nil, commentId: id, like: liked)
            } catch {
                guard let self, self.card == target else { return }
                self.setCommentLike(id, liked: before.liked, count: before.likeCount)
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: target.source), in: self)
            }
        }
    }

    private func setCommentLike(_ id: String, liked: Bool, count: Int) {
        guard let index = comments.firstIndex(where: { $0.id == id }) else { return }
        comments[index].liked = liked
        comments[index].likeCount = count
        commentRowViews[id]?.setLiked(liked, count: count)
    }

    private func openCommentImages(_ urls: [URL], at index: Int) {
        guard !urls.isEmpty else { return }
        present(ImageGalleryViewController(urls: urls, startIndex: index), animated: true)
    }

    /// Links leave the app: a Bilibili link opens in its app when installed, else in Safari.
    private func openCommentLink(_ url: URL) {
        UIApplication.shared.open(url)
    }

    /// 评论详情 over the lower part of the page, so the video keeps playing above it.
    private func openCommentThread(_ item: CommentItem) {
        let thread = CommentThreadViewController(card: card, root: item, store: store, canPost: showsInlineCommentCompose)
        thread.onRootChanged = { [weak self] root in
            guard let self, let index = self.comments.firstIndex(where: { $0.id == root.id }) else { return }
            let countChanged = self.comments[index].replyCount != root.replyCount
            self.comments[index] = root
            if countChanged {
                self.rebuildPortraitTabContent()
            } else {
                self.commentRowViews[root.id]?.setLiked(root.liked, count: root.likeCount)
            }
        }
        thread.onOpenLink = { [weak self] url in self?.openCommentLink(url) }
        if let sheet = thread.sheetPresentationController {
            let belowStage = UISheetPresentationController.Detent.custom(identifier: .init("commentThread")) { context in
                context.maximumDetentValue * 0.70
            }
            sheet.detents = [belowStage, .large()]
            sheet.selectedDetentIdentifier = belowStage.identifier
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 16
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        present(thread, animated: true)
    }

    private func makeFilledActionItem(
        symbol: String? = nil,
        customImage: UIImage? = nil,
        caption: String,
        active: Bool,
        action: Selector
    ) -> UIControl {
        let control = PlayerPressControl()
        control.backgroundColor = .clear
        control.addTarget(self, action: action, for: .touchUpInside)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: 58).isActive = true

        let iconImage: UIImage?
        if let customImage {
            iconImage = customImage.withRenderingMode(.alwaysTemplate)
        } else if let symbol {
            iconImage = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
            )
        } else {
            iconImage = nil
        }

        let iconView = UIImageView(image: iconImage)
        iconView.tintColor = active ? accentColor : PlayerPalette.actionIconIdle
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
        ])

        let label = UILabel()
        label.text = caption
        label.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
        label.textColor = active ? accentColor : PlayerPalette.actionCaptionIdle
        label.textAlignment = .center
        label.isUserInteractionEnabled = false

        let stack = UIStackView(arrangedSubviews: [iconView, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: control.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ])
        return control
    }

    private func makeBiliCoinIcon(size: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            let rect = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
            UIColor.black.setFill()
            ctx.cgContext.fillEllipse(in: rect)
            ctx.cgContext.setBlendMode(.clear)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size * 0.56, weight: .bold),
                .foregroundColor: UIColor.black,
            ]
            let text = "币" as NSString
            let textSize = text.size(withAttributes: attrs)
            text.draw(
                at: CGPoint(x: (size - textSize.width) / 2, y: (size - textSize.height) / 2 - 0.5),
                withAttributes: attrs
            )
        }.withRenderingMode(.alwaysTemplate)
    }

    private func makeDanmakuBadgeIcon(enabled: Bool, accent: UIColor) -> UIImage {
        let size = CGSize(width: 20, height: 18)
        let strokeColor = (enabled ? Theme.textPrimary : Theme.textTertiary).resolvedColor(with: traitCollection)
        let accentResolved = accent.resolvedColor(with: traitCollection)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let box = CGRect(x: 1, y: 2, width: 15, height: 14)
            let path = UIBezierPath(roundedRect: box, cornerRadius: 3.5)
            path.lineWidth = 1.4
            strokeColor.setStroke()
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9.5, weight: .semibold),
                .foregroundColor: strokeColor,
            ]
            let glyph = "弹" as NSString
            let gSize = glyph.size(withAttributes: attrs)
            glyph.draw(
                at: CGPoint(x: box.midX - gSize.width / 2, y: box.midY - gSize.height / 2 - 0.5),
                withAttributes: attrs
            )

            let dot = CGRect(x: 11.5, y: 10, width: 7.5, height: 7.5)
            (enabled ? accentResolved : Theme.textTertiary.resolvedColor(with: traitCollection)).setFill()
            UIBezierPath(ovalIn: dot).fill()

            let mark = UIBezierPath()
            if enabled {
                mark.move(to: CGPoint(x: dot.minX + 1.8, y: dot.midY))
                mark.addLine(to: CGPoint(x: dot.midX - 0.3, y: dot.maxY - 2.0))
                mark.addLine(to: CGPoint(x: dot.maxX - 1.6, y: dot.minY + 2.0))
            } else {
                mark.move(to: CGPoint(x: dot.minX + 2.1, y: dot.minY + 2.1))
                mark.addLine(to: CGPoint(x: dot.maxX - 2.1, y: dot.maxY - 2.1))
                mark.move(to: CGPoint(x: dot.maxX - 2.1, y: dot.minY + 2.1))
                mark.addLine(to: CGPoint(x: dot.minX + 2.1, y: dot.maxY - 2.1))
            }
            mark.lineWidth = 1.25
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            UIColor.white.setStroke()
            mark.stroke()
        }
    }

    private func makeInlineTagAttachment(text: String, accent: UIColor, includeFlame: Bool) -> NSTextAttachment {
        let resolved = accent.resolvedColor(with: traitCollection)
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let prefix = includeFlame ? "🔥 " : ""
        let label = (prefix + text) as NSString
        let textSize = label.size(withAttributes: [.font: font])
        let size = CGSize(width: ceil(textSize.width) + 12, height: 19)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            resolved.withAlphaComponent(0.12).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
            label.draw(
                at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
                withAttributes: [.font: font, .foregroundColor: resolved]
            )
        }
        let att = NSTextAttachment(image: image)
        att.bounds = CGRect(x: 0, y: -3.5, width: size.width, height: size.height)
        return att
    }

    private func makeAdaptiveHairline() -> UIView {
        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    private func makeInsetHairline(leading: CGFloat) -> UIView {
        let container = UIView()
        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: 0.5),
            line.topAnchor.constraint(equalTo: container.topAnchor),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: leading),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    // MARK: - Playback

    /// Queues the episode on stage at the quality and route playing now.
    private func downloadCurrentEpisode() {
        let episode = currentEpisodes.first { $0.index == episodeIndex }
        let quality = session?.qualities.first(where: \.active)?.id ?? ""
        let routeId = session?.routes.first(where: \.active)?.id ?? ""
        let target = card
        let index = episodeIndex
        Task { [weak self] in
            do {
                try await self?.store.enqueueDownload(
                    for: target, episodeIndex: index, episodeId: episode?.id ?? "", routeId: routeId, quality: quality
                )
                guard let self else { return }
                ToastPresenter.show("已加入离线下载", in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show("下载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    /// Opens the card on stage at `episodeIndex` (the core picks the route it left off on).
    private func startStream(startAt: Int? = nil) {
        if let offlineDownload {
            engine.openOffline(store.coreRepository?.offlineSession(offlineDownload), card: card, startAt: startAt)
            mount(engine.videoView, in: videoHost)
            return
        }
        let episode = currentEpisodes.first { $0.index == episodeIndex }
        engine.open(PlaybackRequest(card: card, episodeIndex: episodeIndex, episodeId: episode?.id ?? ""), startAt: startAt)
        mount(engine.videoView, in: videoHost)
    }

    private func mount(_ video: UIView, in host: UIView) {
        guard video.superview !== host else { return }
        video.removeFromSuperview()
        video.frame = host.bounds
        video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(video)
    }

    private func playEpisode(_ index: Int) {
        guard let episode = currentEpisodes.first(where: { $0.index == index }) else { return }
        episodeIndex = index
        engine.reopen({ $0.episodeIndex = index; $0.episodeId = episode.id }, keepPosition: false)
        refreshStageContent()
        rebuildPortraitTabContent()
    }

    private func playbackStateChanged(_ state: PlaybackState) {
        if let session = state.session, session.sessionId != loadedSessionId {
            sessionDidChange(session)
        }
        if state.videoSize.width > 0 && state.videoSize.height > 0 {
            updatePortraitStageHeight(for: view.bounds.size, animated: true)
        }
        if (state.isLoading || state.isBuffering) && !useGrid {
            stageSpinner.startAnimating()
        } else {
            stageSpinner.stopAnimating()
        }
        errorStack.isHidden = state.errorMessage == nil || useGrid
        errorLabel.text = state.errorMessage.map { "播放失败：\($0)" }
        let coverAlpha: CGFloat = state.isReadyForDisplay ? 0 : 1
        if singleStageArtwork.alpha != coverAlpha {
            UIView.animate(withDuration: 0.2) { self.singleStageArtwork.alpha = coverAlpha }
        }
        if !isLiveMode && !isScrubbing {
            scrubber.maximumValue = Float(totalSeconds)
            scrubber.value = Float(min(currentSeconds, totalSeconds))
            timeLabel.text = "\(MediaFormat.clock(currentSeconds))/\(MediaFormat.clock(totalSeconds))"
        }
        if lastPlayingVisual != state.isPlaying {
            lastPlayingVisual = state.isPlaying
            refreshPlayButtonVisual()
        }
        danmakuEngine.positionDidChange(state.currentSec)
        refreshSubtitleCue()
        refreshTileCovers()
    }

    private func sessionDidChange(_ session: PlaySessionData) {
        loadedSessionId = session.sessionId
        actions = session.actions
        if !session.episodes.isEmpty { episodeIndex = session.currentEpisodeIndex }
        if let active = session.routes.firstIndex(where: \.active) { selectedRouteIndex = active }
        startDanmakuIfNeeded()
        subtitleTask?.cancel()
        subtitleTrack = nil
        subtitleItem = nil
        if store.settings.subtitlesEnabled,
           let item = SubtitleLoader.preferredTrack(in: session.subtitles, bilingual: store.settings.subtitlesBilingual) {
            selectSubtitle(item)
        }
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()
        rebuildMoreMenu()
        loadCommentsIfNeeded()
    }

    private static let mockLiveChatItems: [CoreDanmakuItem] = [
        CoreDanmakuItem(timeSec: 0, text: "这波团战操作拉满了，60帧蓝光真丝滑！", color: "#FFFFFF", mode: 1, size: 25, user: "峡谷观察员", badge: "房管"),
        CoreDanmakuItem(timeSec: 0, text: "无延迟直连看着太舒服了，一点不卡顿", color: "#FFFFFF", mode: 1, size: 25, user: "清风徐来", badge: "Lv.12"),
        CoreDanmakuItem(timeSec: 0, text: "切到四宫格同时看两场解说真方便", color: "#FFFFFF", mode: 1, size: 25, user: "极客客厅", badge: ""),
        CoreDanmakuItem(timeSec: 0, text: "66666666 这波反打绝了", color: "#FFFFFF", mode: 1, size: 25, user: "夜航船", badge: "粉丝团"),
        CoreDanmakuItem(timeSec: 0, text: "原生硬解几乎不发热，音画完全同步", color: "#FFFFFF", mode: 1, size: 25, user: "声景控", badge: ""),
    ]

    private func buildLiveChatTab() {
        let items = liveChatItems.isEmpty && store.usesMockData ? Self.mockLiveChatItems : liveChatItems
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center

        let heading = UILabel()
        heading.text = "实时弹幕"
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = Theme.textPrimary

        let status = UILabel()
        status.text = store.settings.danmakuEnabled ? "已连接实时流" : "弹幕已暂停"
        status.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        status.textColor = Theme.textTertiary

        headerRow.addArrangedSubview(heading)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(status)
        detailContentStack.addArrangedSubview(headerRow)
        detailContentStack.setCustomSpacing(8, after: headerRow)

        if items.isEmpty {
            let empty = UILabel()
            empty.text = "等待直播间实时弹幕…"
            empty.font = .systemFont(ofSize: 13.5, weight: .regular)
            empty.textColor = Theme.textTertiary
            empty.textAlignment = .center
            empty.heightAnchor.constraint(equalToConstant: 96).isActive = true
            detailContentStack.addArrangedSubview(empty)
            return
        }

        let chatStack = UIStackView()
        chatStack.axis = .vertical
        chatStack.spacing = 8
        for item in items.suffix(40) {
            let row = UIView()
            row.backgroundColor = PlayerPalette.wellBg
            row.applyContinuousCorners(8)

            let label = UILabel()
            label.numberOfLines = 0
            let attr = NSMutableAttributedString()
            if !item.badge.isEmpty {
                attr.append(NSAttributedString(attachment: makeInlineTagAttachment(text: item.badge, accent: accentColor, includeFlame: false)))
                attr.append(NSAttributedString(string: " "))
            }
            if !item.user.isEmpty {
                attr.append(NSAttributedString(
                    string: "\(item.user)：",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 13.5, weight: .medium),
                        .foregroundColor: PlayerPalette.linkBlue,
                    ]
                ))
            }
            attr.append(NSAttributedString(
                string: item.text,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                    .foregroundColor: Theme.textPrimary,
                ]
            ))
            label.attributedText = attr
            label.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
                label.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -8),
                label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
                label.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12),
            ])
            chatStack.addArrangedSubview(row)
        }
        detailContentStack.addArrangedSubview(chatStack)
    }

    private func startDanmakuIfNeeded() {
        guard let session, !useGrid, store.settings.danmakuEnabled, danmakuSessionId != session.sessionId else { return }
        danmakuSessionId = session.sessionId
        if session.danmaku.isLive {
            danmakuEngine.onReceiveLiveItem = { [weak self] item in
                guard let self else { return }
                self.liveChatItems.append(item)
                if self.liveChatItems.count > 60 {
                    self.liveChatItems.removeFirst(self.liveChatItems.count - 60)
                }
                if self.activeTabIndex == 1 {
                    self.refreshPortraitTabAppearance()
                    self.rebuildPortraitTabContent()
                }
            }
        } else {
            danmakuEngine.onReceiveLiveItem = nil
        }
        danmakuEngine.start(session: session) { [weak self] in self?.engine.currentSeconds ?? 0 }
    }

    private func stopDanmaku() {
        danmakuSessionId = ""
        danmakuEngine.stop()
    }

    private func selectSubtitle(_ item: SubtitleTrackItem) {
        subtitleItem = item
        subtitleTrack = nil
        rebuildMoreMenu()
        guard let client = store.coreClient else { return }
        let sessionId = loadedSessionId
        subtitleTask?.cancel()
        subtitleTask = Task { [weak self] in
            do {
                let track = try await SubtitleLoader.load(item, client: client)
                guard let self, self.loadedSessionId == sessionId else { return }
                self.subtitleTrack = track
                self.refreshSubtitleCue()
            } catch {
                guard let self, !(error is CancellationError) else { return }
                ToastPresenter.show("字幕加载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    private func playbackEnded() {
        guard !isLiveMode, store.settings.autoplayNext else { return }
        let episodes = currentEpisodes
        if let position = episodes.firstIndex(where: { $0.index == episodeIndex }), episodes.indices.contains(position + 1) {
            let next = episodes[position + 1]
            playEpisode(next.index)
            ToastPresenter.show("自动连播：\(next.title)", in: self)
        } else if let next = session?.nextCard {
            switchToCard(next)
        }
    }

    /// Puts another card on stage: its stream, detail and comments replace the current ones. It
    /// starts where it was left off once its detail says where.
    private func switchToCard(_ next: MediaCard, keepingSeasons seasons: [SeasonItem] = []) {
        engine.close()
        stopDanmaku()
        card = next
        detail = store.coreRepository == nil ? store.repository.detail(for: next) : Self.emptyDetail(for: next, seasons: seasons)
        comments = detail.comments
        commentsLoadedFor = ""
        commentsNextCursor = ""
        commentsHasMore = false
        commentsTotalCount = 0
        commentsCanPost = nil
        commentReplyTarget = nil
        commentsError = nil
        commentsUnsupported = false
        liveChatItems.removeAll()
        isFollowed = detail.followed
        isLiked = false
        actions = nil
        isDescriptionExpanded = false
        episodeIndex = 0
        selectedRouteIndex = 0
        store.recordHistory(next)
        loadDetail(thenPlay: true)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()
    }

    /// Fetches the card's detail. With `thenPlay` the stream starts after it, at the episode and
    /// route the detail resumes (episode 0 when the fetch fails).
    private func loadDetail(thenPlay: Bool = false) {
        guard let repository = store.coreRepository else {
            if thenPlay { startStream() }
            return
        }
        if thenPlay { stageSpinner.startAnimating() }
        let target = card
        Task { [weak self] in
            let loaded = try? await repository.detail(for: target)
            guard let self, self.card == target else { return }
            if let loaded {
                self.detail = loaded
                if self.session?.routes.isEmpty ?? true, let index = loaded.routes.firstIndex(where: { $0.id == loaded.resumeRouteId }) {
                    self.selectedRouteIndex = index
                }
                if thenPlay { self.episodeIndex = max(0, loaded.resumeEpisodeIndex) }
                self.isFollowed = loaded.followed
            }
            if thenPlay { self.startStream() }
            self.refreshStageContent()
            self.refreshPortraitTabTitles()
            self.rebuildPortraitTabContent()
        }
    }

    private func loadCommentsIfNeeded() {
        guard !isLiveMode, let repository = store.coreRepository, commentsLoadedFor != card.id, !isLoadingComments else { return }
        fetchCommentsPage(repository: repository, reset: true)
        loadCommentEmotes()
    }

    private func loadMoreComments() {
        guard let repository = store.coreRepository, commentsHasMore, !isLoadingComments else { return }
        fetchCommentsPage(repository: repository, reset: false)
    }

    private func fetchCommentsPage(repository: AsyncMediaRepository, reset: Bool) {
        isLoadingComments = true
        let target = card
        let cursor = reset ? "" : commentsNextCursor
        if !reset && activeTabIndex == 1 {
            rebuildPortraitTabContent()
        }
        Task { [weak self] in
            let result: Result<PagedCommentResult, Error>
            do { result = .success(try await repository.comments(for: target, cursor: cursor)) } catch { result = .failure(error) }
            guard let self, self.card == target else { return }
            self.isLoadingComments = false
            self.commentsLoadedFor = target.id
            switch result {
            case .success(let page):
                if reset {
                    self.comments = page.items
                    self.commentsCanPost = page.canPost
                    if page.totalCount > 0 { self.commentsTotalCount = page.totalCount }
                } else {
                    let known = Set(self.comments.map(\.id))
                    self.comments.append(contentsOf: page.items.filter { !known.contains($0.id) })
                }
                self.commentsNextCursor = page.nextCursor
                self.commentsHasMore = page.hasMore && !page.nextCursor.isEmpty
                self.commentsError = nil
            case .failure(let error):
                if reset, case .server(_, let detail)? = error as? CoreClientError, detail.code == "unsupported" {
                    self.commentsUnsupported = true
                    self.rebuildPortraitTabContent()
                }
                self.commentsError = PlaybackEngine.message(for: error)
            }
            self.refreshPortraitTabTitles()
            if self.activeTabIndex == 1 { self.rebuildPortraitTabContent() }
        }
    }

    // MARK: - Live grid

    /// The live rooms next to this one, from the core's live feed.
    private func loadLiveRooms() {
        guard let repository = store.coreRepository else { return }
        let target = card
        Task { [weak self] in
            guard let channels = try? await repository.channels(for: .live),
                  let channel = channels.first(where: { $0.kind == .live })?.id ?? channels.first?.id,
                  let page = try? await repository.feed(mode: .live, channelId: channel, cursor: "", filter: [:]) else { return }
            let others = (page.snapshot.gridItems + page.snapshot.shelves.flatMap(\.items))
                .filter { $0.id != target.id }
            guard let self, !others.isEmpty else { return }
            var seen = Set<String>()
            self.liveRooms = [target] + others.filter { seen.insert($0.id).inserted }.prefix(3)
            self.activeLiveTileIndex = self.liveRooms.firstIndex(where: { $0.id == self.card.id }) ?? 0
            self.refreshStageContent()
            self.rebuildPortraitTabContent()
        }
    }

    private func tileEngine(_ index: Int) -> PlaybackEngine? {
        guard liveRooms.indices.contains(index) else { return nil }
        if engine.request?.card.id == liveRooms[index].id { return engine }
        return extraLiveEngines[index]
    }

    /// One live stream per visible tile (`keepLive` keeps them all open in the core); only the
    /// active tile has sound. Back on a single stage the extra streams close.
    private func syncLiveEngines() {
        guard store.coreRepository != nil else { return }
        guard useGrid else {
            closeExtraLiveEngines()
            engine.isMuted = false
            mount(engine.videoView, in: videoHost)
            if let playing = engine.request?.card, playing.id != card.id {
                startStream()
            }
            startDanmakuIfNeeded()
            return
        }
        stopDanmaku()
        let rooms = Array(liveRooms.prefix(liveLayout == .quad ? 4 : 3))
        let mainId = engine.request?.card.id
        for (index, room) in rooms.enumerated() {
            let tile: PlaybackEngine
            if room.id == mainId {
                extraLiveEngines.removeValue(forKey: index)?.close()
                tile = engine
            } else if let existing = extraLiveEngines[index], existing.request?.card.id == room.id {
                tile = existing
            } else {
                extraLiveEngines[index]?.close()
                let extra = PlaybackEngine(store: store)
                extra.group = self
                extra.isMuted = true
                extra.onStateChange = { [weak self] _ in self?.refreshTileCovers() }
                extra.open(PlaybackRequest(card: room, keepLive: true))
                extraLiveEngines[index] = extra
                tile = extra
            }
            tile.isMuted = index != activeLiveTileIndex
            if let host = liveTileHosts[index] { mount(tile.videoView, in: host) }
        }
        for index in extraLiveEngines.keys where index >= rooms.count {
            extraLiveEngines.removeValue(forKey: index)?.close()
        }
        refreshTileCovers()
    }

    /// A tile's cover stays until its stream shows a frame.
    private func refreshTileCovers() {
        for (index, art) in liveTileArt {
            let ready = tileEngine(index)?.state.isReadyForDisplay ?? false
            art.alpha = ready ? 0 : 1
        }
    }

    private func closeExtraLiveEngines() {
        extraLiveEngines.values.forEach { $0.close() }
        extraLiveEngines.removeAll()
    }

    private func closeAllPlayback() {
        closeExtraLiveEngines()
        engine.close()
        stopDanmaku()
        subtitleTask?.cancel()
    }

    private func scheduleAutoHideHUD() {
        hudHideTimer?.invalidate()
        guard isHUDVisible, isPlaying else { return }
        hudHideTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.setHUDVisible(false)
            }
        }
    }

    private func setHUDVisible(_ visible: Bool) {
        isHUDVisible = visible
        subtitleBottomConstraint.constant = visible ? (isFullscreen ? -82 : -44) : -12
        UIView.animate(withDuration: 0.22) {
            self.hudOverlay.alpha = visible ? 1 : 0
            self.stageContainer.layoutIfNeeded()
        }
        if visible {
            scheduleAutoHideHUD()
        } else {
            hudHideTimer?.invalidate()
        }
    }

    private func formatSpeed(_ value: Float) -> String {
        if abs(value - 1.0) < 0.01 { return "1.0x" }
        if abs(value - 2.0) < 0.01 { return "2.0x" }
        return String(format: "%.2gx", value)
    }

    private func shareCurrentMedia(from sourceView: UIView) {
        let text = "\(card.title) · \(card.author) (\(card.source.label))"
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = sourceView
        activity.popoverPresentationController?.sourceRect = sourceView.bounds
        present(activity, animated: true)
    }

    // MARK: - Actions

    @objc private func didTapBack() {
        if isFullscreen {
            exitFullscreen()
            return
        }
        closeAllPlayback()
        dismiss(animated: true)
    }

    @objc private func didTapRetry() {
        engine.retry()
    }

    @objc private func handleSettingsDidChange() {
        engine.applyVolume()
        danmakuEngine.applySettings()
        if store.settings.danmakuEnabled {
            startDanmakuIfNeeded()
        } else {
            stopDanmaku()
        }
        refreshSubtitleCue()
    }

    @objc private func handleStageSingleTap() {
        setHUDVisible(!isHUDVisible)
    }

    @objc private func handleStageDoubleTap() {
        didTapPlayPause()
    }

    @objc private func didTapPlayPause() {
        engine.togglePlayPause()
        refreshPlayButtonVisual()
        if isPlaying {
            scheduleAutoHideHUD()
        } else {
            setHUDVisible(true)
        }
    }

    @objc private func didTapNextEpisode() {
        let episodes = currentEpisodes
        guard let position = episodes.firstIndex(where: { $0.index == episodeIndex }), episodes.indices.contains(position + 1) else {
            ToastPresenter.show("已是最后一集", in: self)
            return
        }
        let next = episodes[position + 1]
        playEpisode(next.index)
        ToastPresenter.show("已切换至 \(next.title)", in: self)
    }

    @objc private func didTapDanmakuToggle() {
        store.settings.danmakuEnabled.toggle()
        refreshDanmakuAndSubtitleVisuals()
        rebuildPortraitTabContent()
        scheduleAutoHideHUD()
    }

    @objc private func didTapCycleLiveGrid() {
        let all = LiveGridLayout.allCases
        let nextIdx = ((all.firstIndex(of: liveLayout) ?? 0) + 1) % all.count
        liveLayout = all[nextIdx]
        refreshStageContent()
        rebuildPortraitTabContent()
        ToastPresenter.show("直播布局：\(liveLayout.rawValue)", in: self)
    }

    @objc private func didSelectLiveLayoutButton(_ sender: UIButton) {
        let all = LiveGridLayout.allCases
        guard all.indices.contains(sender.tag) else { return }
        liveLayout = all[sender.tag]
        refreshStageContent()
        rebuildPortraitTabContent()
    }

    @objc private func didTapLiveGridTile(_ sender: UIControl) {
        guard liveRooms.indices.contains(sender.tag) else { return }
        if sender.tag == activeLiveTileIndex {
            setHUDVisible(!isHUDVisible)
            return
        }
        activeLiveTileIndex = sender.tag
        card = liveRooms[sender.tag]
        detail = store.coreRepository == nil ? store.repository.detail(for: card) : Self.emptyDetail(for: card)
        comments = detail.comments
        commentsLoadedFor = ""
        commentsNextCursor = ""
        commentsHasMore = false
        commentsTotalCount = 0
        commentsCanPost = nil
        commentReplyTarget = nil
        commentsError = nil
        commentsUnsupported = false
        liveChatItems.removeAll()
        isFollowed = detail.followed
        actions = tileEngine(sender.tag)?.state.session?.actions
        isDescriptionExpanded = false
        loadDetail()
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()
        if !isHUDVisible {
            setHUDVisible(true)
        }
        ToastPresenter.show("主声道已切换：\(card.author) (\(card.categoryTag))", in: self)
    }

    @objc private func didTapPiP() {
        guard !useGrid, engine.togglePictureInPicture() else {
            ToastPresenter.show(useGrid ? "多屏直播时不支持画中画" : "当前设备或视频暂不支持画中画", in: self)
            return
        }
    }

    @objc private func didTapSpeedCycle() {
        let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
        let idx = speeds.firstIndex(where: { abs($0 - playbackSpeed) < 0.05 }) ?? 2
        playbackSpeed = speeds[(idx + 1) % speeds.count]
        engine.setRate(playbackSpeed)
        store.settings.defaultSpeed = playbackSpeed
        refreshControlLabels()
        ToastPresenter.show("播放倍速：\(formatSpeed(playbackSpeed))", in: self)
        scheduleAutoHideHUD()
    }

    @objc private func didTapQualitySheet() {
        presentPickerSheet(initialSegment: 0)
    }

    @objc private func didTapEpisodesSheet() {
        presentPickerSheet(initialSegment: 1)
    }

    private func presentPickerSheet(initialSegment: Int) {
        let qualities = session?.qualities ?? []
        let audioQualities = session?.audioQualities ?? []
        let routes = routeOptions
        let sheetVC = LongPlayerPickerSheetController(
            initialSegment: initialSegment,
            qualities: qualities.isEmpty ? [selectedQualityLabel] : qualities.map(\.label),
            selectedQuality: selectedQualityLabel,
            audioQualities: audioQualities.map(\.label),
            selectedAudioQuality: audioQualities.first(where: \.active)?.label ?? "",
            routes: routes,
            selectedRouteIndex: selectedRouteIndex,
            episodes: currentEpisodes,
            selectedEpisodeIndex: episodeIndex,
            accent: accentColor,
            interfaceStyle: store.settings.appearance.resolvedInterfaceStyle,
            onSelectQuality: { [weak self] index in
                guard let self, qualities.indices.contains(index), !qualities[index].active else { return }
                let quality = qualities[index]
                self.engine.reopen({ $0.quality = quality.id }, keepPosition: true)
                ToastPresenter.show("画质切换为 \(quality.label)", in: self)
            },
            onSelectAudioQuality: { [weak self] index in
                guard let self, audioQualities.indices.contains(index), !audioQualities[index].active else { return }
                let quality = audioQualities[index]
                self.engine.reopen({ $0.audioQuality = quality.id }, keepPosition: true)
                ToastPresenter.show("音质切换为 \(quality.label)", in: self)
            },
            onSelectRoute: { [weak self] rIdx in
                guard let self, routes.indices.contains(rIdx), rIdx != self.selectedRouteIndex else { return }
                self.selectedRouteIndex = rIdx
                self.engine.reopen({ $0.routeId = routes[rIdx].id; $0.episodeId = "" }, keepPosition: true)
                self.refreshStageContent()
                self.rebuildPortraitTabContent()
                ToastPresenter.show("已切换线路：\(routes[rIdx].name)", in: self)
            },
            onSelectEpisode: { [weak self] epIdx in
                self?.playEpisode(epIdx)
            }
        )
        if let sheet = sheetVC.sheetPresentationController {
            let pickerDetent = UISheetPresentationController.Detent.custom(identifier: .init("longPlayerPicker")) { context in
                context.maximumDetentValue * 0.65
            }
            sheet.detents = [pickerDetent, .large()]
            sheet.selectedDetentIdentifier = pickerDetent.identifier
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 16
        }
        present(sheetVC, animated: true)
    }

    @objc private func scrubberBegin() {
        isScrubbing = true
        hudHideTimer?.invalidate()
    }

    @objc private func scrubberChanged() {
        let sec = Int(scrubber.value)
        timeLabel.text = "\(MediaFormat.clock(sec))/\(MediaFormat.clock(totalSeconds))"
    }

    @objc private func scrubberEnd() {
        isScrubbing = false
        engine.seek(to: Double(scrubber.value))
        refreshDanmakuAndSubtitleVisuals()
        scheduleAutoHideHUD()
    }

    @objc private func didTapPortraitTab(_ sender: UIButton) {
        activeTabIndex = sender.tag
        refreshPortraitTabAppearance()
        tabBarContainer.layoutIfNeeded()
        updateTabUnderline(animated: true)
        rebuildPortraitTabContent()
        detailScrollView.setContentOffset(CGPoint(x: 0, y: -detailScrollView.contentInset.top), animated: false)
    }

    @objc private func didTapToggleCommentSort() {
        commentSortNewest.toggle()
        rebuildPortraitTabContent()
    }

    @objc private func didTapChapterChip(_ sender: UIButton) {
        let chapters = displayedChapters
        guard chapters.indices.contains(sender.tag) else { return }
        let ch = chapters[sender.tag]
        engine.seek(to: Double(ch.startSec))
        rebuildPortraitTabContent()
        ToastPresenter.show("已跳转至 \(MediaFormat.clock(ch.startSec)) · \(ch.title)", in: self)
    }

    @objc private func didTapInlineRoute(_ sender: UIButton) {
        let playable = routeOptions.filter { $0.id != "season" }
        guard playable.indices.contains(sender.tag), sender.tag != selectedRouteIndex else { return }
        selectedRouteIndex = sender.tag
        let route = playable[sender.tag]
        engine.reopen({ $0.routeId = route.id; $0.episodeId = "" }, keepPosition: true)
        refreshStageContent()
        rebuildPortraitTabContent()
        ToastPresenter.show("已切换线路：\(route.name)", in: self)
    }

    @objc private func didTapSubtitleToggleAction() {
        store.settings.subtitlesEnabled.toggle()
        refreshDanmakuAndSubtitleVisuals()
        rebuildMoreMenu()
        rebuildPortraitTabContent()
        ToastPresenter.show(store.settings.subtitlesEnabled ? "已开启字幕" : "已关闭字幕", in: self)
    }

    @objc private func didTapLoadMoreComments() {
        loadMoreComments()
    }

    @objc private func didTapCollectionBar() {
        guard let season = seasonRoute else { return }
        if let seasonIdx = routeOptions.firstIndex(where: { $0.id == "season" }), seasonIdx != selectedRouteIndex {
            selectedRouteIndex = seasonIdx
            engine.reopen({ $0.routeId = "season"; $0.episodeId = card.id }, keepPosition: true)
        }
        let currentIdx = season.episodes.firstIndex { $0.id == card.id } ?? episodeIndex
        let sheetVC = LongPlayerPickerSheetController(
            initialSegment: 1,
            qualities: (session?.qualities ?? []).isEmpty ? [selectedQualityLabel] : (session?.qualities ?? []).map(\.label),
            selectedQuality: selectedQualityLabel,
            audioQualities: (session?.audioQualities ?? []).map(\.label),
            selectedAudioQuality: session?.audioQualities.first(where: \.active)?.label ?? "",
            routes: routeOptions,
            selectedRouteIndex: selectedRouteIndex,
            episodes: season.episodes,
            selectedEpisodeIndex: currentIdx,
            accent: accentColor,
            interfaceStyle: store.settings.appearance.resolvedInterfaceStyle,
            onSelectQuality: { [weak self] index in
                guard let self, let qualities = self.session?.qualities, qualities.indices.contains(index), !qualities[index].active else { return }
                let quality = qualities[index]
                self.engine.reopen({ $0.quality = quality.id }, keepPosition: true)
                ToastPresenter.show("画质切换为 \(quality.label)", in: self)
            },
            onSelectAudioQuality: { [weak self] index in
                guard let self, let audioQualities = self.session?.audioQualities, audioQualities.indices.contains(index), !audioQualities[index].active else { return }
                let quality = audioQualities[index]
                self.engine.reopen({ $0.audioQuality = quality.id }, keepPosition: true)
                ToastPresenter.show("音质切换为 \(quality.label)", in: self)
            },
            onSelectRoute: { [weak self] rIdx in
                guard let self, self.routeOptions.indices.contains(rIdx), rIdx != self.selectedRouteIndex else { return }
                let route = self.routeOptions[rIdx]
                self.selectedRouteIndex = rIdx
                self.engine.reopen({ $0.routeId = route.id; $0.episodeId = "" }, keepPosition: true)
                self.refreshStageContent()
                self.rebuildPortraitTabContent()
                ToastPresenter.show("已切换线路：\(route.name)", in: self)
            },
            onSelectEpisode: { [weak self] epIdx in
                guard let self, let ep = season.episodes.first(where: { $0.index == epIdx }) else { return }
                self.episodeIndex = epIdx
                self.engine.reopen({ $0.routeId = "season"; $0.episodeIndex = epIdx; $0.episodeId = ep.id }, keepPosition: false)
                self.refreshStageContent()
                self.rebuildPortraitTabContent()
            }
        )
        if let sheet = sheetVC.sheetPresentationController {
            let pickerDetent = UISheetPresentationController.Detent.custom(identifier: .init("longPlayerPicker")) { context in
                context.maximumDetentValue * 0.65
            }
            sheet.detents = [pickerDetent, .large()]
            sheet.selectedDetentIdentifier = pickerDetent.identifier
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 16
        }
        present(sheetVC, animated: true)
    }

    @objc private func didTapCreatorRow() {
        if supportsCreatorProfile {
            router.openCreator(authorId: card.authorId, name: card.author, source: card.source, from: self)
        } else {
            didTapToggleDescription()
        }
    }

    @objc private func didTapFollowAuthor() {
        perform(.follow, fallback: { [unowned self] in isFollowed.toggle(); return isFollowed })
    }

    /// Sends `action` to the core and toasts the result. Without a core `fallback` flips the local
    /// state and returns it; with one, an action the site does not offer says so instead of pretending.
    private func perform(_ action: PlayAction, fallback: (() -> Bool)? = nil) {
        guard let client = store.coreClient else {
            guard let fallback else { return }
            let on = fallback()
            rebuildPortraitTabContent()
            ToastPresenter.show(action.toast(on: on), in: self)
            return
        }
        guard let actions, action.isOffered(by: actions, source: card.source) else {
            ToastPresenter.show(actions == nil ? "视频还在加载，稍后再试" : "这个内容暂不支持该操作", in: self)
            return
        }
        let on = action.on(from: actions)
        let target = card
        Task { [weak self] in
            do {
                let updated = try await PlaybackEngine.interact(action, on: on, card: target, client: client)
                guard let self, self.card == target else { return }
                self.actions = updated
                self.rebuildPortraitTabContent()
                ToastPresenter.show(action.toast(on: on), in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: target.source), in: self)
            }
        }
    }

    @objc private func didTapToggleDescription() {
        isDescriptionExpanded.toggle()
        rebuildPortraitTabContent()
    }

    @objc private func didTapLikeAction() {
        perform(.like, fallback: { [unowned self] in isLiked.toggle(); return isLiked })
    }

    @objc private func didTapCoinAction() {
        perform(.coin)
    }

    @objc private func didTapTripleAction() {
        perform(.triple)
    }

    @objc private func didTapCollectAction() {
        guard actions?.canCollect == true else {
            // The site has no collection: the app's own library keeps it.
            let now = store.toggleCollection(card)
            rebuildPortraitTabContent()
            ToastPresenter.show(now ? "已加入收藏" : "已移出收藏", in: self)
            return
        }
        perform(.collect)
    }

    @objc private func didTapShareAction(_ sender: UIView) {
        shareCurrentMedia(from: sender)
    }

    @objc private func didTapInlineEpisode(_ sender: UIButton) {
        playEpisode(sender.tag)
    }

    @objc private func didTapRelatedCard(_ sender: UIControl) {
        guard detail.related.indices.contains(sender.tag) else { return }
        switchToCard(detail.related[sender.tag])
    }

    /// The season on stage: the one whose series id is the card's, else the one the detail marks.
    private var activeSeasonIndex: Int {
        detail.seasons.firstIndex { $0.seriesId == card.id } ?? detail.activeSeasonIndex
    }

    private func makeSeasonStrip() -> UIView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])

        let active = activeSeasonIndex
        for (idx, season) in detail.seasons.enumerated() {
            let selected = idx == active
            var cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.14) : PlayerPalette.wellBg
            cfg.baseForegroundColor = season.isUpcoming
                ? Theme.textTertiary
                : (selected ? accentColor : Theme.textPrimary)
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
            cfg.attributedTitle = AttributedString(
                season.label,
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: selected ? .bold : .medium)])
            )
            let btn = UIButton(type: .system)
            btn.configuration = cfg
            btn.tag = idx
            btn.addTarget(self, action: #selector(didTapSeason(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }
        return scroll
    }

    @objc private func didTapSeason(_ sender: UIButton) {
        guard detail.seasons.indices.contains(sender.tag), sender.tag != activeSeasonIndex else { return }
        let season = detail.seasons[sender.tag]
        guard !season.isUpcoming else {
            ToastPresenter.show("「\(season.label)」暂未上线", in: self)
            return
        }
        switchToCard(detail.card(for: season), keepingSeasons: detail.seasons)
    }

    @objc private func handleLibraryDidChange() {
        if activeTabIndex == 0 {
            rebuildPortraitTabContent()
        }
    }
}

extension LongPlayerViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === detailScrollView, activeTabIndex == 1, commentsHasMore, !isLoadingComments else { return }
        let remaining = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.height
        if remaining < 240 {
            loadMoreComments()
        }
    }
}

extension LongPlayerViewController: UITextFieldDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        refreshInlineSendButton()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        textField.inputView = nil
        refreshCommentEmoteButton()
        refreshInlineSendButton()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        postInlineComment()
        return false
    }
}

enum PlayerPalette {
    static let panelBg = Theme.dynamic(light: .white, dark: UIColor(hex: 0x0B0C10))
    static let wellBg = Theme.dynamic(light: UIColor(hex: 0xF5F6F8), dark: UIColor(hex: 0x181A20))
    static let inputBg = Theme.dynamic(light: UIColor(hex: 0xF1F2F3), dark: UIColor(hex: 0x181A20))
    static let actionIconIdle = Theme.dynamic(light: UIColor(hex: 0x61666D), dark: UIColor(white: 1.0, alpha: 0.72))
    static let actionCaptionIdle = Theme.dynamic(light: UIColor(hex: 0x61666D), dark: UIColor(white: 1.0, alpha: 0.56))
    static let linkBlue = Theme.dynamic(light: UIColor(hex: 0x1877C9), dark: UIColor(hex: 0x5CA9F8))
    static let warmBadgeBg = Theme.dynamic(light: UIColor(hex: 0xFF6633, alpha: 0.12), dark: UIColor(hex: 0xFF7A45, alpha: 0.18))
    static let warmBadgeInk = Theme.dynamic(light: UIColor(hex: 0xE65A2B), dark: UIColor(hex: 0xFF8C5A))
}

@MainActor
private final class PlayerPaddedBadgeLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 3
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 8, height: size.height + 3)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.insetBy(dx: 4, dy: 0))
    }
}

// MARK: - Quality / Route / Episode Picker Sheet

@MainActor
private final class LongPlayerPickerSheetController: UIViewController {
    private let headerTitleLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let headerHairline = UIView()
    private let segmented = UISegmentedControl(items: ["画质与线路", "选集"])
    private let scrollView = UIScrollView()
    private let stack = UIStackView()

    private let qualities: [String]
    private var selectedQuality: String
    private let audioQualities: [String]
    private let selectedAudioQuality: String
    private let routes: [MediaRoute]
    private var selectedRouteIndex: Int
    private let episodes: [EpisodeItem]
    private var selectedEpisodeIndex: Int
    private let accent: UIColor
    private let interfaceStyle: UIUserInterfaceStyle

    private let onSelectQuality: (Int) -> Void
    private let onSelectAudioQuality: (Int) -> Void
    private let onSelectRoute: (Int) -> Void
    private let onSelectEpisode: (Int) -> Void

    init(
        initialSegment: Int,
        qualities: [String],
        selectedQuality: String,
        audioQualities: [String],
        selectedAudioQuality: String,
        routes: [MediaRoute],
        selectedRouteIndex: Int,
        episodes: [EpisodeItem],
        selectedEpisodeIndex: Int,
        accent: UIColor,
        interfaceStyle: UIUserInterfaceStyle = .unspecified,
        onSelectQuality: @escaping (Int) -> Void,
        onSelectAudioQuality: @escaping (Int) -> Void,
        onSelectRoute: @escaping (Int) -> Void,
        onSelectEpisode: @escaping (Int) -> Void
    ) {
        self.qualities = qualities
        self.selectedQuality = selectedQuality
        self.audioQualities = audioQualities
        self.selectedAudioQuality = selectedAudioQuality
        self.onSelectAudioQuality = onSelectAudioQuality
        self.routes = routes
        self.selectedRouteIndex = selectedRouteIndex
        self.episodes = episodes
        self.selectedEpisodeIndex = selectedEpisodeIndex
        self.accent = accent
        self.interfaceStyle = interfaceStyle
        self.onSelectQuality = onSelectQuality
        self.onSelectRoute = onSelectRoute
        self.onSelectEpisode = onSelectEpisode
        super.init(nibName: nil, bundle: nil)
        segmented.selectedSegmentIndex = episodes.count > 1 ? initialSegment : 0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = interfaceStyle
        view.backgroundColor = Theme.canvas

        headerTitleLabel.text = episodes.count > 1 && segmented.selectedSegmentIndex == 1 ? "选集 · 共 \(episodes.count) 集" : "播放设置"
        headerTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        headerTitleLabel.textColor = Theme.textPrimary
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerTitleLabel)

        closeButton.setImage(
            UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)),
            for: .normal
        )
        closeButton.tintColor = Theme.textSecondary
        closeButton.backgroundColor = Theme.surfaceElevated
        closeButton.layer.cornerRadius = 14
        closeButton.clipsToBounds = true
        closeButton.accessibilityLabel = "关闭"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addTarget(self, action: #selector(didTapClose), for: .touchUpInside)
        view.addSubview(closeButton)

        headerHairline.backgroundColor = Theme.hairline
        headerHairline.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerHairline)

        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.isHidden = episodes.count <= 1
        segmented.addTarget(self, action: #selector(didChangeSegment), for: .valueChanged)
        view.addSubview(segmented)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let px = 1.0 / max(traitCollection.displayScale, 2.0)
        NSLayoutConstraint.activate([
            headerTitleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            headerTitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            headerTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            closeButton.centerYAnchor.constraint(equalTo: headerTitleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),

            headerHairline.topAnchor.constraint(equalTo: headerTitleLabel.bottomAnchor, constant: 12),
            headerHairline.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerHairline.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerHairline.heightAnchor.constraint(equalToConstant: px),

            segmented.topAnchor.constraint(equalTo: headerHairline.bottomAnchor, constant: 12),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),

            scrollView.topAnchor.constraint(equalTo: segmented.isHidden ? headerHairline.bottomAnchor : segmented.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
        ])

        rebuild()
    }

    @objc private func didTapClose() {
        dismiss(animated: true)
    }

    private func rebuild() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if segmented.selectedSegmentIndex == 0 {
            let qTitle = UILabel()
            qTitle.text = "清晰度"
            qTitle.font = .systemFont(ofSize: 14, weight: .semibold)
            qTitle.textColor = Theme.textSecondary
            stack.addArrangedSubview(qTitle)

            for (idx, q) in qualities.enumerated() {
                let active = q == selectedQuality
                let btn = makeOptionRow(title: q, subtitle: active ? "当前选择" : "", active: active)
                btn.tag = idx
                btn.addTarget(self, action: #selector(didPickQuality(_:)), for: .touchUpInside)
                stack.addArrangedSubview(btn)
            }

            if audioQualities.count > 1 {
                let aTitle = UILabel()
                aTitle.text = "音质"
                aTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                aTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(aTitle)

                for (idx, label) in audioQualities.enumerated() {
                    let active = label == selectedAudioQuality
                    let btn = makeOptionRow(title: label, subtitle: active ? "当前选择" : "", active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickAudioQuality(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }

            if routes.count > 1 {
                let rTitle = UILabel()
                rTitle.text = "播放线路"
                rTitle.font = .systemFont(ofSize: 14, weight: .semibold)
                rTitle.textColor = Theme.textSecondary
                stack.addArrangedSubview(rTitle)

                for (idx, route) in routes.enumerated() {
                    let active = idx == selectedRouteIndex
                    let btn = makeOptionRow(title: route.name, subtitle: route.qualityHint, active: active)
                    btn.tag = idx
                    btn.addTarget(self, action: #selector(didPickRoute(_:)), for: .touchUpInside)
                    stack.addArrangedSubview(btn)
                }
            }
        } else {
            let cols = 5
            let rows = Int(ceil(Double(episodes.count) / Double(cols)))
            for r in 0..<rows {
                let row = UIStackView()
                row.axis = .horizontal
                row.distribution = .fillEqually
                row.spacing = 8
                for c in 0..<cols {
                    let idx = r * cols + c
                    if idx < episodes.count {
                        let ep = episodes[idx]
                        let active = ep.index == selectedEpisodeIndex
                        let btn = UIButton(type: .system)
                        var cfg = UIButton.Configuration.filled()
                        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.18) : Theme.surfaceElevated
                        cfg.baseForegroundColor = active ? accent : Theme.textPrimary
                        cfg.cornerStyle = .fixed
                        cfg.background.cornerRadius = 10
                        cfg.attributedTitle = AttributedString(
                            "\(ep.index + 1)",
                            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 14, weight: .semibold)])
                        )
                        btn.configuration = cfg
                        btn.tag = ep.index
                        btn.heightAnchor.constraint(equalToConstant: 44).isActive = true
                        btn.addTarget(self, action: #selector(didPickEpisode(_:)), for: .touchUpInside)
                        row.addArrangedSubview(btn)
                    } else {
                        row.addArrangedSubview(UIView())
                    }
                }
                stack.addArrangedSubview(row)
            }
        }
    }

    private func makeOptionRow(title: String, subtitle: String, active: Bool) -> UIButton {
        let btn = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.16) : Theme.surfaceElevated
        cfg.baseForegroundColor = active ? accent : Theme.textPrimary
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = 12
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        let full = subtitle.isEmpty ? title : "\(title)  ·  \(subtitle)"
        cfg.attributedTitle = AttributedString(
            full,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: active ? .semibold : .medium)])
        )
        btn.configuration = cfg
        btn.contentHorizontalAlignment = .leading
        btn.heightAnchor.constraint(equalToConstant: 48).isActive = true
        return btn
    }

    @objc private func didChangeSegment() {
        headerTitleLabel.text = segmented.selectedSegmentIndex == 1 ? "选集 · 共 \(episodes.count) 集" : "播放设置"
        rebuild()
    }

    @objc private func didPickQuality(_ sender: UIButton) {
        guard qualities.indices.contains(sender.tag) else { return }
        selectedQuality = qualities[sender.tag]
        onSelectQuality(sender.tag)
        dismiss(animated: true)
    }

    @objc private func didPickAudioQuality(_ sender: UIButton) {
        guard audioQualities.indices.contains(sender.tag) else { return }
        onSelectAudioQuality(sender.tag)
        dismiss(animated: true)
    }

    @objc private func didPickRoute(_ sender: UIButton) {
        guard routes.indices.contains(sender.tag) else { return }
        selectedRouteIndex = sender.tag
        onSelectRoute(selectedRouteIndex)
        dismiss(animated: true)
    }

    @objc private func didPickEpisode(_ sender: UIButton) {
        selectedEpisodeIndex = sender.tag
        onSelectEpisode(sender.tag)
        dismiss(animated: true)
    }
}

@MainActor
private final class LongPlayerPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

@MainActor
final class PlayerPressControl: UIControl {
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.alpha = self.isHighlighted ? 0.58 : 1.0
            }
        }
    }
}

/// Official Bilibili-style hairline scrubber that renders a crisp 3pt track + 12pt thumb
/// consistently across all iOS versions without UISlider track-image quirks.
@MainActor
final class LongPlayerScrubberView: UIControl {
    var minimumValue: Float = 0 { didSet { setNeedsLayout() } }
    var maximumValue: Float = 1 { didSet { setNeedsLayout() } }
    var value: Float = 0 {
        didSet {
            let clamped = max(minimumValue, min(maximumValue, value))
            if clamped != value { value = clamped; return }
            setNeedsLayout()
        }
    }
    var minimumTrackTintColor: UIColor = UIColor(hex: 0xFB7299) {
        didSet { fillTrack.backgroundColor = minimumTrackTintColor }
    }
    var maximumTrackTintColor: UIColor = UIColor(white: 1.0, alpha: 0.42) {
        didSet { baseTrack.backgroundColor = maximumTrackTintColor }
    }

    private let baseTrack = UIView()
    private let fillTrack = UIView()
    private let thumbView = UIView()
    private var isDraggingThumb = false

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 32)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isExclusiveTouch = true

        baseTrack.backgroundColor = maximumTrackTintColor
        baseTrack.layer.cornerRadius = 1.5
        baseTrack.isUserInteractionEnabled = false
        addSubview(baseTrack)

        fillTrack.backgroundColor = minimumTrackTintColor
        fillTrack.layer.cornerRadius = 1.5
        fillTrack.isUserInteractionEnabled = false
        addSubview(fillTrack)

        thumbView.backgroundColor = .white
        thumbView.isUserInteractionEnabled = false
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOpacity = 0.45
        thumbView.layer.shadowRadius = 2.5
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(thumbView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let thumbD: CGFloat = isDraggingThumb ? 14 : 11
        let trackH: CGFloat = isDraggingThumb ? 3.5 : 2.8
        let inset = thumbD * 0.5
        let usableW = max(0, bounds.width - thumbD)
        let span = max(0.0001, maximumValue - minimumValue)
        let fraction = CGFloat(max(0, min(1, (value - minimumValue) / span)))
        let midY = bounds.midY

        baseTrack.frame = CGRect(x: inset, y: midY - trackH * 0.5, width: usableW, height: trackH)
        baseTrack.layer.cornerRadius = trackH * 0.5

        let fillW = usableW * fraction
        fillTrack.frame = CGRect(x: inset, y: midY - trackH * 0.5, width: fillW, height: trackH)
        fillTrack.layer.cornerRadius = trackH * 0.5

        thumbView.frame = CGRect(x: inset + fillW - thumbD * 0.5, y: midY - thumbD * 0.5, width: thumbD, height: thumbD)
        thumbView.layer.cornerRadius = thumbD * 0.5
    }

    private func updateValue(for touch: UITouch) {
        let x = touch.location(in: self).x
        let inset: CGFloat = 6
        let usableW = max(1, bounds.width - inset * 2)
        let fraction = Float(max(0, min(1, (x - inset) / usableW)))
        value = minimumValue + (maximumValue - minimumValue) * fraction
        sendActions(for: .valueChanged)
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isDraggingThumb = true
        setNeedsLayout()
        sendActions(for: .touchDown)
        updateValue(for: touch)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        updateValue(for: touch)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let touch { updateValue(for: touch) }
        isDraggingThumb = false
        setNeedsLayout()
        sendActions(for: .touchUpInside)
    }

    override func cancelTracking(with event: UIEvent?) {
        isDraggingThumb = false
        setNeedsLayout()
        sendActions(for: .touchCancel)
    }
}
