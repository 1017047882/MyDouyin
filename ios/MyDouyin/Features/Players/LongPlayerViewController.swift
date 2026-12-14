import UIKit

@MainActor
final class LongPlayerViewController: UIViewController {

    private var card: MediaCard
    private var episodeIndex: Int
    private let store: AppStore
    private let router: AppRouting
    private var detail: MediaDetailData

    private var selectedRouteIndex: Int = 0
    private var selectedQuality: String
    private var playbackSpeed: Float
    private var isPlaying: Bool = true
    private var isHUDVisible: Bool = true
    private var currentSeconds: Int
    private var totalSeconds: Int
    private var isScrubbing: Bool = false
    private var isLiked: Bool = false
    private var isFollowed: Bool = false
    private var isDescriptionExpanded: Bool = false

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

    // Timers
    private nonisolated(unsafe) var playbackTimer: Timer?
    private nonisolated(unsafe) var danmakuTimer: Timer?
    private nonisolated(unsafe) var hudHideTimer: Timer?
    private var danmakuCursor: Int = 0

    private let sampleDanmakuLines = [
        "纯原生硬解这画质太通透了！",
        "4K 60fps 丝滑到像德芙",
        "高能预警，前面名场面来了",
        "这个构图和运镜真的电影感拉满",
        "双语字幕排布好舒服，不遮画面",
        "打卡！这集值得二刷",
        "声音细节好绝，建议戴耳机",
        "零写盘内存占用稳如老狗",
        "弹幕护体，精彩马上开始",
    ]

    private let subtitlePairs: [(zh: String, en: String)] = [
        ("纯原生硬件管线直接输出高动态范围画面。", "Native hardware pipelines render high-dynamic-range frames directly."),
        ("每一段音画同步都经过精确时钟校准。", "Every audio-video frame is locked to a precision media clock."),
        ("低功耗与极速启播，是沉浸观影体验的基础。", "Low power draw and instant startup anchor effortless cinema playback."),
    ]

    private var accentColor: UIColor { Theme.accent(for: card.source) }
    private var isLiveMode: Bool { card.isLive || card.source == .live }

    private var currentEpisodes: [EpisodeItem] {
        guard detail.routes.indices.contains(selectedRouteIndex) else {
            return detail.routes.first?.episodes ?? []
        }
        return detail.routes[selectedRouteIndex].episodes
    }

    // MARK: - Init

    init(card: MediaCard, episodeIndex: Int, multiLive: Bool, store: AppStore, router: AppRouting) {
        self.card = card
        self.episodeIndex = max(0, episodeIndex)
        self.store = store
        self.router = router
        let loadedDetail = store.repository.detail(for: card)
        self.detail = loadedDetail
        self.comments = loadedDetail.comments
        self.isFollowed = loadedDetail.followed
        self.selectedQuality = card.isLive ? "原画 60fps" : (store.settings.preferredQuality == "智能" ? "4K HDR" : store.settings.preferredQuality)
        self.playbackSpeed = store.settings.defaultSpeed
        self.totalSeconds = max(card.durationSec, 1482)
        self.currentSeconds = card.progressSec > 0 ? min(card.progressSec, max(card.durationSec, 1482)) : 252
        self.liveLayout = (multiLive || (card.source == .live && multiLive)) ? .quad : .single
        super.init(nibName: nil, bundle: nil)

        if card.source == .live || multiLive {
            var rooms = store.repository.feed(mode: .live, channelId: "all", filterChip: nil).gridItems
            if !rooms.contains(where: { $0.id == card.id }) {
                rooms.insert(card, at: 0)
            }
            self.liveRooms = Array(rooms.prefix(4))
            self.activeLiveTileIndex = self.liveRooms.firstIndex(where: { $0.id == card.id }) ?? 0
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        playbackTimer?.invalidate()
        danmakuTimer?.invalidate()
        hudHideTimer?.invalidate()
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
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange),
            name: .myDouyinLibraryDidChange,
            object: store
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        store.recordHistory(card)
        startPlaybackTimers()
        scheduleAutoHideHUD()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopAllTimers()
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

    // MARK: - Stage Setup

    private func setupStage() {
        stageContainer.backgroundColor = .black
        stageContainer.clipsToBounds = true
        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stageContainer)

        singleStageArtwork.applyContinuousCorners(0)
        singleStageArtwork.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(singleStageArtwork)

        liveGridContainer.backgroundColor = .black
        liveGridContainer.translatesAutoresizingMaskIntoConstraints = false
        liveGridContainer.isHidden = true
        stageContainer.addSubview(liveGridContainer)

        danmakuLayerView.backgroundColor = .clear
        danmakuLayerView.clipsToBounds = true
        danmakuLayerView.isUserInteractionEnabled = false
        danmakuLayerView.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(danmakuLayerView)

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

        setupHUDTopBar()
        setupHUDBottomBar()

        stagePortraitTop = stageContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
        stagePortraitHeight = stageContainer.heightAnchor.constraint(equalTo: stageContainer.widthAnchor, multiplier: 9.0 / 16.0)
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

        configureHUDTextButton(qualityButton, title: selectedQuality)
        qualityButton.addTarget(self, action: #selector(didTapQualitySheet), for: .touchUpInside)

        configureHUDTextButton(speedButton, title: formatSpeed(playbackSpeed))
        speedButton.addTarget(self, action: #selector(didTapSpeedCycle), for: .touchUpInside)

        configureHUDTextButton(episodesSheetButton, title: "选集")
        episodesSheetButton.addTarget(self, action: #selector(didTapEpisodesSheet), for: .touchUpInside)

        controlsRow.addArrangedSubview(playPauseButton)
        controlsRow.addArrangedSubview(nextEpisodeButton)
        controlsRow.addArrangedSubview(UIView())
        controlsRow.addArrangedSubview(danmakuToggleButton)
        controlsRow.addArrangedSubview(qualityButton)
        controlsRow.addArrangedSubview(speedButton)
        controlsRow.addArrangedSubview(episodesSheetButton)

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
        card.commentCountText.isEmpty ? "\(comments.count)" : card.commentCountText
    }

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

    private func applyOrientationLayout(for size: CGSize) {
        let isLandscape = size.width > size.height
        let useMultiGrid = isLiveMode && liveLayout != .single && liveRooms.count >= 2
        portraitDetailContainer.isHidden = isLandscape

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
            stagePortraitHeight.isActive = !useMultiGrid
            stagePortraitMultiHeight.isActive = useMultiGrid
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
            showBottomScrim: false
        )

        rebuildLiveGridIfNeeded()
        applyOrientationLayout(for: view.bounds.size)
        refreshDanmakuAndSubtitleVisuals()
        refreshPlayButtonVisual()
        refreshControlLabels()
    }

    private func rebuildLiveGridIfNeeded() {
        let useGrid = isLiveMode && liveLayout != .single && liveRooms.count >= 2
        liveGridContainer.isHidden = !useGrid
        singleStageArtwork.isHidden = useGrid
        topScrim.isHidden = useGrid
        bottomScrim.isHidden = useGrid

        liveGridContainer.subviews.forEach { $0.removeFromSuperview() }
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

        let art = MediaArtworkView()
        art.isUserInteractionEnabled = false
        art.applyContinuousCorners(0)
        art.configure(
            mood: room.artworkMood,
            monogram: room.artworkMonogram,
            topLeftText: "\(room.categoryTag) · \(room.viewerCountText)",
            topLeftAccent: isActive ? Theme.positive : UIColor(white: 0.08, alpha: 0.72),
            bottomRightText: isActive ? "主声道" : "点击切音",
            showBottomScrim: true
        )
        art.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(art)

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
        let useGrid = isLiveMode && liveLayout != .single && liveRooms.count >= 2
        let danmakuOn = store.settings.danmakuEnabled && !useGrid
        danmakuLayerView.isHidden = !danmakuOn
        danmakuLayerView.alpha = CGFloat(store.settings.danmakuOpacity)
        if !danmakuOn {
            danmakuLayerView.subviews.forEach { $0.removeFromSuperview() }
        }

        var dmConfig = danmakuToggleButton.configuration
        dmConfig?.baseForegroundColor = store.settings.danmakuEnabled ? accentColor : UIColor(white: 1.0, alpha: 0.65)
        dmConfig?.attributedTitle = AttributedString(
            store.settings.danmakuEnabled ? "弹幕·开" : "弹幕·关",
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .semibold)])
        )
        danmakuToggleButton.configuration = dmConfig

        let showSub = store.settings.subtitlesEnabled && !isLiveMode
        subtitleContainer.isHidden = !showSub
        subtitleEnLabel.isHidden = !store.settings.subtitlesBilingual
        let pair = subtitlePairs[(currentSeconds / 6) % subtitlePairs.count]
        subtitleZhLabel.text = pair.zh
        subtitleEnLabel.text = pair.en
        subtitleBottomConstraint.constant = isHUDVisible ? -74 : -12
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
            selectedQuality,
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
        var actions: [UIAction] = []

        if !isLiveMode {
            actions.append(UIAction(
                title: store.settings.subtitlesEnabled ? "关闭字幕" : "开启双语字幕",
                image: UIImage(systemName: "captions.bubble")
            ) { [weak self] _ in
                guard let self else { return }
                self.store.settings.subtitlesEnabled.toggle()
                self.refreshDanmakuAndSubtitleVisuals()
                self.rebuildMoreMenu()
            })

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
    }

    private func updateTabUnderline(animated: Bool) {
        guard tabButtons.indices.contains(activeTabIndex) else { return }
        let width = tabBarContainer.bounds.width / CGFloat(max(tabButtons.count, 1))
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
        avatar.configure(name: card.author, mood: card.artworkMood, fontSize: 13)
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

        let followButton = UIButton(type: .system)
        var followCfg = UIButton.Configuration.filled()
        followCfg.baseBackgroundColor = isFollowed ? UIColor(hex: 0x181A20) : accentColor
        followCfg.baseForegroundColor = isFollowed ? UIColor(white: 1.0, alpha: 0.62) : Theme.accentOnFillInk(for: card.source)
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        followCfg.attributedTitle = AttributedString(
            isFollowed ? "已关注" : "+ 关注",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12, weight: isFollowed ? .medium : .semibold)])
        )
        followButton.configuration = followCfg
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.heightAnchor.constraint(equalToConstant: 30).isActive = true
        followButton.addTarget(self, action: #selector(didTapFollowAuthor), for: .touchUpInside)

        authorBar.addArrangedSubview(authorControl)
        authorBar.addArrangedSubview(followButton)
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

        let likeCaption = card.likeCountText.isEmpty ? (isLiked ? "已赞" : "点赞") : card.likeCountText
        actionsRow.addArrangedSubview(makeBorderlessActionItem(
            icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
            caption: likeCaption,
            active: isLiked,
            action: #selector(didTapLikeAction)
        ))

        let collected = store.isCollected(card)
        actionsRow.addArrangedSubview(makeBorderlessActionItem(
            icon: collected ? "star.fill" : "star",
            caption: collected ? "已收藏" : "收藏",
            active: collected,
            action: #selector(didTapCollectAction)
        ))

        actionsRow.addArrangedSubview(makeBorderlessActionItem(
            icon: "bubble.right",
            caption: commentCountDisplay,
            active: false,
            action: #selector(didTapOpenCommentsSheet)
        ))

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

        // 5. Compact Episode Strip (non-live, multi-episode only)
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

        // 6. Hairline-Separated "接下来看" List (zero rounded row boxes)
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
                    bottomRightText: item.durationSec > 0 ? item.formattedDuration : nil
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
            "发表评论 · 共 \(commentCountDisplay) 条",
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

        for (idx, item) in comments.enumerated() {
            let row = UIView()
            row.backgroundColor = .clear

            let avatar = AvatarBadgeView()
            avatar.configure(name: item.author, mood: item.avatarMood, fontSize: 12)
            avatar.translatesAutoresizingMaskIntoConstraints = false

            let author = UILabel()
            author.text = "\(item.author) · \(item.location) · \(item.timeText)"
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
            likeBtn.tag = idx
            likeBtn.translatesAutoresizingMaskIntoConstraints = false
            likeBtn.addTarget(self, action: #selector(didTapInlineCommentLike(_:)), for: .touchUpInside)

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

    // MARK: - Timers & Danmaku

    private func startPlaybackTimers() {
        stopAllTimers()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPlayback()
            }
        }
        danmakuTimer = Timer.scheduledTimer(withTimeInterval: 2.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.emitSampleDanmaku()
            }
        }
        emitSampleDanmaku()
    }

    private func stopAllTimers() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        danmakuTimer?.invalidate()
        danmakuTimer = nil
        hudHideTimer?.invalidate()
        hudHideTimer = nil
    }

    private func tickPlayback() {
        guard isPlaying else { return }
        if !isLiveMode {
            currentSeconds += 1
            if currentSeconds >= totalSeconds {
                if store.settings.autoplayNext && episodeIndex + 1 < currentEpisodes.count {
                    episodeIndex += 1
                    currentSeconds = 0
                    refreshStageContent()
                    rebuildPortraitTabContent()
                    return
                } else {
                    currentSeconds = 0
                }
            }
            if !isScrubbing {
                scrubber.value = Float(currentSeconds)
                timeLabel.text = "\(MediaFormat.clock(currentSeconds)) / \(MediaFormat.clock(totalSeconds))"
            }
            refreshDanmakuAndSubtitleVisuals()
        }
    }

    private func emitSampleDanmaku() {
        guard isPlaying, store.settings.danmakuEnabled else { return }
        let stageW = danmakuLayerView.bounds.width
        let stageH = danmakuLayerView.bounds.height
        guard stageW > 120, stageH > 32 else { return }

        let text = sampleDanmakuLines[danmakuCursor % sampleDanmakuLines.count]
        danmakuCursor += 1

        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: CGFloat(13 * store.settings.danmakuFontScale), weight: .semibold)
        label.textColor = .white
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.85
        label.layer.shadowRadius = 3
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
        label.sizeToFit()

        let lanes = max(2, Int(stageH / 26))
        let lane = danmakuCursor % lanes
        let y = CGFloat(lane) * 24 + 4
        label.frame.origin = CGPoint(x: stageW + 12, y: y)
        danmakuLayerView.addSubview(label)

        let travel = stageW + label.bounds.width + 40
        let duration = TimeInterval(max(4.5, min(8.0, travel / 78.0)))
        UIView.animate(withDuration: duration, delay: 0, options: [.curveLinear]) {
            label.frame.origin.x = -label.bounds.width - 20
        } completion: { _ in
            label.removeFromSuperview()
        }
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
        stopAllTimers()
        dismiss(animated: true)
    }

    @objc private func handleStageSingleTap() {
        setHUDVisible(!isHUDVisible)
    }

    @objc private func handleStageDoubleTap() {
        didTapPlayPause()
    }

    @objc private func didTapPlayPause() {
        isPlaying.toggle()
        refreshPlayButtonVisual()
        if isPlaying {
            scheduleAutoHideHUD()
        } else {
            setHUDVisible(true)
        }
    }

    @objc private func didTapNextEpisode() {
        guard episodeIndex + 1 < currentEpisodes.count else {
            ToastPresenter.show("已是最后一集", in: self)
            return
        }
        episodeIndex += 1
        currentSeconds = 0
        refreshStageContent()
        rebuildPortraitTabContent()
        ToastPresenter.show("已切换至 \(currentEpisodes[episodeIndex].title)", in: self)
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
        detail = store.repository.detail(for: card)
        comments = detail.comments
        isFollowed = detail.followed
        isDescriptionExpanded = false
        refreshStageContent()
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()
        if !isHUDVisible {
            setHUDVisible(true)
        }
        ToastPresenter.show("主声道已切换：\(card.author) (\(card.categoryTag))", in: self)
    }

    @objc private func didTapPiP() {
        ToastPresenter.show("画中画已就绪，切换应用时将自动悬浮播放", in: self)
    }

    @objc private func didTapSpeedCycle() {
        let speeds: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]
        let idx = speeds.firstIndex(where: { abs($0 - playbackSpeed) < 0.05 }) ?? 1
        playbackSpeed = speeds[(idx + 1) % speeds.count]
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
        let qualities = isLiveMode ? ["原画 60fps", "蓝光 8M", "超清 4M", "流畅"] : ["4K HDR", "1080P 60fps", "1080P 高码率", "720P"]
        let sheetVC = LongPlayerPickerSheetController(
            initialSegment: initialSegment,
            qualities: qualities,
            selectedQuality: selectedQuality,
            routes: detail.routes,
            selectedRouteIndex: selectedRouteIndex,
            episodes: currentEpisodes,
            selectedEpisodeIndex: episodeIndex,
            accent: accentColor,
            onSelectQuality: { [weak self] q in
                self?.selectedQuality = q
                self?.refreshControlLabels()
                ToastPresenter.show("画质已切换为 \(q)", in: self)
            },
            onSelectRoute: { [weak self] rIdx in
                guard let self else { return }
                self.selectedRouteIndex = rIdx
                self.refreshStageContent()
                self.rebuildPortraitTabContent()
                if self.detail.routes.indices.contains(rIdx) {
                    ToastPresenter.show("已切换线路：\(self.detail.routes[rIdx].name)", in: self)
                }
            },
            onSelectEpisode: { [weak self] epIdx in
                guard let self else { return }
                self.episodeIndex = epIdx
                self.currentSeconds = 0
                self.refreshStageContent()
                self.rebuildPortraitTabContent()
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
        currentSeconds = Int(scrubber.value)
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
        isFollowed.toggle()
        rebuildPortraitTabContent()
        ToastPresenter.show(isFollowed ? "已关注 \(card.author)" : "已取消关注", in: self)
    }

    @objc private func didTapToggleDescription() {
        isDescriptionExpanded.toggle()
        rebuildPortraitTabContent()
    }

    @objc private func didTapLikeAction() {
        isLiked.toggle()
        rebuildPortraitTabContent()
        ToastPresenter.show(isLiked ? "已点赞" : "已取消点赞", in: self)
    }

    @objc private func didTapCollectAction() {
        let now = store.toggleCollection(card)
        rebuildPortraitTabContent()
        ToastPresenter.show(now ? "已加入收藏" : "已移出收藏", in: self)
    }

    @objc private func didTapOpenCommentsSheet() {
        router.openComments(for: card, from: self)
    }

    @objc private func didTapShareAction(_ sender: UIView) {
        shareCurrentMedia(from: sender)
    }

    @objc private func didTapInlineEpisode(_ sender: UIButton) {
        episodeIndex = sender.tag
        currentSeconds = 0
        refreshStageContent()
        rebuildPortraitTabContent()
    }

    @objc private func didTapRelatedCard(_ sender: UIControl) {
        guard detail.related.indices.contains(sender.tag) else { return }
        let next = detail.related[sender.tag]
        card = next
        detail = store.repository.detail(for: next)
        comments = detail.comments
        isFollowed = detail.followed
        isLiked = false
        isDescriptionExpanded = false
        episodeIndex = 0
        currentSeconds = 0
        totalSeconds = max(next.durationSec, 900)
        store.recordHistory(next)
        refreshStageContent()
        refreshPortraitTabTitles()
        rebuildPortraitTabContent()
    }

    @objc private func didTapInlineCommentLike(_ sender: UIButton) {
        guard comments.indices.contains(sender.tag) else { return }
        comments[sender.tag].liked.toggle()
        comments[sender.tag].likeCount += comments[sender.tag].liked ? 1 : -1
        rebuildPortraitTabContent()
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
    private let routes: [MediaRoute]
    private var selectedRouteIndex: Int
    private let episodes: [EpisodeItem]
    private var selectedEpisodeIndex: Int
    private let accent: UIColor

    private let onSelectQuality: (String) -> Void
    private let onSelectRoute: (Int) -> Void
    private let onSelectEpisode: (Int) -> Void

    init(
        initialSegment: Int,
        qualities: [String],
        selectedQuality: String,
        routes: [MediaRoute],
        selectedRouteIndex: Int,
        episodes: [EpisodeItem],
        selectedEpisodeIndex: Int,
        accent: UIColor,
        onSelectQuality: @escaping (String) -> Void,
        onSelectRoute: @escaping (Int) -> Void,
        onSelectEpisode: @escaping (Int) -> Void
    ) {
        self.qualities = qualities
        self.selectedQuality = selectedQuality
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
        onSelectQuality(selectedQuality)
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
