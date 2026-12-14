import AVFoundation
import UIKit

@MainActor
final class ShortFeedViewController: UIViewController {

    // MARK: - Internal Page Model

    private enum PageItem {
        case shortVideo(MediaCard)
        case dramaRecommend(MediaCard)
        case dramaBingeEpisode(card: MediaCard, detail: MediaDetailData, episode: EpisodeItem, totalEpisodes: Int, routeQuality: String)

        var card: MediaCard {
            switch self {
            case .shortVideo(let card), .dramaRecommend(let card):
                return card
            case .dramaBingeEpisode(let card, _, _, _, _):
                return card
            }
        }

        var durationSec: Int {
            switch self {
            case .shortVideo(let card), .dramaRecommend(let card):
                return max(card.durationSec, 60)
            case .dramaBingeEpisode(_, _, let episode, _, _):
                return max(episode.durationSec, 60)
            }
        }

        var initialElapsedSec: Int {
            switch self {
            case .shortVideo(let card):
                return min(max(0, card.progressSec), durationSec)
            case .dramaRecommend:
                return 0
            case .dramaBingeEpisode(let card, let detail, let episode, _, _):
                if episode.index == detail.resumeEpisodeIndex {
                    return min(max(0, detail.resumePositionSec), durationSec)
                }
                return episode.index == max(0, card.episode - 1) ? min(max(0, card.progressSec), durationSec) : 0
            }
        }
    }

    // MARK: - Public Properties

    /// Extra bottom clearance (e.g. above iPhone Tab Bar / Mini Audio Bar when embedded).
    var bottomOverlayInset: CGFloat = 0 {
        didSet {
            guard abs(oldValue - bottomOverlayInset) > 0.5 else { return }
            applyLayoutInsetsToVisibleCells()
        }
    }

    private(set) var isCleanScreen: Bool = false

    /// Called when the user is within two pages of the end of a short-video or drama feed;
    /// the owner fetches the next page and hands it to `appendItems`.
    var onNeedMoreItems: (() -> Void)?

    /// Called after a card leaves the feed (不感兴趣), so the owner's copy of the feed drops it too.
    var onDropItem: ((MediaCard) -> Void)?

    // MARK: - Dependencies & State

    private let embedded: Bool
    private let store: AppStore
    private let router: AppRouting

    private var kind: SwipeFeedKind
    private var pages: [PageItem] = []
    private var currentIndex: Int = 0
    private var needsScrollToCurrentPage = true

    private var collectionView: UICollectionView!

    // Top floating HUD (modal only; hidden when embedded == true)
    private let topScrimView = ShortFeedTopScrimView()
    private let topBar = ShortFeedPassThroughView()
    private let backButton = ShortFeedGlassCircleButton(systemName: "chevron.backward")
    private let centerModePill = ShortFeedGlassCapsuleControl(interactive: false)
    private let centerModeIconView = UIImageView()
    private let centerModeTitleLabel = UILabel()
    private let centerBingePill = ShortFeedGlassCapsuleControl(interactive: true)
    private let centerDramaTitleLabel = UILabel()
    private let centerBingeDivider = UIView()
    private let centerEpisodeLabel = UILabel()
    private let centerEpisodeChevron = UIImageView()
    private let cleanScreenButton = ShortFeedGlassCircleButton(systemName: "eye")

    // Per-item ephemeral interaction state
    private var likedStateById: [String: Bool] = [:]
    private var likeDeltaById: [String: Int] = [:]
    private var followedAuthors: Set<String> = []
    private var pausedByIndex: [Int: Bool] = [:]
    private var elapsedByIndex: [Int: Int] = [:]

    // Playback: one engine, mounted in the cell of the page being watched.
    private lazy var engine: PlaybackEngine = {
        let engine = PlaybackEngine(store: store)
        engine.onStateChange = { [weak self] state in self?.playbackStateChanged(state) }
        engine.onEnded = { [weak self] in self?.playbackEnded() }
        return engine
    }()
    private var playingIndex: Int?
    private var isVisible = false
    /// The core's like / collect / follow state per card, from its play session or an interaction.
    private var actionsById: [String: PlayActionState] = [:]
    private var subtitleTrack: SubtitleTrack?
    private var subtitleTask: Task<Void, Never>?
    private var loadedSubtitleSession = ""
    /// A binge feed waits for the core's detail before playing, so it never plays a catalogue episode id.
    private var isAwaitingBingeDetail = false
    private var requestedMoreAtCount = -1
    /// 听抖音: the cover instead of the picture, the sound on through the lock screen, the next video
    /// after each. For the feed's life, as on the desktop.
    private var isListening = false
    private var listenSession: FeedListenSession?
    private var nowPlayingKey = ""

    // MARK: - Init

    init(
        items: [MediaCard],
        startIndex: Int = 0,
        kind: SwipeFeedKind = .shortVideo,
        embedded: Bool = false,
        store: AppStore,
        router: AppRouting
    ) {
        self.kind = kind
        self.embedded = embedded
        self.store = store
        self.router = router
        super.init(nibName: nil, bundle: nil)
        configureData(items: items, kind: kind, startIndex: startIndex)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: - Public API

    func reload(items: [MediaCard], kind: SwipeFeedKind, startIndex: Int = 0) {
        self.kind = kind
        pausedByIndex.removeAll()
        elapsedByIndex.removeAll()
        requestedMoreAtCount = -1
        configureData(items: items, kind: kind, startIndex: startIndex)
        if isViewLoaded {
            engine.close()
            playingIndex = nil
            loadBingeDetailIfNeeded()
        }

        guard isViewLoaded else { return }
        collectionView.reloadData()
        needsScrollToCurrentPage = true

        let h = collectionView.bounds.height
        if h > 0 {
            needsScrollToCurrentPage = false
            collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(currentIndex) * h), animated: false)
        }
        updateTopHUDForCurrentPage()
        applyLayoutInsetsToVisibleCells()

        if view.window != nil, pages.indices.contains(currentIndex) {
            store.recordHistory(pages[currentIndex].card)
        }
        startPlaybackIfVisible()
    }

    /// Adds the next page of a short-video or drama feed below the current pages.
    func appendItems(_ newItems: [MediaCard]) {
        let known = Set(pages.map { $0.card.source.rawValue + "/" + $0.card.id })
        let fresh = newItems.filter { !known.contains($0.source.rawValue + "/" + $0.id) }
        let added: [PageItem]
        switch kind {
        case .shortVideo: added = fresh.map { .shortVideo($0) }
        case .dramaRecommend: added = fresh.map { .dramaRecommend($0) }
        case .dramaBinge: return
        }
        guard !added.isEmpty else { return }
        let start = pages.count
        pages.append(contentsOf: added)
        for (offset, page) in added.enumerated() {
            elapsedByIndex[start + offset] = page.initialElapsedSec
        }
        guard isViewLoaded else { return }
        collectionView.insertItems(at: (start..<pages.count).map { IndexPath(item: $0, section: 0) })
    }

    func toggleCleanScreen() {
        isCleanScreen.toggle()
        updateCleanScreenChrome(animated: true)
        for case let cell as ShortFeedCell in collectionView.visibleCells {
            cell.setCleanScreen(isCleanScreen, animated: true)
        }
        ToastPresenter.show(isCleanScreen ? "已开启清屏模式" : "已恢复界面覆盖层", in: self)
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black

        setupCollectionView()
        setupTopHUD()
        updateTopHUDForCurrentPage()
        updateCleanScreenChrome(animated: false)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLibraryDidChange),
            name: .myDouyinLibraryDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioDidChange),
            name: .myDouyinAudioDidChange,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsDidChange),
            name: .myDouyinSettingsDidChange,
            object: store
        )
        applyVideoGravity()
        loadBingeDetailIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        applyLayoutInsetsToVisibleCells()
        if pages.indices.contains(currentIndex) {
            store.recordHistory(pages[currentIndex].card)
        }
        if playingIndex == currentIndex {
            if pausedByIndex[currentIndex] != true { engine.play() }
        } else {
            startPlaybackIfVisible()
        }
        syncListenSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        engine.pause()
        syncListenSession()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Leaving for good (dismissed, or an embedded feed removed from its page): release the core session.
        if isBeingDismissed || isMovingFromParent || parent == nil && presentingViewController == nil {
            closePlayback()
            isListening = false
            engine.continuesInBackground = false
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutInsetsToVisibleCells()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let layout = collectionView.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let targetSize = collectionView.bounds.size
        if targetSize.width > 0 && targetSize.height > 0 {
            let sizeChanged = layout.itemSize != targetSize
            if sizeChanged {
                layout.itemSize = targetSize
                layout.invalidateLayout()
                applyVideoGravity()
            }
            if sizeChanged || needsScrollToCurrentPage {
                needsScrollToCurrentPage = false
                let targetOffset = CGPoint(x: 0, y: CGFloat(currentIndex) * targetSize.height)
                if abs(collectionView.contentOffset.y - targetOffset.y) > 0.5 || abs(collectionView.contentOffset.x - targetOffset.x) > 0.5 {
                    collectionView.setContentOffset(targetOffset, animated: false)
                }
            }
        }
        applyLayoutInsetsToVisibleCells()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let savedIndex = currentIndex
        coordinator.animate { _ in
            self.view.layoutIfNeeded()
            let targetSize = self.collectionView.bounds.size
            guard targetSize.width > 0 && targetSize.height > 0 else { return }
            if let layout = self.collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
                layout.itemSize = targetSize
                layout.invalidateLayout()
            }
            self.collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(savedIndex) * targetSize.height), animated: false)
            self.applyLayoutInsetsToVisibleCells()
        }
    }

    // MARK: - Data Preparation

    private func configureData(items: [MediaCard], kind: SwipeFeedKind, startIndex: Int) {
        switch kind {
        case .shortVideo:
            let sourceItems = items.isEmpty
                ? store.repository.feed(mode: .douyin, channelId: "recommend", filterChip: nil).gridItems
                : items
            pages = sourceItems.map { .shortVideo($0) }
            currentIndex = min(max(0, startIndex), max(0, pages.count - 1))

        case .dramaRecommend:
            let sourceItems = items.isEmpty
                ? store.repository.feed(mode: .hongguo, channelId: "recommend", filterChip: nil).gridItems
                : items
            pages = sourceItems.map { .dramaRecommend($0) }
            currentIndex = min(max(0, startIndex), max(0, pages.count - 1))

        case .dramaBinge(let card, let detail, let startEpisode):
            let primaryRoute = detail.routes.first
            let rawEpisodes = primaryRoute?.episodes ?? []
            let episodes: [EpisodeItem] = rawEpisodes.isEmpty
                ? [EpisodeItem(index: 0, id: "ep-0", title: "第1集", durationSec: max(card.durationSec, 120), isCurrent: true, badge: "")]
                : rawEpisodes
            let total = max(card.totalEpisodes, episodes.count)
            let quality = primaryRoute?.qualityHint ?? "1080P"
            pages = episodes.map {
                .dramaBingeEpisode(card: card, detail: detail, episode: $0, totalEpisodes: total, routeQuality: quality)
            }
            currentIndex = min(max(0, startEpisode), max(0, pages.count - 1))
        }

        for (idx, page) in pages.enumerated() {
            elapsedByIndex[idx] = page.initialElapsedSec
        }
    }

    private var resolvedBottomInset: CGFloat {
        let safeBottom = view.safeAreaInsets.bottom
        let audioFloor: CGFloat = (embedded && store.activeAudio != nil) ? (safeBottom + 68) : safeBottom
        return max(audioFloor, bottomOverlayInset)
    }

    private func applyLayoutInsetsToVisibleCells() {
        guard isViewLoaded else { return }
        let bottom = resolvedBottomInset
        let leading = view.safeAreaInsets.left
        let trailing = view.safeAreaInsets.right
        for case let cell as ShortFeedCell in collectionView.visibleCells {
            cell.updateOverlayInsets(bottom: bottom, leading: leading, trailing: trailing)
        }
    }

    // MARK: - Setup UI

    private func setupCollectionView() {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsVerticalScrollIndicator = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ShortFeedCell.self, forCellWithReuseIdentifier: ShortFeedCell.reuseId)

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupTopHUD() {
        topScrimView.isUserInteractionEnabled = false
        topScrimView.isHidden = embedded
        topScrimView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topScrimView)

        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.isHidden = embedded
        view.addSubview(topBar)

        backButton.accessibilityLabel = "返回"
        backButton.addTarget(self, action: #selector(didTapBack), for: .touchUpInside)

        cleanScreenButton.accessibilityLabel = "切换清屏模式"
        cleanScreenButton.addTarget(self, action: #selector(didTapCleanScreen), for: .touchUpInside)

        // Mode pill (shortVideo / dramaRecommend modal presentation)
        centerModePill.translatesAutoresizingMaskIntoConstraints = false
        centerModePill.isUserInteractionEnabled = false

        centerModeIconView.contentMode = .scaleAspectFit
        centerModeIconView.applyContinuousCorners(4.5)
        centerModeIconView.clipsToBounds = true
        centerModeIconView.translatesAutoresizingMaskIntoConstraints = false

        centerModeTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        centerModeTitleLabel.textColor = .white
        centerModeTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        centerModePill.contentContainer.addSubview(centerModeIconView)
        centerModePill.contentContainer.addSubview(centerModeTitleLabel)

        // Unified frosted glass binge capsule: title | 第 X / Y 集 ⌄ (tappable to pick episode)
        centerBingePill.translatesAutoresizingMaskIntoConstraints = false
        centerBingePill.accessibilityLabel = "选集"
        centerBingePill.addTarget(self, action: #selector(didTapTopBingePill), for: .touchUpInside)

        centerDramaTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        centerDramaTitleLabel.textColor = .white
        centerDramaTitleLabel.lineBreakMode = .byTruncatingTail
        centerDramaTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        centerDramaTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        centerBingeDivider.backgroundColor = UIColor(white: 1.0, alpha: 0.32)
        centerBingeDivider.isUserInteractionEnabled = false
        centerBingeDivider.translatesAutoresizingMaskIntoConstraints = false

        centerEpisodeLabel.font = Theme.Font.tabularMeta(size: 12.5, weight: .medium)
        centerEpisodeLabel.textColor = UIColor(white: 1.0, alpha: 0.86)
        centerEpisodeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        centerEpisodeLabel.setContentHuggingPriority(.required, for: .horizontal)
        centerEpisodeLabel.translatesAutoresizingMaskIntoConstraints = false

        centerEpisodeChevron.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        )
        centerEpisodeChevron.tintColor = UIColor(white: 1.0, alpha: 0.62)
        centerEpisodeChevron.contentMode = .scaleAspectFit
        centerEpisodeChevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        centerEpisodeChevron.setContentHuggingPriority(.required, for: .horizontal)
        centerEpisodeChevron.translatesAutoresizingMaskIntoConstraints = false

        let bingeContent = centerBingePill.contentContainer
        bingeContent.addSubview(centerDramaTitleLabel)
        bingeContent.addSubview(centerBingeDivider)
        bingeContent.addSubview(centerEpisodeLabel)
        bingeContent.addSubview(centerEpisodeChevron)

        topBar.addSubview(backButton)
        topBar.addSubview(centerModePill)
        topBar.addSubview(centerBingePill)
        topBar.addSubview(cleanScreenButton)

        let hairline = 1.0 / max(traitCollection.displayScale, 1)
        NSLayoutConstraint.activate([
            topScrimView.topAnchor.constraint(equalTo: view.topAnchor),
            topScrimView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topScrimView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topScrimView.bottomAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 38),

            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.lg),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.lg),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 38),
            backButton.heightAnchor.constraint(equalToConstant: 38),

            cleanScreenButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            cleanScreenButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            cleanScreenButton.widthAnchor.constraint(equalToConstant: 38),
            cleanScreenButton.heightAnchor.constraint(equalToConstant: 38),

            centerModePill.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            centerModePill.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            centerModePill.heightAnchor.constraint(equalToConstant: 36),
            centerModePill.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 10),
            centerModePill.trailingAnchor.constraint(lessThanOrEqualTo: cleanScreenButton.leadingAnchor, constant: -10),

            centerModeIconView.leadingAnchor.constraint(equalTo: centerModePill.contentContainer.leadingAnchor, constant: 8),
            centerModeIconView.centerYAnchor.constraint(equalTo: centerModePill.contentContainer.centerYAnchor),
            centerModeIconView.widthAnchor.constraint(equalToConstant: 18),
            centerModeIconView.heightAnchor.constraint(equalToConstant: 18),

            centerModeTitleLabel.leadingAnchor.constraint(equalTo: centerModeIconView.trailingAnchor, constant: 7),
            centerModeTitleLabel.trailingAnchor.constraint(equalTo: centerModePill.contentContainer.trailingAnchor, constant: -13),
            centerModeTitleLabel.centerYAnchor.constraint(equalTo: centerModePill.contentContainer.centerYAnchor),

            centerBingePill.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            centerBingePill.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            centerBingePill.heightAnchor.constraint(equalToConstant: 36),
            centerBingePill.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 10),
            centerBingePill.trailingAnchor.constraint(lessThanOrEqualTo: cleanScreenButton.leadingAnchor, constant: -10),

            centerDramaTitleLabel.leadingAnchor.constraint(equalTo: bingeContent.leadingAnchor, constant: 14),
            centerDramaTitleLabel.centerYAnchor.constraint(equalTo: bingeContent.centerYAnchor),

            centerBingeDivider.leadingAnchor.constraint(equalTo: centerDramaTitleLabel.trailingAnchor, constant: 8),
            centerBingeDivider.centerYAnchor.constraint(equalTo: bingeContent.centerYAnchor),
            centerBingeDivider.widthAnchor.constraint(equalToConstant: hairline),
            centerBingeDivider.heightAnchor.constraint(equalToConstant: 12),

            centerEpisodeLabel.leadingAnchor.constraint(equalTo: centerBingeDivider.trailingAnchor, constant: 8),
            centerEpisodeLabel.centerYAnchor.constraint(equalTo: bingeContent.centerYAnchor),

            centerEpisodeChevron.leadingAnchor.constraint(equalTo: centerEpisodeLabel.trailingAnchor, constant: 4),
            centerEpisodeChevron.trailingAnchor.constraint(equalTo: bingeContent.trailingAnchor, constant: -12),
            centerEpisodeChevron.centerYAnchor.constraint(equalTo: bingeContent.centerYAnchor),
        ])
    }

    private func updateTopHUDForCurrentPage() {
        guard !embedded, pages.indices.contains(currentIndex) else { return }
        switch pages[currentIndex] {
        case .shortVideo(let card):
            centerModePill.isHidden = false
            centerBingePill.isHidden = true
            centerModeIconView.image = UIImage(named: card.source.iconAssetName)
            let suffix = card.source == .tiktok ? "For You" : "推荐"
            centerModeTitleLabel.text = "\(card.source.label) · \(suffix)"

        case .dramaRecommend(let card):
            centerModePill.isHidden = false
            centerBingePill.isHidden = true
            centerModeIconView.image = UIImage(named: card.source.iconAssetName)
            centerModeTitleLabel.text = "\(card.source.label) · 刷剧"

        case .dramaBingeEpisode(let card, _, let episode, let totalEpisodes, _):
            centerModePill.isHidden = true
            centerBingePill.isHidden = false
            centerDramaTitleLabel.text = card.title
            centerEpisodeLabel.text = "第 \(episode.index + 1) / \(totalEpisodes) 集"
        }
    }

    private func updateCleanScreenChrome(animated: Bool) {
        guard !embedded else { return }
        cleanScreenButton.setSymbol(isCleanScreen ? "eye.slash" : "eye", active: isCleanScreen)

        let apply = {
            self.topScrimView.alpha = self.isCleanScreen ? 0 : 1
            self.centerModePill.alpha = self.isCleanScreen ? 0 : 1
            self.centerBingePill.alpha = self.isCleanScreen ? 0 : 1
            self.backButton.alpha = self.isCleanScreen ? 0.55 : 1
        }
        if animated {
            UIView.animate(withDuration: 0.22, animations: apply)
        } else {
            apply()
        }
    }

    // MARK: - Playback

    private var activeCell: ShortFeedCell? {
        collectionView.cellForItem(at: IndexPath(item: currentIndex, section: 0)) as? ShortFeedCell
    }

    private func playbackRequest(for page: PageItem) -> PlaybackRequest {
        switch page {
        case .shortVideo(let card), .dramaRecommend(let card):
            return PlaybackRequest(card: card)
        case .dramaBingeEpisode(let card, let detail, let episode, _, _):
            return PlaybackRequest(card: card, routeId: detail.routes.first?.id ?? "", episodeIndex: episode.index, episodeId: episode.id)
        }
    }

    /// Plays the current page when the feed is on screen and that page is not already playing.
    private func startPlaybackIfVisible() {
        guard isViewLoaded, isVisible, !isAwaitingBingeDetail, pages.indices.contains(currentIndex) else { return }
        guard playingIndex != currentIndex else { return }
        playingIndex = currentIndex
        subtitleTask?.cancel()
        subtitleTrack = nil
        loadedSubtitleSession = ""
        let page = pages[currentIndex]
        let resume = page.initialElapsedSec > 0 ? page.initialElapsedSec : nil
        pausedByIndex[currentIndex] = false
        applyVideoGravity()
        engine.open(playbackRequest(for: page), startAt: resume)
        mountPlayerInActiveCell()
        requestMoreIfNeeded()
    }

    private func mountPlayerInActiveCell() {
        guard playingIndex == currentIndex, let cell = activeCell else { return }
        cell.mountPlayer(engine.videoView)
        playbackStateChanged(engine.state)
    }

    private func closePlayback() {
        engine.close()
        playingIndex = nil
        subtitleTask?.cancel()
    }

    private func playbackStateChanged(_ state: PlaybackState) {
        guard let index = playingIndex else { return }
        if let session = state.session {
            let card = pages.indices.contains(index) ? pages[index].card : session.card
            if actionsById[card.id] == nil {
                actionsById[card.id] = session.actions
                if index == currentIndex, pages.indices.contains(index), case .shortVideo = pages[index] {
                    activeCell?.updateCounts(from: session.actions)
                }
            }
            loadSubtitlesIfNeeded(session)
        }
        if state.currentSec > 0 { elapsedByIndex[index] = Int(state.currentSec) }
        if state.videoSize.width > 0, state.videoSize.height > 0 {
            applyVideoGravity(videoSize: state.videoSize)
        }
        guard index == currentIndex, let cell = activeCell else { return }
        let duration = state.durationSec > 0 ? Int(state.durationSec) : pages[index].durationSec
        cell.updatePlaybackTime(elapsed: Int(state.currentSec), duration: duration)
        cell.setVideoReady(state.isReadyForDisplay)
        cell.setBuffering(state.isLoading || state.isBuffering)
        cell.showError(state.errorMessage)
        cell.setPaused(!state.isPlaying && state.errorMessage == nil && !state.isLoading)
        let cue = store.settings.subtitlesEnabled ? subtitleTrack?.cue(at: state.currentSec) : nil
        cell.showSubtitle(primary: cue?.primaryText, secondary: store.settings.subtitlesBilingual ? cue?.secondaryText : nil)
        updateNowPlaying(state, duration: duration)
    }

    // MARK: - 听抖音

    private static func listenTitle(for card: MediaCard) -> String? {
        guard !card.isLive else { return nil }
        switch card.source {
        case .douyin: return "听抖音"
        case .tiktok: return "听音频"
        default: return nil
        }
    }

    private func toggleListening(title: String) {
        isListening.toggle()
        engine.continuesInBackground = isListening
        for case let cell as ShortFeedCell in collectionView.visibleCells {
            guard let index = collectionView.indexPath(for: cell)?.item, pages.indices.contains(index),
                  case .shortVideo(let card) = pages[index], let cardTitle = Self.listenTitle(for: card) else { continue }
            cell.setListening(isListening, title: cardTitle)
        }
        syncListenSession()
        ToastPresenter.show(isListening ? "\(title)：锁屏或切到后台也会继续播放，播完接着下一条" : "已关闭\(title)", in: self)
    }

    /// The lock screen speaks for the feed while it listens and is on screen.
    private func syncListenSession() {
        let wanted = isListening && isVisible
        if wanted, listenSession == nil {
            listenSession = FeedListenSession(commands: .init(
                play: { [weak self] in self?.setPausedFromRemote(false) },
                pause: { [weak self] in self?.setPausedFromRemote(true) },
                next: { [weak self] in self?.stepFromRemote(1) ?? false },
                previous: { [weak self] in self?.stepFromRemote(-1) ?? false }
            ))
            nowPlayingKey = ""
            listenSession?.claim()
            if isViewLoaded { playbackStateChanged(engine.state) }
        } else if !wanted, let listenSession {
            listenSession.end()
            self.listenSession = nil
        }
    }

    private func updateNowPlaying(_ state: PlaybackState, duration: Int) {
        guard let listenSession, let session = state.session, pages.indices.contains(currentIndex) else { return }
        let key = "\(session.sessionId)|\(state.isPlaying)|\(duration)"
        guard key != nowPlayingKey else { return }
        if state.isPlaying, !nowPlayingKey.hasPrefix(session.sessionId + "|") {
            listenSession.claim()
        }
        nowPlayingKey = key
        listenSession.update(card: pages[currentIndex].card, durationSec: Double(duration), elapsedSec: state.currentSec, isPlaying: state.isPlaying)
    }

    private func setPausedFromRemote(_ paused: Bool) {
        pausedByIndex[currentIndex] = paused
        paused ? engine.pause() : engine.play()
        activeCell?.setPaused(paused)
    }

    private func stepFromRemote(_ delta: Int) -> Bool {
        let target = currentIndex + delta
        guard pages.indices.contains(target) else { return false }
        scrollToPage(target, animated: false)
        return true
    }

    private func loadSubtitlesIfNeeded(_ session: PlaySessionData) {
        guard loadedSubtitleSession != session.sessionId else { return }
        loadedSubtitleSession = session.sessionId
        guard store.settings.subtitlesEnabled, let client = store.coreClient,
              let item = SubtitleLoader.preferredTrack(in: session.subtitles, bilingual: store.settings.subtitlesBilingual) else { return }
        subtitleTask = Task { [weak self] in
            let track = try? await SubtitleLoader.load(item, client: client)
            guard let self, self.loadedSubtitleSession == session.sessionId else { return }
            self.subtitleTrack = track
        }
    }

    private func playbackEnded() {
        if case .dramaBinge = kind, store.settings.autoplayNext, currentIndex + 1 < pages.count {
            scrollToPage(currentIndex + 1, animated: true)
            return
        }
        if isListening, pages.indices.contains(currentIndex), case .shortVideo = pages[currentIndex], currentIndex + 1 < pages.count {
            scrollToPage(currentIndex + 1, animated: UIApplication.shared.applicationState == .active)
            return
        }
        // Short videos and the drama recommend feed loop like the apps they come from.
        engine.seek(to: 0)
        engine.play()
    }

    /// Asks the owner for more once the user is within two pages of the end.
    private func requestMoreIfNeeded() {
        if case .dramaBinge = kind { return }
        guard currentIndex >= pages.count - 2, requestedMoreAtCount != pages.count else { return }
        requestedMoreAtCount = pages.count
        onNeedMoreItems?()
    }

    /// A binge from the catalogue has sample episodes: with a core, fetch the real ones first.
    private func loadBingeDetailIfNeeded() {
        guard case .dramaBinge(let card, let detail, let startEpisode) = kind,
              let repository = store.coreRepository,
              detail.routes.isEmpty || card.rawSourceID != nil else { return }
        isAwaitingBingeDetail = true
        Task { [weak self] in
            let real = try? await repository.detail(for: card)
            guard let self, case .dramaBinge(let current, _, _) = self.kind, current == card else { return }
            self.isAwaitingBingeDetail = false
            if let real, !(real.routes.first?.episodes.isEmpty ?? true) {
                let episode = startEpisode == 0 && real.resumeEpisodeIndex > 0 ? real.resumeEpisodeIndex : startEpisode
                self.kind = .dramaBinge(card: card, detail: real, startEpisode: episode)
                self.configureData(items: [card], kind: self.kind, startIndex: episode)
                self.collectionView.reloadData()
                self.needsScrollToCurrentPage = true
                self.view.setNeedsLayout()
                self.updateTopHUDForCurrentPage()
            }
            self.startPlaybackIfVisible()
        }
    }

    private func applyVideoGravity(videoSize: CGSize? = nil) {
        switch store.settings.shortVideoScale {
        case .cropZoom:
            engine.setVideoGravity(.resizeAspectFill)
        case .stretchFill:
            engine.setVideoGravity(.resize)
        case .fitCenter, .fitTop:
            // On portrait phones (19.5:9), vertical 9:16 short videos & dramas should fill edge-to-edge
            // without thick top/bottom letterbox bars (matching Douyin & Hongguo); landscape clips stay fitted.
            let isPortraitViewport = view.bounds.height == 0 || view.bounds.height >= view.bounds.width
            let size = videoSize ?? engine.state.videoSize
            let isVerticalVideo: Bool
            if size.width > 0 && size.height > 0 {
                isVerticalVideo = size.height > size.width
            } else if pages.indices.contains(currentIndex) {
                let card = pages[currentIndex].card
                isVerticalVideo = card.isVertical || card.source == .hongguo || card.aspect == .vertical
            } else {
                isVerticalVideo = false
            }
            engine.setVideoGravity(isPortraitViewport && isVerticalVideo ? .resizeAspectFill : .resizeAspect)
        }
    }

    private func scrollToPage(_ targetIndex: Int, animated: Bool) {
        let clamped = min(max(0, targetIndex), max(0, pages.count - 1))
        let h = collectionView.bounds.height
        guard h > 0 else {
            currentIndex = clamped
            needsScrollToCurrentPage = true
            updateTopHUDForCurrentPage()
            return
        }
        collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(clamped) * h), animated: animated)
        activatePage(clamped)
    }

    /// Makes `index` the watched page: its card goes into history and its stream starts.
    private func activatePage(_ index: Int) {
        guard index != currentIndex || playingIndex != index else { return }
        currentIndex = index
        pausedByIndex[index] = false
        updateTopHUDForCurrentPage()
        if pages.indices.contains(index) {
            store.recordHistory(pages[index].card)
        }
        startPlaybackIfVisible()
    }

    // MARK: - Interactions

    /// Sends `action` to the core; without a session for this card the local fallback runs instead.
    private func interact(_ action: PlayAction, card: MediaCard, fallback: () -> Void, apply: @escaping (PlayActionState) -> Void) {
        guard let client = store.coreClient, let actions = actionsById[card.id] else {
            fallback()
            return
        }
        let on = action.on(from: actions)
        Task { [weak self] in
            do {
                let updated = try await PlaybackEngine.interact(action, on: on, card: card, client: client)
                guard let self else { return }
                self.actionsById[card.id] = updated
                apply(updated)
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: card.source), in: self)
            }
        }
    }

    // MARK: - Actions

    @objc private func didTapBack() {
        closePlayback()
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func didTapCleanScreen() {
        toggleCleanScreen()
    }

    @objc private func didTapTopBingePill() {
        guard pages.indices.contains(currentIndex),
              case .dramaBingeEpisode(let card, let detail, let episode, _, _) = pages[currentIndex] else { return }
        presentEpisodeSheet(for: card, detail: detail, activeEpisodeIndex: episode.index) { [weak self] pickedIndex in
            self?.scrollToPage(pickedIndex, animated: true)
        }
    }

    @objc private func handleLibraryDidChange() {
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard pages.indices.contains(indexPath.item),
                  let cell = collectionView.cellForItem(at: indexPath) as? ShortFeedCell else { continue }
            let page = pages[indexPath.item]
            let collected = store.isCollected(page.card)
            switch page {
            case .shortVideo:
                cell.updateCollected(collected)
            case .dramaRecommend, .dramaBingeEpisode:
                cell.updateDramaTracked(collected)
            }
        }
    }

    @objc private func handleAudioDidChange() {
        applyLayoutInsetsToVisibleCells()
    }

    @objc private func handleSettingsDidChange() {
        applyVideoGravity()
        engine.applyVolume()
    }

    /// The share rail button: share, or queue the video (or drama episode) for offline viewing.
    /// A live room or the demo catalogue only shares.
    private func presentShareActions(_ page: PageItem, from sourceView: UIView) {
        let card = page.card
        guard !card.isLive, !store.usesMockData else {
            sharePage(page, from: sourceView)
            return
        }
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "分享", style: .default) { [weak self] _ in
            self?.sharePage(page, from: sourceView)
        })
        sheet.addAction(UIAlertAction(title: "离线下载", style: .default) { [weak self] _ in
            self?.download(page)
        })
        if case .shortVideo = page, let actions = actionsById[card.id], PlayAction.dislike.isOffered(by: actions, source: card.source) {
            sheet.addAction(UIAlertAction(title: "不感兴趣", style: .destructive) { [weak self] _ in
                self?.interact(.dislike, card: card, fallback: {}) { [weak self] _ in
                    guard let self else { return }
                    self.dropPage(of: card)
                    ToastPresenter.show(PlayAction.dislike.toast(on: true), in: self)
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        sheet.popoverPresentationController?.sourceView = sourceView
        sheet.popoverPresentationController?.sourceRect = sourceView.bounds
        present(sheet, animated: true)
    }

    /// Takes the card's page out of the feed; the page after it slides into place and plays.
    private func dropPage(of card: MediaCard) {
        guard let index = pages.firstIndex(where: { $0.card.id == card.id }) else { return }
        func shifted<V>(_ byIndex: [Int: V]) -> [Int: V] {
            Dictionary(uniqueKeysWithValues: byIndex.compactMap { key, value in
                key == index ? nil : (key > index ? key - 1 : key, value)
            })
        }
        pages.remove(at: index)
        pausedByIndex = shifted(pausedByIndex)
        elapsedByIndex = shifted(elapsedByIndex)
        actionsById[card.id] = nil
        if playingIndex == index {
            closePlayback()
        } else if let playing = playingIndex, playing > index {
            playingIndex = playing - 1
        }
        if currentIndex > index { currentIndex -= 1 }
        currentIndex = min(currentIndex, max(0, pages.count - 1))
        onDropItem?(card)
        collectionView.reloadData()
        collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(currentIndex) * collectionView.bounds.height), animated: false)
        updateTopHUDForCurrentPage()
        startPlaybackIfVisible()
        requestMoreIfNeeded()
    }

    private func download(_ page: PageItem) {
        var episodeIndex = 0
        var episodeId = ""
        if case .dramaBingeEpisode(_, _, let episode, _, _) = page {
            episodeIndex = episode.index
            episodeId = episode.id
        }
        let card = page.card
        Task { [weak self] in
            do {
                try await self?.store.enqueueDownload(for: card, episodeIndex: episodeIndex, episodeId: episodeId)
                guard let self else { return }
                ToastPresenter.show("已加入离线下载", in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show("下载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    private func sharePage(_ page: PageItem, from sourceView: UIView) {
        let card = page.card
        let text: String
        switch page {
        case .shortVideo:
            text = "\(card.title) — @\(card.author) (\(card.source.label))"
        case .dramaRecommend:
            text = "《\(card.title)》全 \(max(card.totalEpisodes, 1)) 集 · \(card.source.label)"
        case .dramaBingeEpisode(_, _, let episode, let totalEpisodes, _):
            text = "《\(card.title)》\(episode.title) / 全 \(totalEpisodes) 集 · \(card.source.label)"
        }
        let activity = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = sourceView
        activity.popoverPresentationController?.sourceRect = sourceView.bounds
        present(activity, animated: true)
    }

    private func presentEpisodeSheet(for card: MediaCard, detail: MediaDetailData, activeEpisodeIndex: Int, onPick: @escaping (Int) -> Void) {
        let sheetVC = DramaEpisodeSheetController(
            card: card,
            detail: detail,
            currentEpisodeIndex: activeEpisodeIndex,
            accent: Theme.accent(for: card.source),
            onSelectEpisode: onPick
        )
        if let sheet = sheetVC.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Radius.sheet
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        present(sheetVC, animated: true)
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension ShortFeedViewController: UICollectionViewDataSource, UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        pages.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ShortFeedCell.reuseId,
            for: indexPath
        ) as! ShortFeedCell

        let index = indexPath.item
        let page = pages[index]
        let card = page.card
        let paused = pausedByIndex[index] ?? false
        let elapsed = elapsedByIndex[index] ?? page.initialElapsedSec

        cell.updateOverlayInsets(
            bottom: resolvedBottomInset,
            leading: view.safeAreaInsets.left,
            trailing: view.safeAreaInsets.right
        )

        let actions = actionsById[card.id]
        switch page {
        case .shortVideo:
            let liked = actions?.liked ?? likedStateById[card.id] ?? false
            let likeDelta = actions == nil ? likeDeltaById[card.id] ?? 0 : 0
            let likeText = actions.map { MediaFormat.compactCount($0.likeCount) } ?? card.likeCountText
            let commentText = actions.map(ShortFeedCell.commentText) ?? card.commentCountText
            let listenTitle = Self.listenTitle(for: card)
            let collected = actions?.canCollect == true ? actions!.collected : store.isCollected(card)
            let followed = actions?.canFollow == true ? actions!.followed : followedAuthors.contains(card.authorId)
            let showBilingual = card.source == .tiktok && store.settings.subtitlesEnabled

            cell.configureShortVideo(
                card: card,
                liked: liked,
                likeDelta: likeDelta,
                likeText: likeText,
                commentText: commentText,
                listenTitle: listenTitle,
                isListening: isListening,
                collected: collected,
                followed: followed,
                isPaused: paused,
                elapsedSec: elapsed,
                isCleanScreen: isCleanScreen,
                showBilingualCaption: showBilingual
            )

            cell.onToggleLike = { [weak self, weak cell] forcedLike in
                guard let self else { return }
                if let actions = self.actionsById[card.id], forcedLike == true, actions.liked { return }
                self.interact(.like, card: card, fallback: {
                    let current = self.likedStateById[card.id] ?? false
                    let next = forcedLike ?? !current
                    if next != current {
                        self.likedStateById[card.id] = next
                        self.likeDeltaById[card.id] = (self.likeDeltaById[card.id] ?? 0) + (next ? 1 : -1)
                    }
                    cell?.updateLike(liked: next, baseText: card.likeCountText, delta: self.likeDeltaById[card.id] ?? 0)
                }, apply: { state in
                    cell?.updateLike(liked: state.liked, baseText: MediaFormat.compactCount(state.likeCount), delta: 0)
                })
            }
            cell.onOpenCreator = { [weak self] in
                guard let self else { return }
                self.router.openCreator(authorId: card.authorId, name: card.author, source: card.source, from: self)
            }
            cell.onToggleFollow = { [weak self, weak cell] in
                guard let self else { return }
                let localFollow = {
                    if self.followedAuthors.contains(card.authorId) {
                        self.followedAuthors.remove(card.authorId)
                        cell?.updateFollowed(false)
                        ToastPresenter.show("已取消关注 \(card.author)", in: self)
                    } else {
                        self.followedAuthors.insert(card.authorId)
                        cell?.updateFollowed(true)
                        ToastPresenter.show("已关注 \(card.author)", in: self)
                    }
                }
                guard self.actionsById[card.id]?.canFollow != false else {
                    localFollow()
                    return
                }
                self.interact(.follow, card: card, fallback: localFollow) { [weak self] state in
                    cell?.updateFollowed(state.followed)
                    ToastPresenter.show(state.followed ? "已关注 \(card.author)" : "已取消关注 \(card.author)", in: self)
                }
            }
            cell.onToggleCollect = { [weak self, weak cell] in
                guard let self else { return }
                self.toggleCollect(card: card, tracking: false) { cell?.updateCollected($0) }
            }
            cell.onOpenEpisodes = nil
            cell.onTapDramaBarPrimary = nil
            cell.onOpenDetail = nil

        case .dramaRecommend:
            let tracked = actions?.canCollect == true ? actions!.collected : store.isCollected(card)
            cell.configureDramaRecommend(
                card: card,
                tracked: tracked,
                isPaused: paused,
                elapsedSec: elapsed,
                isCleanScreen: isCleanScreen
            )

            cell.onToggleLike = { [weak self, weak cell] forcedLike in
                guard let self else { return }
                if forcedLike == true, self.isTracked(card) {
                    cell?.updateDramaTracked(true)
                    return
                }
                self.toggleCollect(card: card, tracking: true) { cell?.updateDramaTracked($0) }
            }
            cell.onOpenCreator = nil
            cell.onToggleFollow = nil
            cell.onToggleCollect = nil
            cell.onOpenEpisodes = { [weak self] in
                guard let self else { return }
                self.withDetail(for: card) { [weak self] detail in
                    guard let self else { return }
                    self.presentEpisodeSheet(for: card, detail: detail, activeEpisodeIndex: 0) { [weak self] pickedEpisode in
                        guard let self else { return }
                        self.router.openDramaBinge(card: card, episodeIndex: pickedEpisode, from: self)
                    }
                }
            }
            cell.onTapDramaBarPrimary = { [weak self] in
                guard let self else { return }
                self.router.openDramaBinge(card: card, episodeIndex: card.startEpisodeIndex, from: self)
            }
            cell.onOpenDetail = { [weak self] in
                guard let self else { return }
                self.router.openDetail(for: card, from: self)
            }

        case .dramaBingeEpisode(_, let detail, let episode, let totalEpisodes, let routeQuality):
            let tracked = actions?.canCollect == true ? actions!.collected : store.isCollected(card)
            cell.configureDramaBinge(
                card: card,
                episode: episode,
                totalEpisodes: totalEpisodes,
                routeQuality: routeQuality,
                tracked: tracked,
                isPaused: paused,
                elapsedSec: elapsed,
                isCleanScreen: isCleanScreen
            )

            cell.onToggleLike = { [weak self, weak cell] forcedLike in
                guard let self else { return }
                if forcedLike == true, self.isTracked(card) {
                    cell?.updateDramaTracked(true)
                    return
                }
                self.toggleCollect(card: card, tracking: true) { cell?.updateDramaTracked($0) }
            }
            cell.onOpenCreator = nil
            cell.onToggleFollow = nil
            cell.onToggleCollect = nil
            let openSheetAction: () -> Void = { [weak self] in
                guard let self else { return }
                self.presentEpisodeSheet(for: card, detail: detail, activeEpisodeIndex: episode.index) { [weak self] pickedEpisode in
                    self?.scrollToPage(pickedEpisode, animated: true)
                }
            }
            cell.onOpenEpisodes = openSheetAction
            cell.onTapDramaBarPrimary = openSheetAction
            cell.onOpenDetail = { [weak self] in
                guard let self else { return }
                self.router.openDetail(for: card, from: self)
            }
        }

        cell.onTogglePause = { [weak self] nowPaused in
            guard let self else { return }
            self.pausedByIndex[index] = nowPaused
            guard index == self.playingIndex else { return }
            nowPaused ? self.engine.pause() : self.engine.play()
        }
        cell.onRetry = { [weak self] in
            guard let self, index == self.playingIndex else { return }
            self.engine.retry()
        }
        cell.onOpenComments = { [weak self] in
            guard let self else { return }
            self.router.openComments(for: card, from: self)
        }
        cell.onShare = { [weak self] anchorView in
            self?.presentShareActions(page, from: anchorView)
        }
        cell.onToggleListen = { [weak self] in
            guard let title = Self.listenTitle(for: card) else { return }
            self?.toggleListening(title: title)
        }
        cell.onSeek = { [weak self] newSeconds in
            guard let self else { return }
            self.elapsedByIndex[index] = newSeconds
            if index == self.playingIndex { self.engine.seek(to: Double(newSeconds)) }
        }

        if index == playingIndex {
            cell.mountPlayer(engine.videoView)
        }
        return cell
    }

    private func isTracked(_ card: MediaCard) -> Bool {
        if let actions = actionsById[card.id], actions.canCollect { return actions.collected }
        return store.isCollected(card)
    }

    /// Collect (or 追剧 when `tracking`) through the core when the session allows it, else the local library.
    private func toggleCollect(card: MediaCard, tracking: Bool, update: @escaping (Bool) -> Void) {
        let onText = tracking ? "已加入追剧" : "已加入收藏"
        let offText = tracking ? "已取消追剧" : "已取消收藏"
        let local = {
            let now = self.store.toggleCollection(card)
            update(now)
            ToastPresenter.show(now ? onText : offText, in: self)
        }
        guard actionsById[card.id]?.canCollect == true else {
            local()
            return
        }
        interact(.collect, card: card, fallback: local) { [weak self] state in
            update(state.collected)
            ToastPresenter.show(state.collected ? onText : offText, in: self)
        }
    }

    /// The card's episodes: the core's detail when it is running, else the catalogue's.
    private func withDetail(for card: MediaCard, then present: @escaping (MediaDetailData) -> Void) {
        guard let repository = store.coreRepository else {
            present(store.repository.detail(for: card))
            return
        }
        Task { [weak self] in
            do {
                present(try await repository.detail(for: card))
            } catch {
                guard let self else { return }
                ToastPresenter.show("选集加载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        syncActivePage()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            syncActivePage()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        syncActivePage()
    }

    private func syncActivePage() {
        let h = collectionView.bounds.height
        guard h > 0 else { return }
        let page = Int(round(collectionView.contentOffset.y / h))
        let clamped = min(max(0, page), max(0, pages.count - 1))
        if clamped != currentIndex {
            activatePage(clamped)
        }
    }
}

// MARK: - Full-Screen Vertical Swipe Cell

@MainActor
private final class ShortFeedCell: UICollectionViewCell {
    static let reuseId = "ShortFeedCell"

    var onTogglePause: ((Bool) -> Void)?
    var onToggleLike: ((Bool?) -> Void)?
    var onOpenCreator: (() -> Void)?
    var onToggleFollow: (() -> Void)?
    var onOpenComments: (() -> Void)?
    var onToggleCollect: (() -> Void)?
    var onOpenEpisodes: (() -> Void)?
    var onTapDramaBarPrimary: (() -> Void)?
    var onOpenDetail: (() -> Void)?
    var onShare: ((UIView) -> Void)?
    var onToggleListen: (() -> Void)?
    var onSeek: ((Int) -> Void)?
    var onRetry: (() -> Void)?

    // Stage
    private let stageArtwork = MediaArtworkView()
    /// Holds the feed's `PlayerVideoView` while this cell is the page being watched.
    private let playerHost = UIView()
    private let bufferingSpinner = UIActivityIndicatorView(style: .large)
    private let errorStack = UIStackView()
    private let errorLabel = UILabel()
    private let ambientPulseView = UIView()
    private let topVignette = CAGradientLayer()
    private let bottomVignette = CAGradientLayer()
    private let pauseIndicator = UIImageView()

    // Bilingual subtitle overlay (TikTok)
    private let subtitleContainer = UIView()
    private let subtitleZhLabel = UILabel()
    private let subtitleEnLabel = UILabel()

    // Overlay container (faded in Clean-Screen mode)
    private let overlayContainer = ShortFeedPassThroughView()

    // Right vertical borderless action rail
    private let rightRail = UIStackView()
    private let avatarContainer = UIView()
    private let avatarButton = UIControl()
    private let avatarView = AvatarBadgeView()
    private let followDotButton = UIButton(type: .system)

    private let likeItemStack = UIStackView()
    private let likeButton = ShortRailActionButton(type: .system)
    private let likeCountLabel = UILabel()

    private let commentItemStack = UIStackView()
    private let commentButton = ShortRailActionButton(type: .system)
    private let commentCountLabel = UILabel()

    private let collectItemStack = UIStackView()
    private let collectButton = ShortRailActionButton(type: .system)
    private let collectCountLabel = UILabel()

    private let episodesItemStack = UIStackView()
    private let episodesButton = ShortRailActionButton(type: .system)
    private let episodesLabel = UILabel()

    private let shareItemStack = UIStackView()
    private let shareButton = ShortRailActionButton(type: .system)
    private let shareCountLabel = UILabel()

    private let listenItemStack = UIStackView()
    private let listenButton = ShortRailActionButton(type: .system)
    private let listenLabel = UILabel()
    /// Over the cover while the feed listens: the picture gives way, the sound goes on.
    private let listeningBadge = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let listeningBadgeLabel = UILabel()
    private var isListening = false
    private var isVideoReady = false

    // Bottom-left metadata
    private let metaStack = UIStackView()
    private let authorButton = UIButton(type: .system)
    private let dramaBadgePill = UIView()
    private let dramaBadgeDot = UIView()
    private let dramaBadgeLabel = UILabel()
    private let dramaTitleLabel = UILabel()
    private let captionLabel = UILabel()
    private let audioMetaLabel = UILabel()

    // Bottom sleek translucent drama bar (dramaRecommend & dramaBinge)
    private let dramaBar = UIView()
    private let dramaBarPrimaryButton = UIButton(type: .system)
    private let dramaBarDivider = UIView()
    private let dramaBarDetailButton = UIButton(type: .system)

    // Bottom hairline scrubber + tabular clock
    private let scrubberContainer = UIView()
    private let hairlineScrubber = HairlineScrubberView()
    private let timeLabel = UILabel()

    // Dynamic layout constraints
    private var scrubberBottomConstraint: NSLayoutConstraint!
    private var scrubberLeadingConstraint: NSLayoutConstraint!
    private var scrubberTrailingConstraint: NSLayoutConstraint!
    private var dramaBarLeadingConstraint: NSLayoutConstraint!
    private var dramaBarTrailingConstraint: NSLayoutConstraint!
    private var metaLeadingConstraint: NSLayoutConstraint!
    private var railTrailingConstraint: NSLayoutConstraint!
    private var metaBottomToScrubber: NSLayoutConstraint!
    private var metaBottomToDramaBar: NSLayoutConstraint!
    private var railBottomToScrubber: NSLayoutConstraint!
    private var railBottomToDramaBar: NSLayoutConstraint!

    private var isPaused = false
    private var isCaptionExpanded = false
    private var collapsedCaptionLines = 2
    private var isScrubbing = false
    private var totalDurationSec: Int = 60
    private var currentAccent: UIColor = Theme.accent(for: .douyin)

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let h = contentView.bounds.height
        topVignette.frame = CGRect(x: 0, y: 0, width: w, height: h * 0.22)
        bottomVignette.frame = CGRect(x: 0, y: h * 0.48, width: w, height: h * 0.52)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isCaptionExpanded = false
        captionLabel.numberOfLines = 2
        ambientPulseView.layer.removeAllAnimations()
        playerHost.subviews.forEach { $0.removeFromSuperview() }
        setVideoReady(false)
        setBuffering(false)
        showError(nil)
        showSubtitle(primary: nil, secondary: nil)
    }

    // MARK: - Player

    func mountPlayer(_ videoView: UIView) {
        guard videoView.superview !== playerHost else { return }
        videoView.removeFromSuperview()
        videoView.frame = playerHost.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerHost.addSubview(videoView)
    }

    /// The cover stays up until the first video frame is on screen, and while the feed listens.
    func setVideoReady(_ ready: Bool) {
        isVideoReady = ready
        let coverAlpha: CGFloat = ready && !playerHost.subviews.isEmpty && !isListening ? 0 : 1
        guard stageArtwork.alpha != coverAlpha else { return }
        UIView.animate(withDuration: 0.2) {
            self.stageArtwork.alpha = coverAlpha
            self.ambientPulseView.alpha = coverAlpha
        }
    }

    func setBuffering(_ buffering: Bool) {
        buffering ? bufferingSpinner.startAnimating() : bufferingSpinner.stopAnimating()
    }

    func showError(_ message: String?) {
        errorStack.isHidden = message == nil
        errorLabel.text = message
    }

    /// Mirrors the player's state when it pauses or resumes on its own.
    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        updatePauseVisual(animated: true)
    }

    func showSubtitle(primary: String?, secondary: String?) {
        subtitleContainer.isHidden = primary == nil
        subtitleZhLabel.text = primary
        subtitleEnLabel.text = secondary
        subtitleEnLabel.isHidden = secondary == nil
    }

    @objc private func didTapRetry() {
        onRetry?()
    }

    // MARK: - Setup

    private func setup() {
        contentView.backgroundColor = .black

        stageArtwork.applyContinuousCorners(0)
        stageArtwork.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stageArtwork)

        playerHost.isUserInteractionEnabled = false
        playerHost.frame = contentView.bounds
        playerHost.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.insertSubview(playerHost, belowSubview: stageArtwork)

        let badgeIcon = UIImageView(image: UIImage(systemName: "headphones", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
        badgeIcon.tintColor = .white
        listeningBadgeLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        listeningBadgeLabel.textColor = .white
        let badgeStack = UIStackView(arrangedSubviews: [badgeIcon, listeningBadgeLabel])
        badgeStack.spacing = 6
        badgeStack.alignment = .center
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        listeningBadge.contentView.addSubview(badgeStack)
        listeningBadge.layer.cornerRadius = 18
        listeningBadge.clipsToBounds = true
        listeningBadge.isHidden = true
        listeningBadge.isUserInteractionEnabled = false
        listeningBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(listeningBadge)
        NSLayoutConstraint.activate([
            badgeStack.leadingAnchor.constraint(equalTo: listeningBadge.contentView.leadingAnchor, constant: 14),
            badgeStack.trailingAnchor.constraint(equalTo: listeningBadge.contentView.trailingAnchor, constant: -14),
            badgeStack.centerYAnchor.constraint(equalTo: listeningBadge.contentView.centerYAnchor),
            listeningBadge.heightAnchor.constraint(equalToConstant: 36),
            listeningBadge.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            listeningBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: 64),
        ])

        bufferingSpinner.color = UIColor(white: 1, alpha: 0.85)
        bufferingSpinner.hidesWhenStopped = true
        bufferingSpinner.translatesAutoresizingMaskIntoConstraints = false

        errorLabel.font = .systemFont(ofSize: 14, weight: .medium)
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
        errorStack.spacing = 12
        errorStack.isHidden = true
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.translatesAutoresizingMaskIntoConstraints = false

        ambientPulseView.isUserInteractionEnabled = false
        ambientPulseView.backgroundColor = UIColor(white: 1.0, alpha: 0.035)
        ambientPulseView.layer.cornerRadius = 150
        ambientPulseView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(ambientPulseView)

        topVignette.colors = [
            UIColor(white: 0, alpha: 0.44).cgColor,
            UIColor.clear.cgColor,
        ]
        topVignette.locations = [0.0, 1.0]
        contentView.layer.addSublayer(topVignette)

        bottomVignette.colors = [
            UIColor.clear.cgColor,
            UIColor(white: 0, alpha: 0.28).cgColor,
            UIColor(white: 0, alpha: 0.84).cgColor,
        ]
        bottomVignette.locations = [0.0, 0.50, 1.0]
        contentView.layer.addSublayer(bottomVignette)

        let tapSurface = UIView()
        tapSurface.backgroundColor = .clear
        tapSurface.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(tapSurface)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        singleTap.require(toFail: doubleTap)
        tapSurface.addGestureRecognizer(singleTap)
        tapSurface.addGestureRecognizer(doubleTap)

        pauseIndicator.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 56, weight: .semibold)
        )
        pauseIndicator.tintColor = UIColor(white: 1.0, alpha: 0.48)
        pauseIndicator.alpha = 0
        pauseIndicator.isUserInteractionEnabled = false
        pauseIndicator.layer.shadowColor = UIColor.black.cgColor
        pauseIndicator.layer.shadowOpacity = 0.26
        pauseIndicator.layer.shadowRadius = 10
        pauseIndicator.layer.shadowOffset = .zero
        pauseIndicator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pauseIndicator)
        contentView.addSubview(bufferingSpinner)

        // Bilingual subtitle overlay (TikTok)
        subtitleContainer.backgroundColor = UIColor(white: 0.0, alpha: 0.48)
        subtitleContainer.applyContinuousCorners(9)
        subtitleContainer.isUserInteractionEnabled = false
        subtitleContainer.isHidden = true
        subtitleContainer.translatesAutoresizingMaskIntoConstraints = false

        subtitleZhLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        subtitleZhLabel.textColor = .white
        subtitleZhLabel.textAlignment = .center
        subtitleZhLabel.numberOfLines = 1

        subtitleEnLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        subtitleEnLabel.textColor = UIColor(white: 1.0, alpha: 0.78)
        subtitleEnLabel.textAlignment = .center
        subtitleEnLabel.numberOfLines = 1

        let subStack = UIStackView(arrangedSubviews: [subtitleZhLabel, subtitleEnLabel])
        subStack.axis = .vertical
        subStack.spacing = 2
        subStack.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(subStack)
        contentView.addSubview(subtitleContainer)

        overlayContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(overlayContainer)
        contentView.addSubview(errorStack)

        setupScrubber()
        setupDramaBar()
        setupRightRail()
        setupBottomMeta()

        NSLayoutConstraint.activate([
            stageArtwork.topAnchor.constraint(equalTo: contentView.topAnchor),
            stageArtwork.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stageArtwork.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stageArtwork.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            ambientPulseView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            ambientPulseView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: -36),
            ambientPulseView.widthAnchor.constraint(equalToConstant: 300),
            ambientPulseView.heightAnchor.constraint(equalToConstant: 300),

            tapSurface.topAnchor.constraint(equalTo: contentView.topAnchor),
            tapSurface.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tapSurface.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            tapSurface.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            pauseIndicator.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pauseIndicator.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            bufferingSpinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            bufferingSpinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            errorStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            errorStack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 40),
            errorStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -40),

            subStack.topAnchor.constraint(equalTo: subtitleContainer.topAnchor, constant: 6),
            subStack.bottomAnchor.constraint(equalTo: subtitleContainer.bottomAnchor, constant: -6),
            subStack.leadingAnchor.constraint(equalTo: subtitleContainer.leadingAnchor, constant: 12),
            subStack.trailingAnchor.constraint(equalTo: subtitleContainer.trailingAnchor, constant: -12),

            subtitleContainer.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            subtitleContainer.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 24),
            subtitleContainer.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -24),
            subtitleContainer.bottomAnchor.constraint(equalTo: metaStack.topAnchor, constant: -20),

            overlayContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            overlayContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            overlayContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            overlayContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    private func setupScrubber() {
        scrubberContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(scrubberContainer)

        hairlineScrubber.translatesAutoresizingMaskIntoConstraints = false
        hairlineScrubber.onBeginScrub = { [weak self] in
            self?.isScrubbing = true
        }
        hairlineScrubber.onValueChanged = { [weak self] fraction in
            guard let self else { return }
            let sec = Int(round(CGFloat(self.totalDurationSec) * fraction))
            self.timeLabel.text = "\(MediaFormat.clock(sec)) / \(MediaFormat.clock(self.totalDurationSec))"
        }
        hairlineScrubber.onEndScrub = { [weak self] fraction in
            guard let self else { return }
            self.isScrubbing = false
            let sec = Int(round(CGFloat(self.totalDurationSec) * fraction))
            self.onSeek?(sec)
        }

        timeLabel.font = Theme.Font.tabularMeta(size: 11, weight: .medium)
        timeLabel.textColor = UIColor(white: 1.0, alpha: 0.72)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        applySoftDropShadow(to: timeLabel)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        scrubberContainer.addSubview(hairlineScrubber)
        scrubberContainer.addSubview(timeLabel)

        scrubberLeadingConstraint = scrubberContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.lg)
        scrubberTrailingConstraint = scrubberContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.lg)
        scrubberBottomConstraint = scrubberContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)

        NSLayoutConstraint.activate([
            scrubberLeadingConstraint,
            scrubberTrailingConstraint,
            scrubberBottomConstraint,
            scrubberContainer.heightAnchor.constraint(equalToConstant: 26),

            hairlineScrubber.leadingAnchor.constraint(equalTo: scrubberContainer.leadingAnchor),
            hairlineScrubber.topAnchor.constraint(equalTo: scrubberContainer.topAnchor),
            hairlineScrubber.bottomAnchor.constraint(equalTo: scrubberContainer.bottomAnchor),

            timeLabel.leadingAnchor.constraint(equalTo: hairlineScrubber.trailingAnchor, constant: 10),
            timeLabel.trailingAnchor.constraint(equalTo: scrubberContainer.trailingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: scrubberContainer.centerYAnchor),
        ])
    }

    private func setupDramaBar() {
        dramaBar.backgroundColor = UIColor(white: 1.0, alpha: 0.12)
        dramaBar.applyContinuousCorners(11)
        dramaBar.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)
        dramaBar.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        dramaBar.isHidden = true
        dramaBar.translatesAutoresizingMaskIntoConstraints = false
        overlayContainer.addSubview(dramaBar)

        var primaryConfig = UIButton.Configuration.plain()
        primaryConfig.baseForegroundColor = .white
        primaryConfig.image = UIImage(
            systemName: "list.bullet",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        primaryConfig.imagePadding = 7
        primaryConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 10)
        dramaBarPrimaryButton.configuration = primaryConfig
        dramaBarPrimaryButton.contentHorizontalAlignment = .leading
        dramaBarPrimaryButton.titleLabel?.lineBreakMode = .byTruncatingTail
        dramaBarPrimaryButton.translatesAutoresizingMaskIntoConstraints = false
        dramaBarPrimaryButton.addTarget(self, action: #selector(didTapDramaBarPrimary), for: .touchUpInside)

        dramaBarDivider.backgroundColor = UIColor(white: 1.0, alpha: 0.18)
        dramaBarDivider.translatesAutoresizingMaskIntoConstraints = false

        var detailConfig = UIButton.Configuration.plain()
        detailConfig.baseForegroundColor = UIColor(white: 1.0, alpha: 0.92)
        detailConfig.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        detailConfig.imagePlacement = .trailing
        detailConfig.imagePadding = 3
        detailConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 12)
        detailConfig.attributedTitle = AttributedString(
            "详情",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: .semibold)])
        )
        dramaBarDetailButton.configuration = detailConfig
        dramaBarDetailButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        dramaBarDetailButton.setContentHuggingPriority(.required, for: .horizontal)
        dramaBarDetailButton.translatesAutoresizingMaskIntoConstraints = false
        dramaBarDetailButton.addTarget(self, action: #selector(didTapDramaBarDetail), for: .touchUpInside)

        dramaBar.addSubview(dramaBarPrimaryButton)
        dramaBar.addSubview(dramaBarDivider)
        dramaBar.addSubview(dramaBarDetailButton)

        dramaBarLeadingConstraint = dramaBar.leadingAnchor.constraint(equalTo: overlayContainer.leadingAnchor, constant: Theme.Space.lg)
        dramaBarTrailingConstraint = dramaBar.trailingAnchor.constraint(equalTo: overlayContainer.trailingAnchor, constant: -Theme.Space.lg)

        NSLayoutConstraint.activate([
            dramaBarLeadingConstraint,
            dramaBarTrailingConstraint,
            dramaBar.bottomAnchor.constraint(equalTo: scrubberContainer.topAnchor, constant: -8),
            dramaBar.heightAnchor.constraint(equalToConstant: 40),

            dramaBarPrimaryButton.leadingAnchor.constraint(equalTo: dramaBar.leadingAnchor),
            dramaBarPrimaryButton.topAnchor.constraint(equalTo: dramaBar.topAnchor),
            dramaBarPrimaryButton.bottomAnchor.constraint(equalTo: dramaBar.bottomAnchor),
            dramaBarPrimaryButton.trailingAnchor.constraint(equalTo: dramaBarDivider.leadingAnchor),

            dramaBarDivider.widthAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),
            dramaBarDivider.heightAnchor.constraint(equalToConstant: 16),
            dramaBarDivider.centerYAnchor.constraint(equalTo: dramaBar.centerYAnchor),
            dramaBarDivider.trailingAnchor.constraint(equalTo: dramaBarDetailButton.leadingAnchor),

            dramaBarDetailButton.trailingAnchor.constraint(equalTo: dramaBar.trailingAnchor),
            dramaBarDetailButton.topAnchor.constraint(equalTo: dramaBar.topAnchor),
            dramaBarDetailButton.bottomAnchor.constraint(equalTo: dramaBar.bottomAnchor),
        ])
    }

    private func setupRightRail() {
        rightRail.axis = .vertical
        rightRail.alignment = .center
        rightRail.spacing = 14
        rightRail.translatesAutoresizingMaskIntoConstraints = false
        overlayContainer.addSubview(rightRail)

        // Avatar 48x48 + crimson follow dot (shortVideo only), matching Douyin's 3:2 ratio against 32pt rail glyphs
        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.addTarget(self, action: #selector(didTapAvatar), for: .touchUpInside)

        avatarView.isUserInteractionEnabled = false
        avatarView.layer.borderWidth = 1.5
        avatarView.layer.borderColor = UIColor.white.cgColor
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.addSubview(avatarView)
        applySoftDropShadow(to: avatarButton)

        followDotButton.translatesAutoresizingMaskIntoConstraints = false
        followDotButton.layer.cornerRadius = 10
        followDotButton.clipsToBounds = true
        followDotButton.tintColor = .white
        followDotButton.addTarget(self, action: #selector(didTapFollowDot), for: .touchUpInside)

        avatarContainer.addSubview(avatarButton)
        avatarContainer.addSubview(followDotButton)

        NSLayoutConstraint.activate([
            avatarContainer.widthAnchor.constraint(equalToConstant: 52),
            avatarContainer.heightAnchor.constraint(equalToConstant: 58),

            avatarButton.topAnchor.constraint(equalTo: avatarContainer.topAnchor),
            avatarButton.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarButton.widthAnchor.constraint(equalToConstant: 48),
            avatarButton.heightAnchor.constraint(equalToConstant: 48),

            avatarView.topAnchor.constraint(equalTo: avatarButton.topAnchor),
            avatarView.leadingAnchor.constraint(equalTo: avatarButton.leadingAnchor),
            avatarView.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),
            avatarView.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),

            followDotButton.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            followDotButton.bottomAnchor.constraint(equalTo: avatarContainer.bottomAnchor),
            followDotButton.widthAnchor.constraint(equalToConstant: 20),
            followDotButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        configureBorderlessRailItem(stack: likeItemStack, button: likeButton, image: ShortFeedRailGlyphs.heart(), countLabel: likeCountLabel, action: #selector(didTapLike))
        configureBorderlessRailItem(stack: commentItemStack, button: commentButton, image: ShortFeedRailGlyphs.comment(), countLabel: commentCountLabel, action: #selector(didTapComment))
        configureBorderlessRailItem(stack: collectItemStack, button: collectButton, image: ShortFeedRailGlyphs.star(), countLabel: collectCountLabel, action: #selector(didTapCollect))
        configureBorderlessRailItem(stack: episodesItemStack, button: episodesButton, image: ShortFeedRailGlyphs.episodes(), countLabel: episodesLabel, action: #selector(didTapEpisodes))
        configureBorderlessRailItem(stack: shareItemStack, button: shareButton, image: ShortFeedRailGlyphs.share(), countLabel: shareCountLabel, action: #selector(didTapShare))
        configureBorderlessRailItem(
            stack: listenItemStack, button: listenButton,
            image: UIImage(systemName: "headphones", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)),
            countLabel: listenLabel, action: #selector(didTapListen)
        )

        rightRail.addArrangedSubview(avatarContainer)
        rightRail.addArrangedSubview(likeItemStack)
        rightRail.addArrangedSubview(commentItemStack)
        rightRail.addArrangedSubview(collectItemStack)
        rightRail.addArrangedSubview(episodesItemStack)
        rightRail.addArrangedSubview(shareItemStack)
        rightRail.addArrangedSubview(listenItemStack)
        rightRail.setCustomSpacing(18, after: avatarContainer)

        railTrailingConstraint = rightRail.trailingAnchor.constraint(equalTo: overlayContainer.trailingAnchor, constant: -8)
        railBottomToScrubber = rightRail.bottomAnchor.constraint(equalTo: scrubberContainer.topAnchor, constant: -16)
        railBottomToDramaBar = rightRail.bottomAnchor.constraint(equalTo: dramaBar.topAnchor, constant: -16)

        NSLayoutConstraint.activate([
            railTrailingConstraint,
            railBottomToScrubber,
        ])
    }

    private func configureBorderlessRailItem(
        stack: UIStackView,
        button: UIButton,
        image: UIImage?,
        countLabel: UILabel,
        action: Selector
    ) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = UIColor(white: 1.0, alpha: 0.94)
        config.contentInsets = .zero
        config.image = image
        button.configuration = config
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: action, for: .touchUpInside)
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.30
        button.layer.shadowRadius = 3.5
        button.layer.shadowOffset = CGSize(width: 0, height: 1.5)

        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 32),
        ])

        countLabel.font = Theme.Font.tabularMeta(size: 12.5, weight: .medium)
        countLabel.textColor = UIColor(white: 1.0, alpha: 0.95)
        countLabel.textAlignment = .center
        countLabel.layer.shadowColor = UIColor.black.cgColor
        countLabel.layer.shadowOpacity = 0.34
        countLabel.layer.shadowRadius = 2.5
        countLabel.layer.shadowOffset = CGSize(width: 0, height: 1)

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 3
        stack.addArrangedSubview(button)
        stack.addArrangedSubview(countLabel)
    }

    private func setupBottomMeta() {
        metaStack.axis = .vertical
        metaStack.alignment = .leading
        metaStack.spacing = 6
        metaStack.translatesAutoresizingMaskIntoConstraints = false
        overlayContainer.addSubview(metaStack)

        // Short-video author button
        authorButton.contentHorizontalAlignment = .leading
        authorButton.addTarget(self, action: #selector(didTapAvatar), for: .touchUpInside)
        applySoftDropShadow(to: authorButton)

        // Drama subtle category pill
        dramaBadgePill.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
        dramaBadgePill.applyContinuousCorners(10)
        dramaBadgePill.translatesAutoresizingMaskIntoConstraints = false

        dramaBadgeDot.layer.cornerRadius = 3
        dramaBadgeDot.translatesAutoresizingMaskIntoConstraints = false

        dramaBadgeLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .semibold)
        dramaBadgeLabel.textColor = UIColor(white: 1.0, alpha: 0.95)
        dramaBadgeLabel.translatesAutoresizingMaskIntoConstraints = false

        dramaBadgePill.addSubview(dramaBadgeDot)
        dramaBadgePill.addSubview(dramaBadgeLabel)
        NSLayoutConstraint.activate([
            dramaBadgeDot.leadingAnchor.constraint(equalTo: dramaBadgePill.leadingAnchor, constant: 8),
            dramaBadgeDot.centerYAnchor.constraint(equalTo: dramaBadgePill.centerYAnchor),
            dramaBadgeDot.widthAnchor.constraint(equalToConstant: 6),
            dramaBadgeDot.heightAnchor.constraint(equalToConstant: 6),

            dramaBadgeLabel.leadingAnchor.constraint(equalTo: dramaBadgeDot.trailingAnchor, constant: 6),
            dramaBadgeLabel.trailingAnchor.constraint(equalTo: dramaBadgePill.trailingAnchor, constant: -9),
            dramaBadgeLabel.topAnchor.constraint(equalTo: dramaBadgePill.topAnchor, constant: 4),
            dramaBadgeLabel.bottomAnchor.constraint(equalTo: dramaBadgePill.bottomAnchor, constant: -4),
        ])

        // Drama bold title
        dramaTitleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        dramaTitleLabel.textColor = .white
        dramaTitleLabel.numberOfLines = 2
        applySoftDropShadow(to: dramaTitleLabel)

        // Caption / synopsis hook
        captionLabel.font = .systemFont(ofSize: 14, weight: .regular)
        captionLabel.textColor = UIColor(white: 1.0, alpha: 0.90)
        captionLabel.numberOfLines = 2
        captionLabel.isUserInteractionEnabled = true
        captionLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(didTapCaption)))
        applySoftDropShadow(to: captionLabel)

        // Quiet 1-line audio/subtitle meta (borderless)
        audioMetaLabel.font = Theme.Font.tabularMeta(size: 12, weight: .medium)
        audioMetaLabel.textColor = UIColor(white: 1.0, alpha: 0.76)
        audioMetaLabel.numberOfLines = 1
        applySoftDropShadow(to: audioMetaLabel)

        metaStack.addArrangedSubview(authorButton)
        metaStack.addArrangedSubview(dramaBadgePill)
        metaStack.addArrangedSubview(dramaTitleLabel)
        metaStack.addArrangedSubview(captionLabel)
        metaStack.addArrangedSubview(audioMetaLabel)

        metaLeadingConstraint = metaStack.leadingAnchor.constraint(equalTo: overlayContainer.leadingAnchor, constant: Theme.Space.lg)
        metaBottomToScrubber = metaStack.bottomAnchor.constraint(equalTo: scrubberContainer.topAnchor, constant: -10)
        metaBottomToDramaBar = metaStack.bottomAnchor.constraint(equalTo: dramaBar.topAnchor, constant: -12)

        NSLayoutConstraint.activate([
            metaLeadingConstraint,
            metaStack.trailingAnchor.constraint(equalTo: rightRail.leadingAnchor, constant: -14),
            metaBottomToScrubber,
        ])
    }

    // MARK: - Dynamic Insets

    func updateOverlayInsets(bottom: CGFloat, leading: CGFloat, trailing: CGFloat) {
        scrubberBottomConstraint.constant = -(bottom + 4)
        scrubberLeadingConstraint.constant = leading + Theme.Space.lg
        scrubberTrailingConstraint.constant = -(trailing + Theme.Space.lg)
        dramaBarLeadingConstraint.constant = leading + Theme.Space.lg
        dramaBarTrailingConstraint.constant = -(trailing + Theme.Space.lg)
        metaLeadingConstraint.constant = leading + Theme.Space.lg
        railTrailingConstraint.constant = -(trailing + 8)
    }

    // MARK: - Mode Configurations

    func configureShortVideo(
        card: MediaCard,
        liked: Bool,
        likeDelta: Int,
        likeText: String,
        commentText: String,
        listenTitle: String?,
        isListening: Bool,
        collected: Bool,
        followed: Bool,
        isPaused: Bool,
        elapsedSec: Int,
        isCleanScreen: Bool,
        showBilingualCaption: Bool
    ) {
        self.isPaused = isPaused
        self.totalDurationSec = max(card.durationSec, 60)
        self.currentAccent = Theme.accent(for: card.source)
        self.collapsedCaptionLines = 2
        self.isCaptionExpanded = false

        stageArtwork.configure(mood: card.artworkMood, monogram: card.artworkMonogram, showBottomScrim: false, coverURL: card.coverURL)

        // Rail visibility
        avatarContainer.isHidden = false
        collectItemStack.isHidden = false
        episodesItemStack.isHidden = true
        dramaBar.isHidden = true
        setBottomAnchors(usesDramaBar: false)

        avatarView.configure(name: card.author, mood: card.artworkMood, fontSize: 18, avatarURL: card.authorAvatarURL)
        updateFollowed(followed)
        updateLike(liked: liked, baseText: likeText, delta: likeDelta)
        commentCountLabel.text = commentText.isEmpty ? "评论" : commentText
        updateCollected(collected)
        shareCountLabel.text = "分享"
        listenItemStack.isHidden = listenTitle == nil
        setListening(isListening && listenTitle != nil, title: listenTitle ?? "")

        // Meta visibility
        authorButton.isHidden = false
        dramaBadgePill.isHidden = true
        dramaTitleLabel.isHidden = true
        captionLabel.isHidden = false

        let authorAttr = NSMutableAttributedString(
            string: "@\(card.author)",
            attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
        )
        if !card.publishedText.isEmpty {
            authorAttr.append(NSAttributedString(
                string: " · \(card.publishedText)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: UIColor(white: 1.0, alpha: 0.70),
                ]
            ))
        }
        authorButton.setAttributedTitle(authorAttr, for: .normal)

        captionLabel.font = .systemFont(ofSize: 14, weight: .regular)
        captionLabel.textColor = UIColor(white: 1.0, alpha: 0.92)
        captionLabel.numberOfLines = 2
        captionLabel.text = card.subtitle.isEmpty ? card.title : "\(card.title)  \(card.subtitle)"

        var metaTags: [String] = []
        if card.source == .tiktok && showBilingualCaption {
            metaTags.append("CC 双语字幕")
        }
        if card.totalEpisodes > 1 {
            metaTags.append("合集 · 共 \(card.totalEpisodes) 集")
        }
        if metaTags.isEmpty {
            audioMetaLabel.text = nil
            audioMetaLabel.isHidden = true
        } else {
            audioMetaLabel.text = metaTags.joined(separator: " · ")
            audioMetaLabel.isHidden = false
        }

        updatePlaybackTime(elapsed: elapsedSec, duration: totalDurationSec)
        updatePauseVisual(animated: false)
        setCleanScreen(isCleanScreen, animated: false)
        startAmbientMotionIfPlaying()
    }

    func configureDramaRecommend(
        card: MediaCard,
        tracked: Bool,
        isPaused: Bool,
        elapsedSec: Int,
        isCleanScreen: Bool
    ) {
        self.isPaused = isPaused
        self.totalDurationSec = max(card.durationSec, 60)
        self.currentAccent = Theme.accent(for: .hongguo)
        self.collapsedCaptionLines = 1
        self.isCaptionExpanded = false

        stageArtwork.configure(mood: card.artworkMood, monogram: card.artworkMonogram, showBottomScrim: false, coverURL: card.coverURL)

        // Rail visibility (Heart 追剧, Comment, Episodes, Share)
        avatarContainer.isHidden = true
        collectItemStack.isHidden = true
        episodesItemStack.isHidden = false
        dramaBar.isHidden = false
        setBottomAnchors(usesDramaBar: true)

        updateDramaTracked(tracked)
        commentCountLabel.text = card.commentCountText.isEmpty ? "评论" : card.commentCountText
        episodesLabel.text = "选集"
        shareCountLabel.text = "分享"
        listenItemStack.isHidden = true
        setListening(false, title: "")

        // Meta visibility: avoid repeating platform name or total episode count across badge, subtitle and drama bar.
        let cleanCategory = Self.nonRedundantDramaSubtitle(card.categoryTag, source: card.source, title: card.title)
        authorButton.isHidden = true
        dramaBadgePill.isHidden = cleanCategory.isEmpty
        dramaTitleLabel.isHidden = false
        audioMetaLabel.isHidden = true

        let total = max(card.totalEpisodes, 1)
        dramaBadgeDot.backgroundColor = currentAccent
        dramaBadgeLabel.text = cleanCategory

        dramaTitleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        dramaTitleLabel.text = card.title

        let cleanSub = Self.nonRedundantDramaSubtitle(card.subtitle, source: card.source, title: card.title)
        captionLabel.isHidden = cleanSub.isEmpty
        captionLabel.font = .systemFont(ofSize: 13, weight: .regular)
        captionLabel.textColor = UIColor(white: 1.0, alpha: 0.82)
        captionLabel.numberOfLines = 1
        captionLabel.text = cleanSub

        configureDramaBarPrimaryTitle(
            primary: "选集 · 全 \(total) 集",
            secondary: nil
        )

        updatePlaybackTime(elapsed: elapsedSec, duration: totalDurationSec)
        updatePauseVisual(animated: false)
        setCleanScreen(isCleanScreen, animated: false)
        startAmbientMotionIfPlaying()
    }

    func configureDramaBinge(
        card: MediaCard,
        episode: EpisodeItem,
        totalEpisodes: Int,
        routeQuality: String,
        tracked: Bool,
        isPaused: Bool,
        elapsedSec: Int,
        isCleanScreen: Bool
    ) {
        self.isPaused = isPaused
        self.totalDurationSec = max(episode.durationSec, 60)
        self.currentAccent = Theme.accent(for: card.source)
        self.collapsedCaptionLines = 1
        self.isCaptionExpanded = false

        let epNum = episode.index + 1
        stageArtwork.configure(mood: card.artworkMood, monogram: "第\(epNum)集", showBottomScrim: false, coverURL: card.coverURL)

        // Rail visibility
        avatarContainer.isHidden = true
        collectItemStack.isHidden = true
        episodesItemStack.isHidden = false
        dramaBar.isHidden = false
        setBottomAnchors(usesDramaBar: true)

        updateDramaTracked(tracked)
        commentCountLabel.text = card.commentCountText.isEmpty ? "评论" : card.commentCountText
        episodesLabel.text = "选集"
        shareCountLabel.text = "分享"
        listenItemStack.isHidden = true
        setListening(false, title: "")

        // Meta visibility: top bar carries "第 X / Y 集", keep bottom HUD quiet without redundant platform labels.
        authorButton.isHidden = true
        dramaBadgePill.isHidden = true
        dramaTitleLabel.isHidden = false
        audioMetaLabel.isHidden = true

        dramaTitleLabel.font = .systemFont(ofSize: 16.5, weight: .bold)
        let epTitle = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isGenericEp = epTitle.isEmpty || epTitle == "第\(epNum)集" || epTitle == "第 \(epNum) 集" || epTitle == "\(epNum)"
        dramaTitleLabel.text = isGenericEp ? card.title : "\(card.title) · \(epTitle)"

        var captionParts: [String] = []
        let cleanQuality = routeQuality.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanQuality.isEmpty {
            captionParts.append(cleanQuality)
        }
        let cleanSub = Self.nonRedundantDramaSubtitle(card.subtitle, source: card.source, title: card.title)
        let cleanCategory = Self.nonRedundantDramaSubtitle(card.categoryTag, source: card.source, title: card.title)
        if !cleanSub.isEmpty {
            captionParts.append(cleanSub)
        } else if !cleanCategory.isEmpty {
            captionParts.append(cleanCategory)
        }
        captionLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        captionLabel.textColor = UIColor(white: 1.0, alpha: 0.76)
        captionLabel.numberOfLines = 1
        captionLabel.text = captionParts.joined(separator: " · ")
        captionLabel.isHidden = captionParts.isEmpty

        configureDramaBarPrimaryTitle(
            primary: "选集 · 共 \(totalEpisodes) 集",
            secondary: nil
        )

        updatePlaybackTime(elapsed: elapsedSec, duration: totalDurationSec)
        updatePauseVisual(animated: false)
        setCleanScreen(isCleanScreen, animated: false)
        startAmbientMotionIfPlaying()
    }

    private static func nonRedundantDramaSubtitle(_ raw: String, source: ModeID, title: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let genericTokens: Set<String> = [
            source.label,
            source.shortLabel,
            "红果短剧",
            "红果剧场",
            "红果",
            "短剧",
            title.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
        let episodePattern = #"^(全\s*\d+\s*集|共\s*\d+\s*集|更新至\s*\d+\s*集|已完结|看到第\s*\d+\s*集|已看至第\s*\d+\s*集)$"#
        let kept = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "·|/"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { token in
                guard !token.isEmpty else { return false }
                if genericTokens.contains(token) { return false }
                if token.range(of: episodePattern, options: .regularExpression) != nil { return false }
                return true
            }
        return kept.joined(separator: " · ")
    }

    private func setBottomAnchors(usesDramaBar: Bool) {
        if usesDramaBar {
            metaBottomToScrubber.isActive = false
            railBottomToScrubber.isActive = false
            metaBottomToDramaBar.isActive = true
            railBottomToDramaBar.isActive = true
        } else {
            metaBottomToDramaBar.isActive = false
            railBottomToDramaBar.isActive = false
            metaBottomToScrubber.isActive = true
            railBottomToScrubber.isActive = true
        }
    }

    private func configureDramaBarPrimaryTitle(primary: String, secondary: String?) {
        var config = dramaBarPrimaryButton.configuration
        let attributed = NSMutableAttributedString(
            string: primary,
            attributes: [
                .font: Theme.Font.tabularMeta(size: 13, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
        )
        if let secondary, !secondary.isEmpty {
            attributed.append(NSAttributedString(
                string: " · \(secondary)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: UIColor(white: 1.0, alpha: 0.68),
                ]
            ))
        }
        config?.attributedTitle = AttributedString(attributed)
        dramaBarPrimaryButton.configuration = config
    }

    // MARK: - Live State Updates

    func updatePlaybackTime(elapsed: Int, duration: Int) {
        guard !isScrubbing else { return }
        totalDurationSec = max(duration, 1)
        let fraction = CGFloat(min(max(0, elapsed), totalDurationSec)) / CGFloat(totalDurationSec)
        hairlineScrubber.setProgress(fraction)
        timeLabel.text = "\(MediaFormat.clock(elapsed)) / \(MediaFormat.clock(totalDurationSec))"
    }

    /// 听抖音: the rail button lit, the cover over the picture and a badge saying so.
    func setListening(_ on: Bool, title: String) {
        isListening = on
        listenLabel.text = title
        var config = listenButton.configuration
        config?.baseForegroundColor = on ? currentAccent : UIColor(white: 1.0, alpha: 0.94)
        listenButton.configuration = config
        listenButton.accessibilityLabel = title
        listenButton.accessibilityValue = on ? "已开启" : "未开启"
        listeningBadgeLabel.text = "\(title)中"
        listeningBadge.isHidden = !on
        setVideoReady(isVideoReady)
    }

    static func commentText(_ actions: PlayActionState) -> String {
        actions.commentCount > 0 ? MediaFormat.compactCount(actions.commentCount) : ""
    }

    /// The like and comment counts of the core's play session, which arrive after the cell is configured.
    func updateCounts(from actions: PlayActionState) {
        updateLike(liked: actions.liked, baseText: MediaFormat.compactCount(actions.likeCount), delta: 0)
        let comments = Self.commentText(actions)
        commentCountLabel.text = comments.isEmpty ? "评论" : comments
    }

    func updateLike(liked: Bool, baseText: String, delta: Int) {
        var config = likeButton.configuration
        config?.baseForegroundColor = liked ? UIColor(hex: 0xFE2C55) : UIColor(white: 1.0, alpha: 0.94)
        likeButton.configuration = config

        if delta == 0 {
            likeCountLabel.text = baseText.isEmpty ? "赞" : baseText
        } else if let numeric = Int(baseText) {
            likeCountLabel.text = MediaFormat.compactCount(max(0, numeric + delta))
        } else {
            likeCountLabel.text = liked ? "\(baseText)+" : baseText
        }
    }

    func updateDramaTracked(_ tracked: Bool) {
        var config = likeButton.configuration
        config?.baseForegroundColor = tracked ? Theme.accent(for: .hongguo) : UIColor(white: 1.0, alpha: 0.94)
        likeButton.configuration = config
        likeCountLabel.text = tracked ? "已追" : "追剧"
    }

    func updateCollected(_ collected: Bool) {
        var config = collectButton.configuration
        config?.baseForegroundColor = collected ? UIColor(hex: 0xFFB020) : UIColor(white: 1.0, alpha: 0.94)
        collectButton.configuration = config
        collectCountLabel.text = collected ? "已藏" : "收藏"
    }

    func updateFollowed(_ followed: Bool) {
        followDotButton.backgroundColor = followed ? Theme.positive : UIColor(hex: 0xFE2C55)
        let symbol = followed ? "checkmark" : "plus"
        followDotButton.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)),
            for: .normal
        )
    }

    func setCleanScreen(_ clean: Bool, animated: Bool) {
        let updates = {
            self.overlayContainer.alpha = clean ? 0 : 1
            self.subtitleContainer.alpha = clean ? 0 : 1
            self.scrubberContainer.alpha = clean ? 0.28 : 1
        }
        if animated {
            UIView.animate(withDuration: 0.22, animations: updates)
        } else {
            updates()
        }
    }

    private func updatePauseVisual(animated: Bool) {
        let apply = {
            self.pauseIndicator.alpha = self.isPaused ? 1 : 0
            self.pauseIndicator.transform = self.isPaused ? .identity : CGAffineTransform(scaleX: 1.22, y: 1.22)
        }
        if animated {
            UIView.animate(withDuration: 0.2, animations: apply)
        } else {
            apply()
        }
        if isPaused {
            ambientPulseView.layer.removeAllAnimations()
        } else {
            startAmbientMotionIfPlaying()
        }
    }

    private func startAmbientMotionIfPlaying() {
        guard !isPaused else { return }
        ambientPulseView.layer.removeAllAnimations()
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 0.92
        anim.toValue = 1.20
        anim.duration = 4.4
        anim.autoreverses = true
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ambientPulseView.layer.add(anim, forKey: "ambientPulse")
    }

    private func spawnHeartBurst(at point: CGPoint) {
        let heart = UIImageView(
            image: UIImage(
                systemName: "heart.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 78, weight: .bold)
            )
        )
        heart.tintColor = UIColor(hex: 0xFE2C55)
        heart.center = point
        heart.transform = CGAffineTransform(scaleX: 0.35, y: 0.35).rotated(by: CGFloat.random(in: -0.26...0.26))
        heart.alpha = 0
        contentView.addSubview(heart)

        UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.55, initialSpringVelocity: 0.8) {
            heart.alpha = 1
            heart.transform = CGAffineTransform(scaleX: 1.08, y: 1.08).rotated(by: CGFloat.random(in: -0.16...0.16))
        } completion: { _ in
            UIView.animate(withDuration: 0.34, delay: 0.14, options: [.curveEaseIn]) {
                heart.alpha = 0
                heart.transform = heart.transform.translatedBy(x: 0, y: -44).scaledBy(x: 1.32, y: 1.32)
            } completion: { _ in
                heart.removeFromSuperview()
            }
        }
    }

    // MARK: - Actions

    @objc private func didTapListen() {
        onToggleListen?()
    }

    @objc private func handleSingleTap() {
        isPaused.toggle()
        updatePauseVisual(animated: true)
        onTogglePause?(isPaused)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        let pt = gesture.location(in: contentView)
        spawnHeartBurst(at: pt)
        onToggleLike?(true)
    }

    @objc private func didTapAvatar() {
        onOpenCreator?()
    }

    @objc private func didTapFollowDot() {
        onToggleFollow?()
    }

    @objc private func didTapLike() {
        UIView.animate(withDuration: 0.13, animations: {
            self.likeButton.transform = CGAffineTransform(scaleX: 1.24, y: 1.24)
        }, completion: { _ in
            UIView.animate(withDuration: 0.18) {
                self.likeButton.transform = .identity
            }
        })
        onToggleLike?(nil)
    }

    @objc private func didTapComment() {
        onOpenComments?()
    }

    @objc private func didTapCollect() {
        onToggleCollect?()
    }

    @objc private func didTapEpisodes() {
        onOpenEpisodes?()
    }

    @objc private func didTapDramaBarPrimary() {
        onTapDramaBarPrimary?()
    }

    @objc private func didTapDramaBarDetail() {
        onOpenDetail?()
    }

    @objc private func didTapShare() {
        onShare?(shareButton)
    }

    @objc private func didTapCaption() {
        isCaptionExpanded.toggle()
        captionLabel.numberOfLines = isCaptionExpanded ? 6 : collapsedCaptionLines
        UIView.animate(withDuration: 0.2) {
            self.overlayContainer.layoutIfNeeded()
        }
    }
}

// MARK: - Douyin-Proportioned Right Rail Icons & Expanded Hit Target

@MainActor
private final class ShortRailActionButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -4, dy: -8).contains(point)
    }
}

/// Optically harmonized 32x32 template glyphs tuned to a 2:3 ratio against the 48pt creator avatar.
@MainActor
private enum ShortFeedRailGlyphs {
    private static let canvasSize = CGSize(width: 32, height: 32)

    static func heart() -> UIImage {
        render { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 16, y: 28.4))
            p.addCurve(
                to: CGPoint(x: 1.8, y: 12.2),
                controlPoint1: CGPoint(x: 11.4, y: 25.0),
                controlPoint2: CGPoint(x: 1.8, y: 18.8)
            )
            p.addCurve(
                to: CGPoint(x: 9.6, y: 4.4),
                controlPoint1: CGPoint(x: 1.8, y: 7.4),
                controlPoint2: CGPoint(x: 5.2, y: 4.4)
            )
            p.addCurve(
                to: CGPoint(x: 16, y: 8.6),
                controlPoint1: CGPoint(x: 12.7, y: 4.4),
                controlPoint2: CGPoint(x: 14.9, y: 6.1)
            )
            p.addCurve(
                to: CGPoint(x: 22.4, y: 4.4),
                controlPoint1: CGPoint(x: 17.1, y: 6.1),
                controlPoint2: CGPoint(x: 19.3, y: 4.4)
            )
            p.addCurve(
                to: CGPoint(x: 30.2, y: 12.2),
                controlPoint1: CGPoint(x: 26.8, y: 4.4),
                controlPoint2: CGPoint(x: 30.2, y: 7.4)
            )
            p.addCurve(
                to: CGPoint(x: 16, y: 28.4),
                controlPoint1: CGPoint(x: 30.2, y: 18.8),
                controlPoint2: CGPoint(x: 20.6, y: 25.0)
            )
            p.close()
            ctx.setFillColor(UIColor.white.cgColor)
            p.fill()
        }
    }

    static func comment() -> UIImage {
        render { ctx in
            // Smooth circular-oval Douyin comment bubble with soft bottom-left tail
            let bubble = UIBezierPath(ovalIn: CGRect(x: 2.0, y: 3.0, width: 28.0, height: 24.4))
            let tail = UIBezierPath()
            tail.move(to: CGPoint(x: 7.0, y: 21.8))
            tail.addQuadCurve(to: CGPoint(x: 3.4, y: 28.2), controlPoint: CGPoint(x: 5.8, y: 26.4))
            tail.addQuadCurve(to: CGPoint(x: 13.8, y: 26.2), controlPoint: CGPoint(x: 9.0, y: 28.4))
            tail.close()

            ctx.setFillColor(UIColor.white.cgColor)
            bubble.fill()
            tail.fill()

            // Three evenly spaced punched-out center dots
            ctx.setBlendMode(.clear)
            let dotR: CGFloat = 1.9
            let cy: CGFloat = 15.2
            for cx in [10.4, 16.0, 21.6] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: cx - dotR, y: cy - dotR, width: dotR * 2, height: dotR * 2))
            }
            ctx.setBlendMode(.normal)
        }
    }

    static func star() -> UIImage {
        render { ctx in
            // Soft-tipped rounded 5-point star matching Douyin's plump silhouette
            let center = CGPoint(x: 16, y: 16.4)
            let outerR: CGFloat = 14.2
            let innerR: CGFloat = 6.9
            var vertices: [CGPoint] = []
            for i in 0..<10 {
                let angle = -CGFloat.pi / 2 + CGFloat(i) * (.pi / 5)
                let r = (i % 2 == 0) ? outerR : innerR
                vertices.append(CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r))
            }

            let path = UIBezierPath()
            let count = vertices.count
            for i in 0..<count {
                let prev = vertices[(i - 1 + count) % count]
                let curr = vertices[i]
                let next = vertices[(i + 1) % count]
                let cornerRadius: CGFloat = (i % 2 == 0) ? 2.6 : 1.8
                let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
                let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
                let l1 = hypot(v1.x, v1.y)
                let l2 = hypot(v2.x, v2.y)
                let p1 = CGPoint(x: curr.x + v1.x / l1 * cornerRadius, y: curr.y + v1.y / l1 * cornerRadius)
                let p2 = CGPoint(x: curr.x + v2.x / l2 * cornerRadius, y: curr.y + v2.y / l2 * cornerRadius)
                if i == 0 {
                    path.move(to: p1)
                } else {
                    path.addLine(to: p1)
                }
                path.addQuadCurve(to: p2, controlPoint: curr)
            }
            path.close()
            ctx.setFillColor(UIColor.white.cgColor)
            path.fill()
        }
    }

    static func share() -> UIImage {
        render { ctx in
            // Sweeping curved forward share arrow matching Douyin's forward icon
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 17.6, y: 4.8))
            p.addLine(to: CGPoint(x: 29.6, y: 14.3))
            p.addQuadCurve(to: CGPoint(x: 29.6, y: 15.9), controlPoint: CGPoint(x: 30.6, y: 15.1))
            p.addLine(to: CGPoint(x: 17.6, y: 25.4))
            p.addQuadCurve(to: CGPoint(x: 16.0, y: 24.4), controlPoint: CGPoint(x: 16.0, y: 26.2))
            p.addLine(to: CGPoint(x: 16.0, y: 19.6))
            p.addCurve(
                to: CGPoint(x: 2.6, y: 26.8),
                controlPoint1: CGPoint(x: 9.8, y: 19.6),
                controlPoint2: CGPoint(x: 5.5, y: 21.8)
            )
            p.addQuadCurve(to: CGPoint(x: 1.8, y: 25.8), controlPoint: CGPoint(x: 1.6, y: 27.3))
            p.addCurve(
                to: CGPoint(x: 16.0, y: 10.6),
                controlPoint1: CGPoint(x: 2.8, y: 15.2),
                controlPoint2: CGPoint(x: 8.6, y: 10.6)
            )
            p.addLine(to: CGPoint(x: 16.0, y: 5.8))
            p.addQuadCurve(to: CGPoint(x: 17.6, y: 4.8), controlPoint: CGPoint(x: 16.0, y: 4.0))
            p.close()
            ctx.setFillColor(UIColor.white.cgColor)
            p.fill()
        }
    }

    static func episodes() -> UIImage? {
        UIImage(
            systemName: "list.bullet.rectangle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)
        )
    }

    private static func render(_ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: canvasSize, format: format).image { rendererCtx in
            draw(rendererCtx.cgContext)
        }
        return img.withRenderingMode(.alwaysTemplate)
    }
}

// MARK: - Ultra-Thin 2pt Hairline Scrubber

@MainActor
private final class HairlineScrubberView: UIControl {
    var onBeginScrub: (() -> Void)?
    var onValueChanged: ((CGFloat) -> Void)?
    var onEndScrub: ((CGFloat) -> Void)?

    private let trackBackground = UIView()
    private let trackFill = UIView()
    private let thumbDot = UIView()

    private var progress: CGFloat = 0
    private var isDragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        trackBackground.backgroundColor = UIColor(white: 1.0, alpha: 0.22)
        trackBackground.isUserInteractionEnabled = false
        addSubview(trackBackground)

        trackFill.backgroundColor = UIColor(white: 1.0, alpha: 0.92)
        trackFill.isUserInteractionEnabled = false
        addSubview(trackFill)

        thumbDot.backgroundColor = .white
        thumbDot.isUserInteractionEnabled = false
        addSubview(thumbDot)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -6, dy: -8).contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTrack()
    }

    func setProgress(_ value: CGFloat) {
        progress = min(max(value, 0), 1)
        layoutTrack()
    }

    private func layoutTrack() {
        let w = bounds.width
        let midY = bounds.midY
        guard w > 0 else { return }

        let trackH: CGFloat = isDragging ? 4 : 2
        let fillW = w * progress
        let dotSize: CGFloat = isDragging ? 11 : 5

        trackBackground.frame = CGRect(x: 0, y: midY - trackH / 2, width: w, height: trackH)
        trackBackground.layer.cornerRadius = trackH / 2

        trackFill.frame = CGRect(x: 0, y: midY - trackH / 2, width: fillW, height: trackH)
        trackFill.layer.cornerRadius = trackH / 2

        let clampedX = min(max(fillW, dotSize / 2), w - dotSize / 2)
        thumbDot.frame = CGRect(x: clampedX - dotSize / 2, y: midY - dotSize / 2, width: dotSize, height: dotSize)
        thumbDot.layer.cornerRadius = dotSize / 2
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isDragging = true
        onBeginScrub?()
        updateProgress(for: touch)
        UIView.animate(withDuration: 0.14) {
            self.layoutTrack()
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        updateProgress(for: touch)
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        if let touch {
            updateProgress(for: touch)
        }
        finishDragging()
    }

    override func cancelTracking(with event: UIEvent?) {
        finishDragging()
    }

    private func updateProgress(for touch: UITouch) {
        let w = max(bounds.width, 1)
        let x = touch.location(in: self).x
        progress = min(max(x / w, 0), 1)
        layoutTrack()
        onValueChanged?(progress)
    }

    private func finishDragging() {
        isDragging = false
        UIView.animate(withDuration: 0.16) {
            self.layoutTrack()
        }
        onEndScrub?(progress)
    }
}

// MARK: - Native Hongguo Episode Picker Half-Sheet

@MainActor
final class DramaEpisodeSheetController: UIViewController {

    private struct EpisodeRange {
        let title: String
        let episodes: [EpisodeItem]
    }

    private let card: MediaCard
    private let allEpisodes: [EpisodeItem]
    private let currentEpisodeIndex: Int
    private let accent: UIColor
    private let onSelectEpisode: (Int) -> Void

    private var isReversed = false
    private var ranges: [EpisodeRange] = []
    private var selectedRangeIndex = 0

    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let sortButton = UIButton(type: .system)
    private var rangeCollectionView: UICollectionView!
    private let dividerView = UIView()
    private var gridCollectionView: UICollectionView!

    private let chunkSize = 30

    init(
        card: MediaCard,
        detail: MediaDetailData,
        currentEpisodeIndex: Int,
        accent: UIColor,
        onSelectEpisode: @escaping (Int) -> Void
    ) {
        self.card = card
        let raw = detail.routes.first?.episodes ?? []
        if raw.isEmpty {
            let count = max(card.totalEpisodes, 1)
            self.allEpisodes = (0..<count).map {
                EpisodeItem(index: $0, id: "ep-\($0)", title: "第\($0 + 1)集", durationSec: max(card.durationSec, 120), isCurrent: $0 == currentEpisodeIndex, badge: "")
            }
        } else {
            self.allEpisodes = raw
        }
        self.currentEpisodeIndex = min(max(0, currentEpisodeIndex), max(0, self.allEpisodes.count - 1))
        self.accent = accent
        self.onSelectEpisode = onSelectEpisode
        super.init(nibName: nil, bundle: nil)
        rebuildRanges(focusActiveEpisode: true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.surface

        setupHeader()
        setupRangeTabs()
        setupEpisodeGrid()
        updateSortButtonTitle()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: DramaEpisodeSheetController, _) in
            self.dividerView.backgroundColor = Theme.hairline
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if ranges.indices.contains(selectedRangeIndex) {
            rangeCollectionView.scrollToItem(
                at: IndexPath(item: selectedRangeIndex, section: 0),
                at: .centeredHorizontally,
                animated: false
            )
        }
    }

    private func rebuildRanges(focusActiveEpisode: Bool) {
        let ordered = isReversed ? Array(allEpisodes.reversed()) : allEpisodes
        var built: [EpisodeRange] = []
        var offset = 0
        while offset < ordered.count {
            let end = min(offset + chunkSize, ordered.count)
            let slice = Array(ordered[offset..<end])
            if let first = slice.first, let last = slice.last {
                let title = first.index == last.index
                    ? "\(first.index + 1)"
                    : "\(first.index + 1)-\(last.index + 1)"
                built.append(EpisodeRange(title: title, episodes: slice))
            }
            offset = end
        }
        ranges = built

        if focusActiveEpisode, let activeRange = built.firstIndex(where: { range in
            range.episodes.contains { $0.index == currentEpisodeIndex }
        }) {
            selectedRangeIndex = activeRange
        } else {
            selectedRangeIndex = 0
        }
    }

    private func setupHeader() {
        titleLabel.text = card.title
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.text = "· 共 \(allEpisodes.count) 集"
        countLabel.font = Theme.Font.tabularMeta(size: 13, weight: .medium)
        countLabel.textColor = Theme.textSecondary
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        var sortConfig = UIButton.Configuration.plain()
        sortConfig.baseForegroundColor = Theme.textSecondary
        sortConfig.image = UIImage(
            systemName: "arrow.up.arrow.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        )
        sortConfig.imagePadding = 4
        sortConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 4)
        sortButton.configuration = sortConfig
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sortButton.setContentHuggingPriority(.required, for: .horizontal)
        sortButton.translatesAutoresizingMaskIntoConstraints = false
        sortButton.addTarget(self, action: #selector(didTapSort), for: .touchUpInside)

        view.addSubview(titleLabel)
        view.addSubview(countLabel)
        view.addSubview(sortButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Theme.Space.lg),

            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
            countLabel.trailingAnchor.constraint(lessThanOrEqualTo: sortButton.leadingAnchor, constant: -10),

            sortButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Theme.Space.md),
            sortButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    private func setupRangeTabs() {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.estimatedItemSize = UICollectionViewFlowLayout.automaticSize
        layout.minimumInteritemSpacing = 18
        layout.minimumLineSpacing = 18
        layout.sectionInset = UIEdgeInsets(top: 0, left: Theme.Space.lg, bottom: 0, right: Theme.Space.lg)

        rangeCollectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        rangeCollectionView.backgroundColor = .clear
        rangeCollectionView.showsHorizontalScrollIndicator = false
        rangeCollectionView.translatesAutoresizingMaskIntoConstraints = false
        rangeCollectionView.dataSource = self
        rangeCollectionView.delegate = self
        rangeCollectionView.register(EpisodeRangeTabCell.self, forCellWithReuseIdentifier: EpisodeRangeTabCell.reuseId)
        view.addSubview(rangeCollectionView)

        dividerView.backgroundColor = Theme.hairline
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(dividerView)

        NSLayoutConstraint.activate([
            rangeCollectionView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            rangeCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rangeCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rangeCollectionView.heightAnchor.constraint(equalToConstant: 36),

            dividerView.topAnchor.constraint(equalTo: rangeCollectionView.bottomAnchor),
            dividerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dividerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dividerView.heightAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),
        ])
    }

    private func setupEpisodeGrid() {
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(0.2),
            heightDimension: .absolute(44)
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .absolute(44)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: 5)
        group.interItemSpacing = .fixed(8)

        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 8
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 14,
            leading: Theme.Space.lg,
            bottom: 24,
            trailing: Theme.Space.lg
        )

        let layout = UICollectionViewCompositionalLayout(section: section)
        gridCollectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        gridCollectionView.backgroundColor = .clear
        gridCollectionView.alwaysBounceVertical = true
        gridCollectionView.translatesAutoresizingMaskIntoConstraints = false
        gridCollectionView.dataSource = self
        gridCollectionView.delegate = self
        gridCollectionView.register(DramaEpisodeGridCell.self, forCellWithReuseIdentifier: DramaEpisodeGridCell.reuseId)
        view.addSubview(gridCollectionView)

        NSLayoutConstraint.activate([
            gridCollectionView.topAnchor.constraint(equalTo: dividerView.bottomAnchor),
            gridCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gridCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gridCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func updateSortButtonTitle() {
        var config = sortButton.configuration
        config?.attributedTitle = AttributedString(
            isReversed ? "倒序" : "正序",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .medium)])
        )
        sortButton.configuration = config
    }

    @objc private func didTapSort() {
        isReversed.toggle()
        updateSortButtonTitle()
        rebuildRanges(focusActiveEpisode: false)
        rangeCollectionView.reloadData()
        gridCollectionView.reloadData()
        if !ranges.isEmpty {
            rangeCollectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .left, animated: true)
        }
        gridCollectionView.setContentOffset(.zero, animated: false)
    }

    private var displayedEpisodes: [EpisodeItem] {
        guard ranges.indices.contains(selectedRangeIndex) else { return [] }
        return ranges[selectedRangeIndex].episodes
    }
}

extension DramaEpisodeSheetController: UICollectionViewDataSource, UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === rangeCollectionView {
            return ranges.count
        }
        return displayedEpisodes.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === rangeCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: EpisodeRangeTabCell.reuseId,
                for: indexPath
            ) as! EpisodeRangeTabCell
            let range = ranges[indexPath.item]
            cell.configure(title: range.title, selected: indexPath.item == selectedRangeIndex, accent: accent)
            return cell
        } else {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: DramaEpisodeGridCell.reuseId,
                for: indexPath
            ) as! DramaEpisodeGridCell
            let ep = displayedEpisodes[indexPath.item]
            cell.configure(
                number: ep.index + 1,
                badge: ep.badge,
                isActive: ep.index == currentEpisodeIndex,
                accent: accent,
                onAccentInk: Theme.accentOnFillInk(for: card.source)
            )
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if collectionView === rangeCollectionView {
            guard selectedRangeIndex != indexPath.item else { return }
            selectedRangeIndex = indexPath.item
            rangeCollectionView.reloadData()
            rangeCollectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
            gridCollectionView.reloadData()
            gridCollectionView.setContentOffset(.zero, animated: false)
        } else {
            guard displayedEpisodes.indices.contains(indexPath.item) else { return }
            let episode = displayedEpisodes[indexPath.item]
            let feedback = UISelectionFeedbackGenerator()
            feedback.selectionChanged()
            let callback = onSelectEpisode
            dismiss(animated: true) {
                callback(episode.index)
            }
        }
    }
}

// MARK: - Episode Sheet Cells

@MainActor
private final class EpisodeRangeTabCell: UICollectionViewCell {
    static let reuseId = "EpisodeRangeTabCell"

    private let titleLabel = UILabel()
    private let indicator = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = Theme.Font.tabularMeta(size: 13.5, weight: .medium)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        indicator.layer.cornerRadius = 1.25
        indicator.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(titleLabel)
        contentView.addSubview(indicator)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),

            indicator.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            indicator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1),
            indicator.widthAnchor.constraint(equalToConstant: 20),
            indicator.heightAnchor.constraint(equalToConstant: 2.5),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, selected: Bool, accent: UIColor) {
        titleLabel.text = title
        titleLabel.textColor = selected ? Theme.textPrimary : Theme.textSecondary
        titleLabel.font = Theme.Font.tabularMeta(size: 13.5, weight: selected ? .semibold : .medium)
        indicator.backgroundColor = accent
        indicator.isHidden = !selected
    }
}

@MainActor
private final class DramaEpisodeGridCell: UICollectionViewCell {
    static let reuseId = "DramaEpisodeGridCell"

    private let stack = UIStackView()
    private let playingIcon = UIImageView()
    private let numberLabel = UILabel()
    private let badgeLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.applyContinuousCorners(10)

        playingIcon.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        )
        playingIcon.isHidden = true

        numberLabel.font = Theme.Font.tabularMeta(size: 15, weight: .medium)
        numberLabel.textAlignment = .center

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(playingIcon)
        stack.addArrangedSubview(numberLabel)
        contentView.addSubview(stack)

        badgeLabel.font = .systemFont(ofSize: 9, weight: .bold)
        badgeLabel.textAlignment = .center
        badgeLabel.isHidden = true
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            badgeLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            badgeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -5),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(number: Int, badge: String, isActive: Bool, accent: UIColor, onAccentInk: UIColor) {
        numberLabel.text = "\(number)"
        if isActive {
            contentView.backgroundColor = accent
            numberLabel.textColor = onAccentInk
            numberLabel.font = Theme.Font.tabularMeta(size: 15, weight: .bold)
            playingIcon.tintColor = onAccentInk
            playingIcon.isHidden = false
            badgeLabel.textColor = onAccentInk.withAlphaComponent(0.9)
        } else {
            contentView.backgroundColor = Theme.surfaceElevated
            numberLabel.textColor = Theme.textPrimary
            numberLabel.font = Theme.Font.tabularMeta(size: 15, weight: .medium)
            playingIcon.isHidden = true
            badgeLabel.textColor = accent
        }

        if badge.isEmpty {
            badgeLabel.isHidden = true
        } else {
            badgeLabel.isHidden = false
            badgeLabel.text = badge
        }
    }
}

// MARK: - Helpers

@MainActor
private func applySoftDropShadow(to view: UIView) {
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowOpacity = 0.55
    view.layer.shadowRadius = 4
    view.layer.shadowOffset = CGSize(width: 0, height: 1.5)
}

@MainActor
private final class ShortFeedPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Multi-stop top readability gradient behind the modal player's status bar and floating glass HUD.
@MainActor
private final class ShortFeedTopScrimView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    private var gradientLayer: CAGradientLayer { layer as! CAGradientLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        gradientLayer.colors = [
            UIColor(white: 0, alpha: 0.54).cgColor,
            UIColor(white: 0, alpha: 0.30).cgColor,
            UIColor(white: 0, alpha: 0.10).cgColor,
            UIColor.clear.cgColor,
        ]
        gradientLayer.locations = [0.0, 0.44, 0.78, 1.0]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Circular glass control for standalone player top bar actions (Back / Clean Screen).
/// Uses native Liquid Glass on iOS 26+ and falls back to frosted dark glass on iOS 17–25.
@MainActor
private final class ShortFeedGlassCircleButton: UIControl {
    private let effectView = UIVisualEffectView()
    private let fallbackTint = UIView()
    private let iconView = UIImageView()
    private var isActiveState = false

    init(systemName: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark

        effectView.isUserInteractionEnabled = false
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        fallbackTint.isUserInteractionEnabled = false
        fallbackTint.translatesAutoresizingMaskIntoConstraints = false
        effectView.contentView.addSubview(fallbackTint)

        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .white
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        effectView.contentView.addSubview(iconView)

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            fallbackTint.topAnchor.constraint(equalTo: effectView.contentView.topAnchor),
            fallbackTint.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor),
            fallbackTint.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor),
            fallbackTint.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: effectView.contentView.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: effectView.contentView.centerYAnchor),
        ])

        applyGlassStyle(active: false)
        setSymbol(systemName, active: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if #unavailable(iOS 26.0) {
            let radius = min(bounds.width, bounds.height) * 0.5
            effectView.layer.cornerRadius = radius
            effectView.clipsToBounds = true
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = max(0, (44 - bounds.width) * 0.5)
        let dy = max(0, (44 - bounds.height) * 0.5)
        return bounds.insetBy(dx: -dx, dy: -dy).contains(point)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.91, y: 0.91) : .identity
                self.iconView.alpha = self.isHighlighted ? 0.72 : 1.0
            }
        }
    }

    func setSymbol(_ systemName: String, active: Bool) {
        iconView.image = UIImage(
            systemName: systemName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        if active != isActiveState {
            isActiveState = active
            applyGlassStyle(active: active)
        }
    }

    private func applyGlassStyle(active: Bool) {
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .clear)
            glass.isInteractive = true
            glass.tintColor = active
                ? UIColor(white: 1.0, alpha: 0.24)
                : UIColor(white: 0.06, alpha: 0.24)
            effectView.effect = glass
            effectView.cornerConfiguration = .capsule()
            fallbackTint.isHidden = true
        } else {
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            effectView.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)
            effectView.layer.borderColor = UIColor(white: 1.0, alpha: active ? 0.30 : 0.20).cgColor
            fallbackTint.isHidden = false
            fallbackTint.backgroundColor = active
                ? UIColor(white: 1.0, alpha: 0.16)
                : UIColor(white: 0.06, alpha: 0.22)
        }
    }
}

/// Unified capsule glass container for the modal player's center title / episode or mode badge.
@MainActor
private final class ShortFeedGlassCapsuleControl: UIControl {
    private let effectView = UIVisualEffectView()
    private let fallbackTint = UIView()
    private let interactive: Bool

    var contentContainer: UIView { effectView.contentView }

    init(interactive: Bool) {
        self.interactive = interactive
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        overrideUserInterfaceStyle = .dark

        effectView.isUserInteractionEnabled = false
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        fallbackTint.isUserInteractionEnabled = false
        fallbackTint.translatesAutoresizingMaskIntoConstraints = false
        effectView.contentView.addSubview(fallbackTint)

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            fallbackTint.topAnchor.constraint(equalTo: effectView.contentView.topAnchor),
            fallbackTint.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor),
            fallbackTint.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor),
            fallbackTint.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor),
        ])

        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .clear)
            glass.isInteractive = interactive
            glass.tintColor = UIColor(white: 0.06, alpha: 0.28)
            effectView.effect = glass
            effectView.cornerConfiguration = .capsule()
            fallbackTint.isHidden = true
        } else {
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            effectView.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)
            effectView.layer.borderColor = UIColor(white: 1.0, alpha: 0.20).cgColor
            fallbackTint.isHidden = false
            fallbackTint.backgroundColor = UIColor(white: 0.06, alpha: 0.24)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if #unavailable(iOS 26.0) {
            effectView.layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
            effectView.clipsToBounds = true
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard interactive else { return }
            UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
                self.contentContainer.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }
}
