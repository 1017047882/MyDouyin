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
    private var isLoadingComments = false
    private var commentsError: String?
    /// The core answered `unsupported` for this card's comments (plugins such as 懂片帝, TVBox, live).
    private var commentsUnsupported = false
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
    private let topScrim = CAGradientLayer()
    private let bottomScrim = CAGradientLayer()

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
    private let playPauseButton = UIButton(type: .system)
    private let nextEpisodeButton = UIButton(type: .system)
    private let scrubber = UISlider()
    private let timeLabel = UILabel()
    private let danmakuToggleButton = UIButton(type: .system)
    private let qualityButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let episodesSheetButton = UIButton(type: .system)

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
    private var tabUnderlineLeading: NSLayoutConstraint!
    private var tabUnderlineWidth: NSLayoutConstraint!

    private let detailScrollView = UIScrollView()
    private let detailContentStack = UIStackView()

    private nonisolated(unsafe) var hudHideTimer: Timer?

    private var accentColor: UIColor { Theme.accent(for: card.source) }
    private var isLiveMode: Bool { card.isLive || card.source == .live }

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

    init(card: MediaCard, episodeIndex: Int?, multiLive: Bool, store: AppStore, router: AppRouting, offlineDownload: CoreDownloadItem? = nil) {
        self.card = card
        self.episodeIndex = max(0, episodeIndex ?? 0)
        self.startsAtResume = episodeIndex == nil && offlineDownload == nil
        self.store = store
        self.router = router
        self.offlineDownload = offlineDownload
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
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black

        setupStage()
        setupPortraitDetailPanel()
        applyOrientationLayout(for: view.bounds.size)
        refreshStageContent()
        updatePortraitStageHeight(for: view.bounds.size, animated: true)
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()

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
        topScrim.frame = CGRect(x: 0, y: 0, width: hudOverlay.bounds.width, height: 84)
        bottomScrim.frame = CGRect(x: 0, y: max(0, hudOverlay.bounds.height - 108), width: hudOverlay.bounds.width, height: 108)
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

        topScrim.colors = [UIColor(white: 0, alpha: 0.78).cgColor, UIColor.clear.cgColor]
        hudOverlay.layer.addSublayer(topScrim)

        bottomScrim.colors = [UIColor.clear.cgColor, UIColor(white: 0, alpha: 0.86).cgColor]
        hudOverlay.layer.addSublayer(bottomScrim)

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

            danmakuLayerView.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 42),
            danmakuLayerView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            danmakuLayerView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            danmakuLayerView.heightAnchor.constraint(equalTo: stageContainer.heightAnchor, multiplier: 0.45),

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
        topBar.spacing = 8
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
            topBar.leadingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            topBar.trailingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            topBar.heightAnchor.constraint(equalToConstant: 42),
        ])
    }

    private func setupHUDBottomBar() {
        bottomBar.axis = .vertical
        bottomBar.spacing = 4
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        hudOverlay.addSubview(bottomBar)

        // Row 1: Scrubber + tabular clock
        scrubRow.axis = .horizontal
        scrubRow.alignment = .center
        scrubRow.spacing = 8

        scrubber.minimumTrackTintColor = accentColor
        scrubber.maximumTrackTintColor = UIColor(white: 1.0, alpha: 0.28)
        scrubber.setThumbImage(makeScrubberThumb(diameter: 12), for: .normal)
        scrubber.addTarget(self, action: #selector(scrubberBegin), for: .touchDown)
        scrubber.addTarget(self, action: #selector(scrubberChanged), for: .valueChanged)
        scrubber.addTarget(self, action: #selector(scrubberEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        timeLabel.font = Theme.Font.tabularMeta(size: 11, weight: .semibold)
        timeLabel.textColor = UIColor(white: 1.0, alpha: 0.90)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        scrubRow.addArrangedSubview(scrubber)
        scrubRow.addArrangedSubview(timeLabel)

        // Row 2: Controls
        let controlsRow = UIStackView()
        controlsRow.axis = .horizontal
        controlsRow.alignment = .center
        controlsRow.spacing = 4

        configurePlainHUDIcon(playPauseButton, systemName: "pause.fill", size: 17)
        playPauseButton.addTarget(self, action: #selector(didTapPlayPause), for: .touchUpInside)

        configurePlainHUDIcon(nextEpisodeButton, systemName: "forward.end.fill", size: 15)
        nextEpisodeButton.addTarget(self, action: #selector(didTapNextEpisode), for: .touchUpInside)

        configureHUDTextButton(danmakuToggleButton, title: "弹幕")
        danmakuToggleButton.addTarget(self, action: #selector(didTapDanmakuToggle), for: .touchUpInside)

        configureHUDTextButton(qualityButton, title: selectedQualityLabel)
        qualityButton.addTarget(self, action: #selector(didTapQualitySheet), for: .touchUpInside)

        configureHUDTextButton(speedButton, title: formatSpeed(playbackSpeed))
        speedButton.addTarget(self, action: #selector(didTapSpeedCycle), for: .touchUpInside)

        configureHUDTextButton(episodesSheetButton, title: "选集")
        episodesSheetButton.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

        configurePlainHUDIcon(fullscreenButton, systemName: "arrow.up.left.and.arrow.down.right", size: 15)
        fullscreenButton.accessibilityLabel = "全屏"
        fullscreenButton.addTarget(self, action: #selector(didTapFullscreen), for: .touchUpInside)

        controlsRow.addArrangedSubview(playPauseButton)
        controlsRow.addArrangedSubview(nextEpisodeButton)
        controlsRow.addArrangedSubview(UIView())
        controlsRow.addArrangedSubview(danmakuToggleButton)
        controlsRow.addArrangedSubview(qualityButton)
        controlsRow.addArrangedSubview(speedButton)
        controlsRow.addArrangedSubview(episodesSheetButton)
        controlsRow.addArrangedSubview(fullscreenButton)

        bottomBar.addArrangedSubview(scrubRow)
        bottomBar.addArrangedSubview(controlsRow)

        NSLayoutConstraint.activate([
            bottomBar.leadingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            bottomBar.trailingAnchor.constraint(equalTo: hudOverlay.safeAreaLayoutGuide.trailingAnchor, constant: -10),
            bottomBar.bottomAnchor.constraint(equalTo: hudOverlay.bottomAnchor, constant: -2),
        ])
    }

    private func configurePlainHUDIcon(_ button: UIButton, systemName: String, size: CGFloat) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: systemName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        )
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    private func configureHUDTextButton(_ button: UIButton, title: String) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        config.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        button.configuration = config
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    }

    private func makeScrubberThumb(diameter: CGFloat) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: diameter, height: diameter))
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        }
    }

    // MARK: - Portrait Detail Panel

    private var commentCountDisplay: String {
        if let count = actions?.commentCount, count > 0 { return MediaFormat.compactCount(count) }
        return card.commentCountText.isEmpty ? "\(comments.count)" : card.commentCountText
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
        portraitDetailContainer.backgroundColor = UIColor(hex: 0x0B0C10)
        portraitDetailContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(portraitDetailContainer)

        tabBarContainer.backgroundColor = UIColor(hex: 0x0B0C10)
        tabBarContainer.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(tabBarContainer)

        let tabTitles = ["简介", "评论 \(commentCountDisplay)"]
        tabButtonsStack.axis = .horizontal
        tabButtonsStack.distribution = .fillEqually
        tabButtonsStack.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabButtonsStack)

        for (idx, title) in tabTitles.enumerated() {
            let btn = UIButton(type: .system)
            btn.tag = idx
            btn.setTitle(title, for: .normal)
            btn.titleLabel?.font = .systemFont(ofSize: 14, weight: idx == 0 ? .semibold : .medium)
            btn.setTitleColor(idx == 0 ? .white : UIColor(white: 1.0, alpha: 0.52), for: .normal)
            btn.addTarget(self, action: #selector(didTapPortraitTab(_:)), for: .touchUpInside)
            tabButtons.append(btn)
            tabButtonsStack.addArrangedSubview(btn)
        }

        let hairline = UIView()
        hairline.backgroundColor = UIColor(white: 1.0, alpha: 0.08)
        hairline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(hairline)

        tabUnderline.backgroundColor = accentColor
        tabUnderline.applyContinuousCorners(1.25)
        tabUnderline.translatesAutoresizingMaskIntoConstraints = false
        tabBarContainer.addSubview(tabUnderline)

        tabUnderlineLeading = tabUnderline.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor, constant: 24)
        tabUnderlineWidth = tabUnderline.widthAnchor.constraint(equalToConstant: 32)

        detailScrollView.showsVerticalScrollIndicator = false
        detailScrollView.alwaysBounceVertical = true
        detailScrollView.contentInset = UIEdgeInsets(top: 14, left: 0, bottom: 36, right: 0)
        detailScrollView.translatesAutoresizingMaskIntoConstraints = false
        portraitDetailContainer.addSubview(detailScrollView)

        detailContentStack.axis = .vertical
        detailContentStack.spacing = 14
        detailContentStack.translatesAutoresizingMaskIntoConstraints = false
        detailScrollView.addSubview(detailContentStack)

        NSLayoutConstraint.activate([
            portraitDetailContainer.topAnchor.constraint(equalTo: stageContainer.bottomAnchor),
            portraitDetailContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            portraitDetailContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            portraitDetailContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            tabBarContainer.topAnchor.constraint(equalTo: portraitDetailContainer.topAnchor),
            tabBarContainer.leadingAnchor.constraint(equalTo: portraitDetailContainer.leadingAnchor),
            tabBarContainer.trailingAnchor.constraint(equalTo: portraitDetailContainer.trailingAnchor),
            tabBarContainer.heightAnchor.constraint(equalToConstant: 42),

            tabButtonsStack.topAnchor.constraint(equalTo: tabBarContainer.topAnchor),
            tabButtonsStack.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor),
            tabButtonsStack.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor),
            tabButtonsStack.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),

            hairline.leadingAnchor.constraint(equalTo: tabBarContainer.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: tabBarContainer.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: tabBarContainer.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),

            tabUnderlineLeading,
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

    private var selectedQualityLabel: String {
        session?.qualities.first(where: \.active)?.label ?? (isLiveMode ? "原画" : "自动")
    }

    private func applyOrientationLayout(for size: CGSize) {
        let isLandscape = size.width > size.height || fillsScreen
        let useMultiGrid = useGrid
        portraitDetailContainer.isHidden = isLandscape
        let fullscreen = isFullscreen(at: size)
        fullscreenButton.setImage(UIImage(
            systemName: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        ), for: .normal)
        fullscreenButton.accessibilityLabel = fullscreen ? "退出全屏" : "全屏"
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

    /// Gives landscape 16:9 streams a comfortable cinema stage and expands smoothly for vertical or
    /// square videos (such as vertical short dramas uploaded to Bilibili) instead of boxing them into 16:9.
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
            target = max(240, round(size.width * 9.0 / 16.0) + 18)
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
        scrubber.minimumTrackTintColor = accentColor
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
            scrubRow.isHidden = liveLayout != .single
            timeLabel.text = "LIVE · 实时直连"
        } else {
            let epTitle = currentEpisodes.indices.contains(episodeIndex)
                ? currentEpisodes[episodeIndex].title
                : "第\(episodeIndex + 1)集"
            stageEpisodePill.configure(text: epTitle, fill: UIColor(white: 1.0, alpha: 0.18), ink: .white)
            stageEpisodePill.isHidden = currentEpisodes.count <= 1
            liveGridButton.isHidden = true
            nextEpisodeButton.isHidden = currentEpisodes.count <= 1
            speedButton.isHidden = false
            episodesSheetButton.isHidden = currentEpisodes.count <= 1
            scrubber.isHidden = false
            scrubRow.isHidden = false
            scrubber.minimumValue = 0
            scrubber.maximumValue = Float(totalSeconds)
            scrubber.value = Float(currentSeconds)
            timeLabel.text = "\(MediaFormat.clock(currentSeconds)) / \(MediaFormat.clock(totalSeconds))"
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

        refreshSubtitleCue()
        subtitleBottomConstraint.constant = isHUDVisible ? -74 : -12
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
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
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

        if !isLiveMode {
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
        tabButtons[0].setTitle("简介", for: .normal)
        tabButtons[1].setTitle("评论 \(commentCountDisplay)", for: .normal)
        tabButtons[1].isHidden = commentsUnsupported
        if commentsUnsupported, activeTabIndex == 1 {
            didTapPortraitTab(tabButtons[0])
        }
        updateTabUnderline(animated: false)
    }

    private func updateTabUnderline(animated: Bool) {
        guard tabButtons.indices.contains(activeTabIndex) else { return }
        let width = tabBarContainer.bounds.width / CGFloat(max(tabButtons.filter { !$0.isHidden }.count, 1))
        guard width > 0 else { return }
        let lineW: CGFloat = 32
        tabUnderlineWidth.constant = lineW
        tabUnderlineLeading.constant = CGFloat(activeTabIndex) * width + (width - lineW) / 2
        if animated {
            UIView.animate(withDuration: 0.22) {
                self.tabBarContainer.layoutIfNeeded()
            }
        }
    }

    private func rebuildPortraitTabContent() {
        detailContentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if activeTabIndex == 0 {
            buildOverviewTab()
        } else {
            buildCommentsTab()
        }
    }

    private func buildOverviewTab() {
        // 1. Inline Author Row (borderless, zero card box)
        let authorBar = UIStackView()
        authorBar.axis = .horizontal
        authorBar.alignment = .center
        authorBar.spacing = 12

        let authorControl = PlayerPressControl()
        authorControl.backgroundColor = .clear
        authorControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        authorControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorControl.addTarget(self, action: #selector(didTapCreatorRow), for: .touchUpInside)

        let avatar = AvatarBadgeView()
        avatar.isUserInteractionEnabled = false
        avatar.configure(name: card.author, mood: card.artworkMood, fontSize: 13, avatarURL: session?.authorAvatarURL ?? card.authorAvatarURL)
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = UILabel()
        nameLabel.text = card.author
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.numberOfLines = 1
        nameLabel.isUserInteractionEnabled = false
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let metaLabel = UILabel()
        metaLabel.text = [card.source.label, card.viewerCountText.isEmpty ? card.publishedText : card.viewerCountText]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        metaLabel.font = .systemFont(ofSize: 12, weight: .regular)
        metaLabel.textColor = UIColor(white: 1.0, alpha: 0.50)
        metaLabel.numberOfLines = 1
        metaLabel.isUserInteractionEnabled = false
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        authorControl.addSubview(avatar)
        authorControl.addSubview(nameLabel)
        authorControl.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            authorControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
            avatar.leadingAnchor.constraint(equalTo: authorControl.leadingAnchor),
            avatar.centerYAnchor.constraint(equalTo: authorControl.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            nameLabel.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            nameLabel.topAnchor.constraint(equalTo: avatar.topAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),

            metaLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            metaLabel.bottomAnchor.constraint(equalTo: avatar.bottomAnchor),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: authorControl.trailingAnchor),
        ])

        let followed = isFollowingAuthor
        let followButton = UIButton(type: .system)
        var followCfg = UIButton.Configuration.filled()
        followCfg.baseBackgroundColor = followed ? UIColor(hex: 0x181A20) : accentColor
        followCfg.baseForegroundColor = followed ? UIColor(white: 1.0, alpha: 0.62) : Theme.accentOnFillInk(for: card.source)
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        followCfg.attributedTitle = AttributedString(
            followed ? "已关注" : "+ 关注",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12, weight: followed ? .medium : .semibold)])
        )
        followButton.configuration = followCfg
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        followButton.addTarget(self, action: #selector(didTapFollowAuthor), for: .touchUpInside)

        authorBar.addArrangedSubview(authorControl)
        if offers(.follow) { authorBar.addArrangedSubview(followButton) }
        detailContentStack.addArrangedSubview(authorBar)
        detailContentStack.setCustomSpacing(12, after: authorBar)

        // 2. Expandable Title (collapsed description by default)
        let titleBlock = UIStackView()
        titleBlock.axis = .vertical
        titleBlock.spacing = 8

        let titleTrigger = PlayerPressControl()
        titleTrigger.backgroundColor = .clear
        titleTrigger.addTarget(self, action: #selector(didTapToggleDescription), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.text = card.title
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = isDescriptionExpanded ? 0 : 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let chevron = UIImageView(
            image: UIImage(
                systemName: isDescriptionExpanded ? "chevron.up" : "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            )
        )
        chevron.tintColor = UIColor(white: 1.0, alpha: 0.48)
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
            chevron.topAnchor.constraint(equalTo: titleLabel.topAnchor, constant: 5),
            chevron.widthAnchor.constraint(equalToConstant: 14),
            chevron.heightAnchor.constraint(equalToConstant: 14),
        ])

        titleBlock.addArrangedSubview(titleTrigger)

        if isDescriptionExpanded {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            let descLabel = UILabel()
            descLabel.attributedText = NSAttributedString(
                string: detail.description,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: UIColor(white: 1.0, alpha: 0.62),
                    .paragraphStyle: paragraph,
                ]
            )
            descLabel.numberOfLines = 0
            titleBlock.addArrangedSubview(descLabel)

            if !detail.tags.isEmpty {
                let tagsLabel = UILabel()
                tagsLabel.text = detail.tags.map { "#\($0)" }.joined(separator: "  ")
                tagsLabel.font = .systemFont(ofSize: 12, weight: .medium)
                tagsLabel.textColor = accentColor.withAlphaComponent(0.88)
                tagsLabel.numberOfLines = 0
                titleBlock.addArrangedSubview(tagsLabel)
            }
        }

        detailContentStack.addArrangedSubview(titleBlock)
        detailContentStack.setCustomSpacing(10, after: titleBlock)

        // 3. Borderless 4-Icon Action Bar + 0.5pt Hairline
        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.alignment = .center
        actionsRow.spacing = 0

        if offers(.like) {
            let liked = isLikedNow
            let likeText = actions.map { $0.likeCount > 0 ? MediaFormat.compactCount($0.likeCount) : "" } ?? card.likeCountText
            let likeCaption = likeText.isEmpty ? (liked ? "已赞" : "点赞") : likeText
            actionsRow.addArrangedSubview(makeBorderlessActionItem(
                icon: liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                caption: likeCaption,
                active: liked,
                action: #selector(didTapLikeAction)
            ))
        }

        if offers(.collect) {
            let collected = isCollectedNow
            actionsRow.addArrangedSubview(makeBorderlessActionItem(
                icon: collected ? "star.fill" : "star",
                caption: collected ? "已收藏" : "收藏",
                active: collected,
                action: #selector(didTapCollectAction)
            ))
        }

        if let actions, PlayAction.coin.isOffered(by: actions, source: card.source) {
            actionsRow.addArrangedSubview(makeBorderlessActionItem(
                icon: "yensign.circle", caption: "投币", active: false, action: #selector(didTapCoinAction)
            ))
            actionsRow.addArrangedSubview(makeBorderlessActionItem(
                icon: "sparkles", caption: "三连", active: false, action: #selector(didTapTripleAction)
            ))
        }

        if !commentsUnsupported {
            actionsRow.addArrangedSubview(makeBorderlessActionItem(
                icon: "bubble.right",
                caption: commentCountDisplay,
                active: false,
                action: #selector(didTapOpenCommentsSheet)
            ))
        }

        actionsRow.addArrangedSubview(makeBorderlessActionItem(
            icon: "arrowshape.turn.up.right",
            caption: "分享",
            active: false,
            action: #selector(didTapShareAction(_:))
        ))

        detailContentStack.addArrangedSubview(actionsRow)
        detailContentStack.setCustomSpacing(8, after: actionsRow)

        let actionHairline = makeDarkHairline()
        detailContentStack.addArrangedSubview(actionHairline)

        // 4. Compact Live Layout Switcher (live mode only)
        if isLiveMode {
            let track = UIView()
            track.backgroundColor = UIColor(hex: 0x181A20)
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
                cfg.baseBackgroundColor = selected ? Theme.positive.withAlphaComponent(0.20) : .clear
                cfg.baseForegroundColor = selected ? Theme.positive : UIColor(white: 1.0, alpha: 0.56)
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
            if !detail.related.isEmpty {
                detailContentStack.addArrangedSubview(makeDarkHairline())
            }
        }

        // 5. Season Strip (multi-season series only)
        if !isLiveMode && detail.seasons.count > 1 {
            let seasonStrip = makeSeasonStrip()
            detailContentStack.addArrangedSubview(seasonStrip)
            detailContentStack.setCustomSpacing(14, after: seasonStrip)
        }

        // 6. Compact Episode Strip (non-live, multi-episode only)
        if !isLiveMode && currentEpisodes.count > 1 {
            let epBlock = UIStackView()
            epBlock.axis = .vertical
            epBlock.spacing = 10

            let epHeader = UIStackView()
            epHeader.axis = .horizontal
            epHeader.alignment = .center
            epHeader.spacing = 8

            let title = UILabel()
            title.text = "选集"
            title.font = .systemFont(ofSize: 15, weight: .semibold)
            title.textColor = .white

            let countLabel = UILabel()
            countLabel.text = "共 \(currentEpisodes.count) 集"
            countLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
            countLabel.textColor = UIColor(white: 1.0, alpha: 0.45)

            var allCfg = UIButton.Configuration.plain()
            allCfg.baseForegroundColor = UIColor(white: 1.0, alpha: 0.55)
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

            for ep in currentEpisodes.prefix(24) {
                let selected = ep.index == episodeIndex
                let btn = UIButton(type: .system)
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.18) : UIColor(hex: 0x181A20)
                cfg.baseForegroundColor = selected ? accentColor : UIColor(white: 1.0, alpha: 0.86)
                cfg.cornerStyle = .fixed
                cfg.background.cornerRadius = 8
                cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
                cfg.attributedTitle = AttributedString(
                    ep.title,
                    attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 13, weight: selected ? .bold : .medium)])
                )
                btn.configuration = cfg
                btn.applyContinuousCorners(8)
                btn.tag = ep.index
                btn.addTarget(self, action: #selector(didTapInlineEpisode(_:)), for: .touchUpInside)
                epStack.addArrangedSubview(btn)
            }
            epBlock.addArrangedSubview(epScroll)

            detailContentStack.addArrangedSubview(epBlock)
            if !detail.related.isEmpty {
                detailContentStack.addArrangedSubview(makeDarkHairline())
            }
        }

        // 7. Hairline-Separated "接下来看" List (zero rounded row boxes)
        if !detail.related.isEmpty {
            let relBlock = UIStackView()
            relBlock.axis = .vertical
            relBlock.spacing = 4

            let relHeading = UILabel()
            relHeading.text = "接下来看"
            relHeading.font = .systemFont(ofSize: 15, weight: .semibold)
            relHeading.textColor = .white
            relBlock.addArrangedSubview(relHeading)
            relBlock.setCustomSpacing(6, after: relHeading)

            let items = Array(detail.related.prefix(4))
            for (idx, item) in items.enumerated() {
                let row = PlayerPressControl()
                row.backgroundColor = .clear
                row.tag = idx
                row.addTarget(self, action: #selector(didTapRelatedCard(_:)), for: .touchUpInside)

                let thumb = MediaArtworkView()
                thumb.isUserInteractionEnabled = false
                thumb.applyContinuousCorners(8)
                thumb.configure(
                    mood: item.artworkMood,
                    monogram: item.artworkMonogram,
                    bottomRightText: item.durationSec > 0 ? item.formattedDuration : nil,
                    coverURL: item.coverURL
                )
                thumb.translatesAutoresizingMaskIntoConstraints = false

                let title = UILabel()
                title.text = item.title
                title.font = .systemFont(ofSize: 14, weight: .medium)
                title.textColor = .white
                title.numberOfLines = 2
                title.lineBreakMode = .byTruncatingTail
                title.isUserInteractionEnabled = false
                title.translatesAutoresizingMaskIntoConstraints = false

                let meta = UILabel()
                meta.text = [item.author, item.publishedText].filter { !$0.isEmpty }.joined(separator: " · ")
                meta.font = .systemFont(ofSize: 12, weight: .regular)
                meta.textColor = UIColor(white: 1.0, alpha: 0.48)
                meta.numberOfLines = 1
                meta.isUserInteractionEnabled = false
                meta.translatesAutoresizingMaskIntoConstraints = false

                row.addSubview(thumb)
                row.addSubview(title)
                row.addSubview(meta)

                NSLayoutConstraint.activate([
                    row.heightAnchor.constraint(equalToConstant: 88),

                    thumb.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                    thumb.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                    thumb.widthAnchor.constraint(equalToConstant: 120),
                    thumb.heightAnchor.constraint(equalToConstant: 68),

                    title.topAnchor.constraint(equalTo: thumb.topAnchor, constant: 1),
                    title.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12),
                    title.trailingAnchor.constraint(equalTo: row.trailingAnchor),

                    meta.leadingAnchor.constraint(equalTo: title.leadingAnchor),
                    meta.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                    meta.bottomAnchor.constraint(equalTo: thumb.bottomAnchor, constant: -1),
                ])

                relBlock.addArrangedSubview(row)

                if idx < items.count - 1 {
                    relBlock.addArrangedSubview(makeDarkHairline())
                }
            }

            detailContentStack.addArrangedSubview(relBlock)
        }
    }

    private func buildCommentsTab() {
        let composeBtn = UIButton(type: .system)
        var cfg = UIButton.Configuration.filled()
        cfg.baseBackgroundColor = UIColor(hex: 0x181A20)
        cfg.baseForegroundColor = UIColor(white: 1.0, alpha: 0.62)
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "square.and.pencil",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        )
        cfg.imagePadding = 8
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        cfg.attributedTitle = AttributedString(
            "查看全部评论 · 共 \(commentCountDisplay) 条",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .medium)])
        )
        composeBtn.configuration = cfg
        composeBtn.contentHorizontalAlignment = .leading
        composeBtn.translatesAutoresizingMaskIntoConstraints = false
        composeBtn.heightAnchor.constraint(equalToConstant: 38).isActive = true
        composeBtn.addTarget(self, action: #selector(didTapOpenCommentsSheet), for: .touchUpInside)
        detailContentStack.addArrangedSubview(composeBtn)
        detailContentStack.addArrangedSubview(makeDarkHairline())

        let listStack = UIStackView()
        listStack.axis = .vertical
        listStack.spacing = 0

        loadCommentsIfNeeded()
        if comments.isEmpty {
            let empty = UILabel()
            if let commentsError {
                empty.text = "评论加载失败：\(commentsError)"
                empty.numberOfLines = 2
            } else {
                empty.text = store.coreRepository == nil || commentsLoadedFor == card.id ? "还没有评论" : "评论加载中…"
            }
            empty.font = .systemFont(ofSize: 13, weight: .regular)
            empty.textColor = UIColor(white: 1.0, alpha: 0.45)
            empty.textAlignment = .center
            empty.heightAnchor.constraint(equalToConstant: 80).isActive = true
            listStack.addArrangedSubview(empty)
        }

        for (idx, item) in comments.enumerated() {
            let row = UIView()
            row.backgroundColor = .clear

            let avatar = AvatarBadgeView()
            avatar.configure(name: item.author, mood: item.avatarMood, fontSize: 12, avatarURL: item.avatarURL)
            avatar.translatesAutoresizingMaskIntoConstraints = false

            let author = UILabel()
            author.text = [item.author, item.location, item.timeText].filter { !$0.isEmpty }.joined(separator: " · ")
            author.font = .systemFont(ofSize: 12, weight: .regular)
            author.textColor = UIColor(white: 1.0, alpha: 0.50)
            author.translatesAutoresizingMaskIntoConstraints = false

            let body = UILabel()
            body.text = item.text
            body.font = .systemFont(ofSize: 14, weight: .regular)
            body.textColor = UIColor(white: 1.0, alpha: 0.90)
            body.numberOfLines = 0
            body.translatesAutoresizingMaskIntoConstraints = false

            let likeBtn = UIButton(type: .system)
            var lCfg = UIButton.Configuration.plain()
            lCfg.image = UIImage(
                systemName: item.liked ? "heart.fill" : "heart",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            )
            lCfg.imagePadding = 4
            lCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 0)
            lCfg.baseForegroundColor = item.liked ? accentColor : UIColor(white: 1.0, alpha: 0.45)
            lCfg.attributedTitle = AttributedString(
                MediaFormat.compactCount(item.likeCount),
                attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .medium)])
            )
            likeBtn.configuration = lCfg
            // Comments are read-only through the core: the count shows, a tap does nothing.
            likeBtn.isUserInteractionEnabled = false
            likeBtn.translatesAutoresizingMaskIntoConstraints = false

            row.addSubview(avatar)
            row.addSubview(author)
            row.addSubview(body)
            row.addSubview(likeBtn)

            NSLayoutConstraint.activate([
                avatar.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
                avatar.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                avatar.widthAnchor.constraint(equalToConstant: 30),
                avatar.heightAnchor.constraint(equalToConstant: 30),

                author.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
                author.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
                author.trailingAnchor.constraint(lessThanOrEqualTo: likeBtn.leadingAnchor, constant: -8),

                likeBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                likeBtn.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),

                body.topAnchor.constraint(equalTo: avatar.bottomAnchor, constant: 6),
                body.leadingAnchor.constraint(equalTo: author.leadingAnchor),
                body.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                body.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -12),
            ])
            listStack.addArrangedSubview(row)

            if idx < comments.count - 1 {
                listStack.addArrangedSubview(makeDarkHairline())
            }
        }

        detailContentStack.addArrangedSubview(listStack)
    }

    private func makeBorderlessActionItem(icon: String, caption: String, active: Bool, action: Selector) -> UIControl {
        let control = PlayerPressControl()
        control.backgroundColor = .clear
        control.addTarget(self, action: action, for: .touchUpInside)
        control.translatesAutoresizingMaskIntoConstraints = false
        control.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let iconView = UIImageView(
            image: UIImage(
                systemName: icon,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
            )
        )
        iconView.tintColor = active ? accentColor : UIColor(white: 1.0, alpha: 0.88)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false

        let label = UILabel()
        label.text = caption
        label.font = Theme.Font.tabularMeta(size: 11.5, weight: .medium)
        label.textColor = active ? accentColor : UIColor(white: 1.0, alpha: 0.58)
        label.textAlignment = .center
        label.isUserInteractionEnabled = false

        let stack = UIStackView(arrangedSubviews: [iconView, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 5
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: control.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        ])
        return control
    }

    private func makeDarkHairline() -> UIView {
        let line = UIView()
        line.backgroundColor = UIColor(white: 1.0, alpha: 0.08)
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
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
            timeLabel.text = "\(MediaFormat.clock(currentSeconds)) / \(MediaFormat.clock(totalSeconds))"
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

    private func startDanmakuIfNeeded() {
        guard let session, !useGrid, store.settings.danmakuEnabled, danmakuSessionId != session.sessionId else { return }
        danmakuSessionId = session.sessionId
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
        commentsError = nil
        commentsUnsupported = false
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
            self.rebuildPortraitTabContent()
        }
    }

    private func loadCommentsIfNeeded() {
        guard let repository = store.coreRepository, commentsLoadedFor != card.id, !isLoadingComments else { return }
        isLoadingComments = true
        let target = card
        Task { [weak self] in
            let result: Result<PagedCommentResult, Error>
            do { result = .success(try await repository.comments(for: target, cursor: "")) } catch { result = .failure(error) }
            guard let self, self.card == target else { return }
            self.isLoadingComments = false
            self.commentsLoadedFor = target.id
            switch result {
            case .success(let page): self.comments = page.items
            case .failure(let error):
                if case .server(_, let detail)? = error as? CoreClientError, detail.code == "unsupported" {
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
        subtitleBottomConstraint.constant = visible ? -74 : -12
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
        commentsError = nil
        commentsUnsupported = false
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
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Radius.sheet
        }
        present(sheetVC, animated: true)
    }

    @objc private func scrubberBegin() {
        isScrubbing = true
        hudHideTimer?.invalidate()
    }

    @objc private func scrubberChanged() {
        let sec = Int(scrubber.value)
        timeLabel.text = "\(MediaFormat.clock(sec)) / \(MediaFormat.clock(totalSeconds))"
    }

    @objc private func scrubberEnd() {
        isScrubbing = false
        engine.seek(to: Double(scrubber.value))
        refreshDanmakuAndSubtitleVisuals()
        scheduleAutoHideHUD()
    }

    @objc private func didTapPortraitTab(_ sender: UIButton) {
        activeTabIndex = sender.tag
        for (idx, btn) in tabButtons.enumerated() {
            btn.titleLabel?.font = .systemFont(ofSize: 14, weight: idx == activeTabIndex ? .semibold : .medium)
            btn.setTitleColor(idx == activeTabIndex ? .white : UIColor(white: 1.0, alpha: 0.52), for: .normal)
        }
        updateTabUnderline(animated: true)
        rebuildPortraitTabContent()
    }

    @objc private func didTapCreatorRow() {
        router.openCreator(authorId: card.authorId, name: card.author, source: card.source, from: self)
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

    @objc private func didTapOpenCommentsSheet() {
        router.openComments(for: card, from: self)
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
            cfg.baseBackgroundColor = selected ? accentColor.withAlphaComponent(0.18) : UIColor(hex: 0x181A20)
            cfg.baseForegroundColor = season.isUpcoming
                ? UIColor(white: 1.0, alpha: 0.38)
                : (selected ? accentColor : UIColor(white: 1.0, alpha: 0.86))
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

// MARK: - Quality / Route / Episode Picker Sheet

@MainActor
private final class LongPlayerPickerSheetController: UIViewController {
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
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(hex: 0x15161C)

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

        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            segmented.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            segmented.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: segmented.isHidden ? view.safeAreaLayoutGuide.topAnchor : segmented.bottomAnchor, constant: 16),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
        ])

        rebuild()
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
                        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.24) : UIColor(hex: 0x22242E)
                        cfg.baseForegroundColor = active ? accent : .white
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
        cfg.baseBackgroundColor = active ? accent.withAlphaComponent(0.20) : UIColor(hex: 0x22242E)
        cfg.baseForegroundColor = active ? accent : .white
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
private final class PlayerPressControl: UIControl {
    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.alpha = self.isHighlighted ? 0.58 : 1.0
            }
        }
    }
}
