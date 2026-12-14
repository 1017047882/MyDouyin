import AVFoundation
import UIKit

@MainActor
final class NovelReaderViewController: UIViewController {

    private let book: MediaCard
    private let store: AppStore
    private var currentChapterIndex: Int
    private var chapterData: ReadChapterData

    private var isHUDVisible: Bool = false
    private var isTTSActive: Bool = false
    private var bookmarkedChapters: Set<Int> = []

    // Reading canvas
    private let scrollView = UIScrollView()
    private let readingColumn = UIStackView()
    private let chapterTitleLabel = UILabel()
    private let chapterMetaLabel = UILabel()
    /// A locked chapter's reason, or the core's font notice.
    private let noticeLabel = UILabel()
    private let loadingSpinner = UIActivityIndicatorView(style: .medium)
    /// One label per paragraph, so TTS can highlight one and progress can name the one on screen.
    private let paragraphStack = UIStackView()
    private var paragraphLabels: [UILabel] = []
    private let chapterNavRow = UIStackView()
    private let prevChapterButton = UIButton(type: .system)
    private let nextChapterButton = UIButton(type: .system)

    // Persistent minimal footer
    private let bottomEdgeFadeView = ReaderEdgeFadeView()
    private let footerBar = UIView()
    private let footerChapterLabel = UILabel()
    private let footerProgressLabel = UILabel()

    // Floating Top HUD
    private let topHUD = UIView()
    private let backButton = UIButton(type: .system)
    private let topTitleLabel = UILabel()
    private let ttsButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)

    // TTS active indicator pill
    private let ttsBanner = UIView()
    private let ttsBannerLabel = UILabel()

    // Floating Bottom Control Panel
    private let bottomPanel = UIView()
    private let sliderPrevButton = UIButton(type: .system)
    private let chapterSlider = UISlider()
    private let sliderNextButton = UIButton(type: .system)
    private let sliderPreviewLabel = UILabel()

    private let fontDecreaseButton = UIButton(type: .system)
    private let fontSizeLabel = UILabel()
    private let fontIncreaseButton = UIButton(type: .system)
    private var themeSwatchButtons: [UIButton] = []

    private let tocButton = UIButton(type: .system)
    private let pageModeButton = UIButton(type: .system)
    private let autoReadButton = UIButton(type: .system)

    private nonisolated(unsafe) var autoScrollTimer: Timer?

    /// The book's chapters from the core's detail (`EpisodeItem.id` is the chapter's item id).
    private var toc: [EpisodeItem] = []
    private var loadToken = 0
    private var isChapterLoading = false
    private let tts = NativeTTSPlayer()
    private var spokenParagraph: Int?
    /// Whether TTS should go on reading once the next chapter has loaded.
    private var continueTTSAfterLoad = false
    private var usesCore: Bool { store.coreRepository != nil }

    private var accentColor: UIColor { Theme.accent(for: .fanqie) }
    private var paperTheme: ReaderPaperTheme { store.settings.readerPaperTheme }
    private var fontSize: CGFloat { store.settings.readerFontSize }
    private var isPagedMode: Bool { store.settings.readerPagedMode }
    private var autoScrollWPM: Int { store.settings.readerAutoScrollWPM }

    // MARK: - Init

    init(book: MediaCard, chapterIndex: Int, store: AppStore) {
        self.book = book
        self.store = store
        self.currentChapterIndex = max(0, chapterIndex)
        self.chapterData = store.coreRepository == nil
            ? store.repository.chapter(for: book, chapterIndex: max(0, chapterIndex))
            : ReadChapterData(
                bookId: book.id, bookTitle: book.title, author: book.author, chapterIndex: max(0, chapterIndex),
                totalChapters: max(book.totalEpisodes, 1), title: book.title, wordCount: 0, paragraphs: [], tocTitles: []
            )
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        autoScrollTimer?.invalidate()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        paperTheme == .oledInk ? .lightContent : .darkContent
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        setupFooter()
        setupReadingCanvas()
        setupTopHUD()
        setupBottomPanel()
        applyPaperTheme()
        renderChapter(scrollToTop: true)
        setHUDVisible(false, animated: false)

        tts.onParagraphChanged = { [weak self] index in self?.highlightSpokenParagraph(index) }
        tts.onChapterFinished = { [weak self] in self?.ttsFinishedChapter() }
        if usesCore { openInitialChapter() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        store.recordHistory(book)
        syncAutoScrollTimer()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopAutoScrollTimer()
        saveProgress()
        if isBeingDismissed { tts.stop() }
    }

    // MARK: - Layout Setup

    private func setupReadingCanvas() {
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        scrollView.clipsToBounds = true
        scrollView.contentInset = UIEdgeInsets(top: 16, left: 0, bottom: 28, right: 0)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(scrollView, belowSubview: bottomEdgeFadeView)

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleCanvasTap(_:)))
        tapGesture.delegate = self
        scrollView.addGestureRecognizer(tapGesture)
        scrollView.delegate = self

        readingColumn.axis = .vertical
        readingColumn.spacing = 18
        readingColumn.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(readingColumn)

        chapterTitleLabel.numberOfLines = 0
        chapterMetaLabel.font = Theme.Font.meta()

        let headerStack = UIStackView(arrangedSubviews: [chapterTitleLabel, chapterMetaLabel])
        headerStack.axis = .vertical
        headerStack.spacing = 6

        noticeLabel.numberOfLines = 0
        noticeLabel.font = .systemFont(ofSize: 14, weight: .medium)
        noticeLabel.textColor = accentColor
        noticeLabel.isHidden = true

        paragraphStack.axis = .vertical
        loadingSpinner.hidesWhenStopped = true

        chapterNavRow.axis = .horizontal
        chapterNavRow.distribution = .fillEqually
        chapterNavRow.spacing = Theme.Space.md

        configureChapterNavButton(prevChapterButton, title: "上一章", symbol: "chevron.left", trailingIcon: false, action: #selector(didTapPrevChapter))
        configureChapterNavButton(nextChapterButton, title: "下一章", symbol: "chevron.right", trailingIcon: true, action: #selector(didTapNextChapter))

        chapterNavRow.addArrangedSubview(prevChapterButton)
        chapterNavRow.addArrangedSubview(nextChapterButton)

        let navSpacer = UIView()
        navSpacer.heightAnchor.constraint(equalToConstant: 12).isActive = true

        readingColumn.addArrangedSubview(headerStack)
        readingColumn.addArrangedSubview(loadingSpinner)
        readingColumn.addArrangedSubview(noticeLabel)
        readingColumn.addArrangedSubview(paragraphStack)
        readingColumn.addArrangedSubview(navSpacer)
        readingColumn.addArrangedSubview(chapterNavRow)

        let maxMeasure = readingColumn.widthAnchor.constraint(lessThanOrEqualToConstant: 660)
        let maxFrameWidth = readingColumn.widthAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.widthAnchor, constant: -44)
        let fullWidth = readingColumn.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -44)
        fullWidth.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),

            readingColumn.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            readingColumn.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            readingColumn.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            maxFrameWidth,
            fullWidth,
            maxMeasure,
        ])
    }

    private func setupFooter() {
        bottomEdgeFadeView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomEdgeFadeView)

        footerBar.isUserInteractionEnabled = false
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerBar)

        footerChapterLabel.font = Theme.Font.meta()
        footerChapterLabel.lineBreakMode = .byTruncatingTail
        footerChapterLabel.translatesAutoresizingMaskIntoConstraints = false

        footerProgressLabel.font = Theme.Font.tabularMeta(size: 11, weight: .medium)
        footerProgressLabel.textAlignment = .right
        footerProgressLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        footerProgressLabel.translatesAutoresizingMaskIntoConstraints = false

        footerBar.addSubview(footerChapterLabel)
        footerBar.addSubview(footerProgressLabel)

        NSLayoutConstraint.activate([
            bottomEdgeFadeView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomEdgeFadeView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomEdgeFadeView.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            bottomEdgeFadeView.heightAnchor.constraint(equalToConstant: 36),

            footerBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 22),
            footerBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -22),
            footerBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -4),
            footerBar.heightAnchor.constraint(equalToConstant: 24),

            footerChapterLabel.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor),
            footerChapterLabel.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            footerChapterLabel.trailingAnchor.constraint(lessThanOrEqualTo: footerProgressLabel.leadingAnchor, constant: -12),

            footerProgressLabel.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor),
            footerProgressLabel.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
        ])
    }

    private func setupTopHUD() {
        topHUD.translatesAutoresizingMaskIntoConstraints = false
        topHUD.layer.shadowColor = UIColor.black.cgColor
        topHUD.layer.shadowOpacity = 0.08
        topHUD.layer.shadowRadius = 10
        topHUD.layer.shadowOffset = CGSize(width: 0, height: 3)
        view.addSubview(topHUD)

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        topHUD.addSubview(row)

        configureTopIcon(backButton, symbol: "chevron.backward", action: #selector(didTapBack))

        topTitleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        topTitleLabel.lineBreakMode = .byTruncatingTail
        topTitleLabel.text = book.title

        configureTopIcon(ttsButton, symbol: "headphones", action: #selector(didTapTTS))
        configureTopIcon(bookmarkButton, symbol: "bookmark", action: #selector(didTapBookmark))

        row.addArrangedSubview(backButton)
        row.addArrangedSubview(topTitleLabel)
        row.addArrangedSubview(UIView())
        row.addArrangedSubview(ttsButton)
        row.addArrangedSubview(bookmarkButton)

        // Floating TTS badge when active
        ttsBanner.applyContinuousCorners(16)
        ttsBanner.isHidden = true
        ttsBanner.translatesAutoresizingMaskIntoConstraints = false
        ttsBannerLabel.font = Theme.Font.tabularMeta(size: 12, weight: .semibold)
        ttsBannerLabel.textColor = .white
        ttsBannerLabel.text = ttsBannerText
        ttsBanner.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(didTapTTSBanner)))
        ttsBannerLabel.translatesAutoresizingMaskIntoConstraints = false
        ttsBanner.addSubview(ttsBannerLabel)
        view.addSubview(ttsBanner)

        NSLayoutConstraint.activate([
            topHUD.topAnchor.constraint(equalTo: view.topAnchor),
            topHUD.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topHUD.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            row.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            row.leadingAnchor.constraint(equalTo: topHUD.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: topHUD.trailingAnchor, constant: -10),
            row.bottomAnchor.constraint(equalTo: topHUD.bottomAnchor, constant: -8),
            row.heightAnchor.constraint(equalToConstant: 44),

            ttsBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 54),
            ttsBanner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            ttsBannerLabel.topAnchor.constraint(equalTo: ttsBanner.topAnchor, constant: 6),
            ttsBannerLabel.bottomAnchor.constraint(equalTo: ttsBanner.bottomAnchor, constant: -6),
            ttsBannerLabel.leadingAnchor.constraint(equalTo: ttsBanner.leadingAnchor, constant: 14),
            ttsBannerLabel.trailingAnchor.constraint(equalTo: ttsBanner.trailingAnchor, constant: -14),
        ])
    }

    private func setupBottomPanel() {
        bottomPanel.applyContinuousCorners(Theme.Radius.sheet)
        bottomPanel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        bottomPanel.layer.shadowColor = UIColor.black.cgColor
        bottomPanel.layer.shadowOpacity = 0.16
        bottomPanel.layer.shadowRadius = 18
        bottomPanel.layer.shadowOffset = CGSize(width: 0, height: -4)
        bottomPanel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomPanel)

        let panelStack = UIStackView()
        panelStack.axis = .vertical
        panelStack.spacing = 14
        panelStack.translatesAutoresizingMaskIntoConstraints = false
        bottomPanel.addSubview(panelStack)

        // Row 1: Chapter progress slider + preview
        sliderPreviewLabel.font = Theme.Font.tabularMeta(size: 12, weight: .medium)
        sliderPreviewLabel.textAlignment = .center

        let sliderRow = UIStackView()
        sliderRow.axis = .horizontal
        sliderRow.alignment = .center
        sliderRow.spacing = 10

        sliderPrevButton.setTitle("上一章", for: .normal)
        sliderPrevButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        sliderPrevButton.addTarget(self, action: #selector(didTapPrevChapter), for: .touchUpInside)

        chapterSlider.minimumTrackTintColor = accentColor
        chapterSlider.addTarget(self, action: #selector(chapterSliderChanged), for: .valueChanged)
        chapterSlider.addTarget(self, action: #selector(chapterSliderEnded), for: [.touchUpInside, .touchUpOutside])

        sliderNextButton.setTitle("下一章", for: .normal)
        sliderNextButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        sliderNextButton.addTarget(self, action: #selector(didTapNextChapter), for: .touchUpInside)

        sliderRow.addArrangedSubview(sliderPrevButton)
        sliderRow.addArrangedSubview(chapterSlider)
        sliderRow.addArrangedSubview(sliderNextButton)

        // Row 2: Font size + Paper Theme swatches
        let styleRow = UIStackView()
        styleRow.axis = .horizontal
        styleRow.alignment = .center
        styleRow.spacing = 10

        configureFontStepButton(fontDecreaseButton, title: "A-", action: #selector(didTapFontSmaller))
        fontSizeLabel.font = Theme.Font.tabularMeta(size: 13, weight: .semibold)
        fontSizeLabel.textAlignment = .center
        fontSizeLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        configureFontStepButton(fontIncreaseButton, title: "A+", action: #selector(didTapFontLarger))

        let fontGroup = UIStackView(arrangedSubviews: [fontDecreaseButton, fontSizeLabel, fontIncreaseButton])
        fontGroup.axis = .horizontal
        fontGroup.alignment = .center
        fontGroup.spacing = 6

        let swatchesGroup = UIStackView()
        swatchesGroup.axis = .horizontal
        swatchesGroup.alignment = .center
        swatchesGroup.spacing = 10

        for (idx, theme) in ReaderPaperTheme.allCases.enumerated() {
            let swatch = UIButton(type: .system)
            swatch.tag = idx
            swatch.layer.cornerRadius = 18
            swatch.clipsToBounds = true
            swatch.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: 36),
                swatch.heightAnchor.constraint(equalToConstant: 36),
            ])
            swatch.addTarget(self, action: #selector(didSelectPaperTheme(_:)), for: .touchUpInside)
            swatch.accessibilityLabel = theme.rawValue
            themeSwatchButtons.append(swatch)
            swatchesGroup.addArrangedSubview(swatch)
        }

        styleRow.addArrangedSubview(fontGroup)
        styleRow.addArrangedSubview(UIView())
        styleRow.addArrangedSubview(swatchesGroup)

        // Row 3: TOC / Page Mode / Auto Scroll
        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 10

        configureBottomActionButton(tocButton, symbol: "list.bullet", title: "目录", action: #selector(didTapTOC))
        configureBottomActionButton(pageModeButton, symbol: "book.pages", title: "滚动阅读", action: #selector(didTapTogglePageMode))
        configureBottomActionButton(autoReadButton, symbol: "arrow.down.circle", title: "自动阅读", action: #selector(didTapCycleAutoRead))

        actionsRow.addArrangedSubview(tocButton)
        actionsRow.addArrangedSubview(pageModeButton)
        actionsRow.addArrangedSubview(autoReadButton)

        panelStack.addArrangedSubview(sliderPreviewLabel)
        panelStack.addArrangedSubview(sliderRow)
        panelStack.addArrangedSubview(styleRow)
        panelStack.addArrangedSubview(actionsRow)

        NSLayoutConstraint.activate([
            bottomPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            panelStack.topAnchor.constraint(equalTo: bottomPanel.topAnchor, constant: 16),
            panelStack.leadingAnchor.constraint(equalTo: bottomPanel.leadingAnchor, constant: 20),
            panelStack.trailingAnchor.constraint(equalTo: bottomPanel.trailingAnchor, constant: -20),
            panelStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
        ])
    }

    private func configureTopIcon(_ button: UIButton, symbol: String, action: Selector) {
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        button.configuration = cfg
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    private func configureFontStepButton(_ button: UIButton, title: String, action: Selector) {
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        cfg.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)])
        )
        button.configuration = cfg
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func configureBottomActionButton(_ button: UIButton, symbol: String, title: String, action: Selector) {
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = 11
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8)
        cfg.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .semibold)])
        )
        button.configuration = cfg
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func configureChapterNavButton(_ button: UIButton, title: String, symbol: String, trailingIcon: Bool, action: Selector) {
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = 12
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        cfg.imagePlacement = trailingIcon ? .trailing : .leading
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        cfg.attributedTitle = AttributedString(
            title,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)])
        )
        button.configuration = cfg
        button.heightAnchor.constraint(equalToConstant: 46).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    // MARK: - Rendering & Theming

    private func applyPaperTheme() {
        let colors = Theme.readerColors(for: paperTheme)
        overrideUserInterfaceStyle = (paperTheme == .oledInk) ? .dark : .light
        setNeedsStatusBarAppearanceUpdate()

        view.backgroundColor = colors.background
        scrollView.backgroundColor = colors.background
        footerBar.backgroundColor = colors.background
        bottomEdgeFadeView.configure(paperColor: colors.background)

        chapterTitleLabel.textColor = colors.ink
        chapterMetaLabel.textColor = colors.inkDim
        footerChapterLabel.textColor = colors.inkDim
        footerProgressLabel.textColor = colors.inkDim

        topHUD.backgroundColor = colors.surface.withAlphaComponent(0.96)
        topTitleLabel.textColor = colors.ink
        backButton.tintColor = colors.ink
        ttsButton.tintColor = isTTSActive ? accentColor : colors.ink
        bookmarkButton.tintColor = bookmarkedChapters.contains(currentChapterIndex) ? accentColor : colors.ink
        ttsBanner.backgroundColor = accentColor

        bottomPanel.backgroundColor = colors.surface.withAlphaComponent(0.98)
        sliderPreviewLabel.textColor = colors.inkDim
        sliderPrevButton.setTitleColor(colors.ink, for: .normal)
        sliderNextButton.setTitleColor(colors.ink, for: .normal)
        chapterSlider.maximumTrackTintColor = colors.inkDim.withAlphaComponent(0.25)
        fontSizeLabel.textColor = colors.ink

        for btn in [fontDecreaseButton, fontIncreaseButton, tocButton, pageModeButton, autoReadButton, prevChapterButton, nextChapterButton] {
            var cfg = btn.configuration
            cfg?.baseBackgroundColor = colors.background
            cfg?.baseForegroundColor = colors.ink
            btn.configuration = cfg
        }

        for (idx, theme) in ReaderPaperTheme.allCases.enumerated() where themeSwatchButtons.indices.contains(idx) {
            let swatch = themeSwatchButtons[idx]
            let swatchColors = Theme.readerColors(for: theme)
            let isSelected = theme == paperTheme
            swatch.backgroundColor = swatchColors.background
            swatch.layer.borderWidth = isSelected ? 2.5 : 1.0
            swatch.layer.borderColor = (isSelected ? accentColor : colors.inkDim.withAlphaComponent(0.35)).cgColor
            swatch.tintColor = swatchColors.ink
            swatch.setImage(
                isSelected ? UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)) : nil,
                for: .normal
            )
        }

        refreshControlStates()
        renderBodyTypography()
    }

    /// Chapter titles for the slider and TOC: the core's episode list, else the catalogue's.
    private var chapterTitles: [String] {
        toc.isEmpty ? chapterData.tocTitles : toc.map(\.title)
    }

    private var chapterCount: Int {
        max(chapterData.totalChapters, chapterTitles.count, 1)
    }

    private var hasPrevChapter: Bool {
        usesCore ? !chapterData.prevItemId.isEmpty : currentChapterIndex > 0
    }

    private var hasNextChapter: Bool {
        usesCore ? !chapterData.nextItemId.isEmpty : currentChapterIndex + 1 < chapterTitles.count
    }

    /// Shows `chapterData`; `scrollToParagraph` lands on a resume point instead of the top.
    private func renderChapter(scrollToTop: Bool, scrollToParagraph: Int? = nil) {
        chapterTitleLabel.text = chapterData.title
        chapterTitleLabel.font = .systemFont(ofSize: min(fontSize + 6, 30), weight: .bold)
        let author = chapterData.author.isEmpty ? book.author : chapterData.author
        chapterMetaLabel.text = [author, chapterData.wordCount > 0 ? "本章约 \(chapterData.wordCount) 字" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")

        let notice = chapterData.locked && chapterData.notice.isEmpty ? "本章为付费章节，暂时无法阅读" : chapterData.notice
        noticeLabel.text = notice
        noticeLabel.isHidden = notice.isEmpty

        renderBodyTypography()

        let pct = max(1, Int(round(Double(currentChapterIndex + 1) / Double(chapterCount) * 100.0)))
        footerChapterLabel.text = chapterData.title
        footerProgressLabel.text = "第 \(currentChapterIndex + 1) / \(chapterCount) 章 · \(pct)%"

        let maxTocIdx = max(1, chapterCount - 1)
        chapterSlider.minimumValue = 0
        chapterSlider.maximumValue = Float(maxTocIdx)
        chapterSlider.value = Float(min(currentChapterIndex, maxTocIdx))
        chapterSlider.isEnabled = !usesCore || !toc.isEmpty
        sliderPreviewLabel.text = "\(chapterData.title)  (\(currentChapterIndex + 1)/\(chapterCount))"

        prevChapterButton.isEnabled = hasPrevChapter
        prevChapterButton.alpha = prevChapterButton.isEnabled ? 1 : 0.4
        nextChapterButton.isEnabled = hasNextChapter
        nextChapterButton.alpha = nextChapterButton.isEnabled ? 1 : 0.4

        refreshBookmarkVisual()

        if let paragraph = scrollToParagraph, paragraph > 0 {
            view.layoutIfNeeded()
            scrollToParagraphLabel(paragraph, animated: false)
        } else if scrollToTop {
            scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.contentInset.top), animated: false)
        }
    }

    // MARK: - Core chapters

    /// The chapter the reader opened with: where the book was left (an empty item id lets the core
    /// resume, paragraph included) unless another chapter was asked for, which maps through the TOC.
    private func openInitialChapter() {
        guard let repository = store.coreRepository else { return }
        let requested = currentChapterIndex
        let resumes = requested == 0 || requested == max(0, book.episode - 1)
        if resumes {
            loadChapter(itemId: "", direction: 0)
        } else {
            isChapterLoading = true
            loadingSpinner.startAnimating()
        }
        let book = book
        Task { [weak self] in
            let detail = try? await repository.detail(for: book)
            guard let self else { return }
            self.toc = detail?.routes.first?.episodes ?? []
            if !resumes {
                let itemId = self.toc.indices.contains(requested) ? self.toc[requested].id : ""
                self.loadChapter(itemId: itemId, direction: 0)
            } else if !self.isChapterLoading {
                self.renderChapter(scrollToTop: false)
            }
        }
    }

    /// Fetches chapter `itemId` ("" for where the book was left) and shows it.
    private func loadChapter(itemId: String, direction: CGFloat) {
        guard let repository = store.coreRepository else { return }
        saveProgress()
        loadToken += 1
        let token = loadToken
        isChapterLoading = true
        loadingSpinner.startAnimating()
        let bookId = book.id
        Task { [weak self] in
            do {
                let chapter = try await repository.chapter(bookId: bookId, itemId: itemId)
                guard let self, token == self.loadToken else { return }
                self.finishLoading()
                self.chapterData = chapter
                self.currentChapterIndex = chapter.chapterIndex
                self.animateChapterChange(direction: direction, resumeParagraph: itemId.isEmpty ? chapter.resumeParagraph : nil)
                self.saveProgress()
                if self.continueTTSAfterLoad {
                    self.continueTTSAfterLoad = false
                    self.tts.speak(self.chapterData.paragraphs, from: 0)
                }
            } catch {
                guard let self, token == self.loadToken else { return }
                self.finishLoading()
                self.continueTTSAfterLoad = false
                ToastPresenter.show("章节加载失败：\(PlaybackEngine.message(for: error))", in: self)
            }
        }
    }

    private func finishLoading() {
        isChapterLoading = false
        loadingSpinner.stopAnimating()
    }

    private func animateChapterChange(direction: CGFloat, resumeParagraph: Int?) {
        if isPagedMode && direction != 0 {
            readingColumn.alpha = 0.2
            readingColumn.transform = CGAffineTransform(translationX: direction > 0 ? 28 : -28, y: 0)
            renderChapter(scrollToTop: true)
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                self.readingColumn.alpha = 1
                self.readingColumn.transform = .identity
            }
        } else {
            renderChapter(scrollToTop: true, scrollToParagraph: resumeParagraph)
        }
    }

    /// The first paragraph whose bottom is below the top of the visible text.
    private var visibleParagraph: Int {
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let shown = paragraphLabels.prefix(chapterData.locked ? 0 : chapterData.paragraphs.count)
        for (index, label) in shown.enumerated() {
            let frame = label.convert(label.bounds, to: scrollView)
            if frame.maxY > top { return index }
        }
        return max(0, shown.count - 1)
    }

    private func saveProgress() {
        guard let client = store.coreClient, !chapterData.itemId.isEmpty, !isChapterLoading else { return }
        let progress = CoreReadProgress(
            bookId: chapterData.bookId.isEmpty ? book.id : chapterData.bookId,
            itemId: chapterData.itemId,
            paragraph: spokenParagraph ?? visibleParagraph
        )
        Task { try? await client.saveReadProgress(progress) }
    }

    private func scrollToParagraphLabel(_ index: Int, animated: Bool) {
        guard paragraphLabels.indices.contains(index) else { return }
        let frame = paragraphLabels[index].convert(paragraphLabels[index].bounds, to: scrollView)
        let maxY = max(-scrollView.adjustedContentInset.top, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let target = min(max(frame.minY - 24, -scrollView.adjustedContentInset.top), maxY)
        scrollView.setContentOffset(CGPoint(x: 0, y: target), animated: animated)
    }

    // MARK: - TTS

    private func highlightSpokenParagraph(_ index: Int) {
        spokenParagraph = index
        renderParagraphHighlight()
        scrollToParagraphLabel(index, animated: true)
    }

    private func renderParagraphHighlight() {
        for (index, label) in paragraphLabels.enumerated() {
            label.backgroundColor = index == spokenParagraph ? accentColor.withAlphaComponent(0.14) : .clear
        }
    }

    private func ttsFinishedChapter() {
        spokenParagraph = nil
        renderParagraphHighlight()
        guard hasNextChapter else {
            setTTSActive(false)
            ToastPresenter.show("已读完最新章节", in: self)
            return
        }
        if usesCore {
            continueTTSAfterLoad = true
            loadChapter(itemId: chapterData.nextItemId, direction: 1)
        } else {
            transitionToChapter(currentChapterIndex + 1, direction: 1)
            tts.speak(chapterData.paragraphs, from: 0)
        }
    }

    private func setTTSActive(_ active: Bool) {
        isTTSActive = active
        ttsBanner.isHidden = !active
        ttsButton.tintColor = active ? accentColor : Theme.readerColors(for: paperTheme).ink
        if active {
            tts.speak(chapterData.paragraphs, from: visibleParagraph)
        } else {
            tts.stop()
            continueTTSAfterLoad = false
            spokenParagraph = nil
            renderParagraphHighlight()
        }
    }

    private func renderBodyTypography() {
        let colors = Theme.readerColors(for: paperTheme)
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = fontSize * 2
        style.lineSpacing = fontSize * 0.65
        style.paragraphSpacing = fontSize * 0.85
        style.lineBreakMode = .byWordWrapping

        let bodyFont = UIFont(name: "PingFangSC-Regular", size: fontSize) ?? .systemFont(ofSize: fontSize, weight: .regular)
        paragraphStack.spacing = fontSize * 0.85
        let paragraphs = chapterData.locked ? [] : chapterData.paragraphs
        while paragraphLabels.count < paragraphs.count {
            let label = UILabel()
            label.numberOfLines = 0
            label.applyContinuousCorners(6)
            paragraphLabels.append(label)
            paragraphStack.addArrangedSubview(label)
        }
        for (index, label) in paragraphLabels.enumerated() {
            label.isHidden = index >= paragraphs.count
            label.attributedText = index < paragraphs.count
                ? NSAttributedString(string: paragraphs[index], attributes: [.font: bodyFont, .foregroundColor: colors.ink, .paragraphStyle: style])
                : nil
        }
        renderParagraphHighlight()
        fontSizeLabel.text = "\(Int(fontSize))"
    }

    private func refreshControlStates() {
        let colors = Theme.readerColors(for: paperTheme)

        var modeCfg = pageModeButton.configuration
        modeCfg?.image = UIImage(
            systemName: isPagedMode ? "book.pages.fill" : "scroll",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        modeCfg?.attributedTitle = AttributedString(
            isPagedMode ? "翻页" : "滚动",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .semibold)])
        )
        modeCfg?.baseForegroundColor = isPagedMode ? accentColor : colors.ink
        pageModeButton.configuration = modeCfg

        let autoTitle: String
        switch autoScrollWPM {
        case 180: autoTitle = "自动 · 慢"
        case 260: autoTitle = "自动 · 中"
        case 380: autoTitle = "自动 · 快"
        default: autoTitle = "自动阅读"
        }
        var autoCfg = autoReadButton.configuration
        autoCfg?.attributedTitle = AttributedString(
            autoTitle,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .semibold)])
        )
        autoCfg?.baseForegroundColor = autoScrollWPM > 0 ? accentColor : colors.ink
        autoReadButton.configuration = autoCfg
    }

    private func refreshBookmarkVisual() {
        let marked = bookmarkedChapters.contains(currentChapterIndex)
        var cfg = bookmarkButton.configuration
        cfg?.image = UIImage(
            systemName: marked ? "bookmark.fill" : "bookmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        bookmarkButton.configuration = cfg
        bookmarkButton.tintColor = marked ? accentColor : Theme.readerColors(for: paperTheme).ink
    }

    private func setHUDVisible(_ visible: Bool, animated: Bool) {
        isHUDVisible = visible
        let apply = {
            self.topHUD.alpha = visible ? 1 : 0
            self.topHUD.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: -16)
            self.bottomPanel.alpha = visible ? 1 : 0
            self.bottomPanel.transform = visible ? .identity : CGAffineTransform(translationX: 0, y: 24)
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut], animations: apply)
        } else {
            apply()
        }
        topHUD.isUserInteractionEnabled = visible
        bottomPanel.isUserInteractionEnabled = visible
        syncAutoScrollTimer()
    }

    private func transitionToChapter(_ index: Int, direction: CGFloat) {
        let clamped = min(max(0, index), chapterCount - 1)
        guard clamped != currentChapterIndex else { return }
        if usesCore {
            let itemId: String
            if clamped == currentChapterIndex + 1, hasNextChapter {
                itemId = chapterData.nextItemId
            } else if clamped == currentChapterIndex - 1, hasPrevChapter {
                itemId = chapterData.prevItemId
            } else if toc.indices.contains(clamped) {
                itemId = toc[clamped].id
            } else {
                return
            }
            if isTTSActive { setTTSActive(false) }
            loadChapter(itemId: itemId, direction: direction)
            return
        }
        currentChapterIndex = clamped
        chapterData = store.repository.chapter(for: book, chapterIndex: clamped)
        animateChapterChange(direction: direction, resumeParagraph: nil)
    }

    // MARK: - Auto Scroll

    private func syncAutoScrollTimer() {
        stopAutoScrollTimer()
        guard autoScrollWPM > 0, !isHUDVisible else { return }
        let pointsPerTick: CGFloat
        switch autoScrollWPM {
        case 180: pointsPerTick = 0.6
        case 260: pointsPerTick = 1.1
        default: pointsPerTick = 1.8
        }
        autoScrollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepAutoScroll(delta: pointsPerTick)
            }
        }
    }

    private func stopAutoScrollTimer() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    private func stepAutoScroll(delta: CGFloat) {
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let nextY = scrollView.contentOffset.y + delta
        if nextY >= maxY {
            guard !isChapterLoading else { return }
            if hasNextChapter {
                transitionToChapter(currentChapterIndex + 1, direction: 1)
            } else {
                store.settings.readerAutoScrollWPM = 0
                refreshControlStates()
                stopAutoScrollTimer()
            }
        } else {
            scrollView.contentOffset.y = nextY
        }
    }

    // MARK: - Actions

    @objc private func handleCanvasTap(_ gesture: UITapGestureRecognizer) {
        let loc = gesture.location(in: view)
        if isPagedMode && !isHUDVisible {
            let width = max(view.bounds.width, 1)
            if loc.x < width * 0.26 {
                transitionToChapter(currentChapterIndex - 1, direction: -1)
                return
            } else if loc.x > width * 0.74 {
                transitionToChapter(currentChapterIndex + 1, direction: 1)
                return
            }
        }
        setHUDVisible(!isHUDVisible, animated: true)
    }

    @objc private func didTapBack() {
        stopAutoScrollTimer()
        dismiss(animated: true)
    }

    private static let ttsSpeeds: [Float] = [1.0, 1.25, 1.5, 0.8]
    private var ttsSpeedIndex = 0

    private var ttsBannerText: String {
        let speed = Self.ttsSpeeds[ttsSpeedIndex]
        return "♪ 番茄听书中 · \(speed == 1 ? "1.0" : String(format: "%.2g", speed))x · 点此变速"
    }

    /// Cycles the reading speed; AVSpeech's default rate is 1.0x.
    @objc private func didTapTTSBanner() {
        ttsSpeedIndex = (ttsSpeedIndex + 1) % Self.ttsSpeeds.count
        tts.setRate(AVSpeechUtteranceDefaultSpeechRate * Self.ttsSpeeds[ttsSpeedIndex])
        ttsBannerLabel.text = ttsBannerText
    }

    @objc private func didTapTTS() {
        if isTTSActive, tts.isPaused {
            tts.resume()
            ToastPresenter.show("继续朗读", in: self)
            return
        }
        guard isTTSActive || !chapterData.paragraphs.isEmpty else {
            ToastPresenter.show("本章没有可朗读的正文", in: self)
            return
        }
        setTTSActive(!isTTSActive)
        ToastPresenter.show(isTTSActive ? "已开启番茄听书朗读" : "已停止听书朗读", in: self)
    }

    @objc private func didTapBookmark() {
        if bookmarkedChapters.contains(currentChapterIndex) {
            bookmarkedChapters.remove(currentChapterIndex)
            ToastPresenter.show("已移除本章书签", in: self)
        } else {
            bookmarkedChapters.insert(currentChapterIndex)
            if !store.isCollected(book) {
                _ = store.toggleCollection(book)
            }
            ToastPresenter.show("已添加书签 · 第 \(currentChapterIndex + 1) 章", in: self)
        }
        refreshBookmarkVisual()
    }

    @objc private func didTapPrevChapter() {
        guard hasPrevChapter else {
            ToastPresenter.show("已是第一章", in: self)
            return
        }
        transitionToChapter(currentChapterIndex - 1, direction: -1)
    }

    @objc private func didTapNextChapter() {
        guard hasNextChapter else {
            ToastPresenter.show("已是最新章节", in: self)
            return
        }
        transitionToChapter(currentChapterIndex + 1, direction: 1)
    }

    @objc private func chapterSliderChanged() {
        let idx = Int(round(chapterSlider.value))
        let titles = chapterTitles
        if titles.indices.contains(idx) {
            sliderPreviewLabel.text = "\(titles[idx])  (\(idx + 1)/\(titles.count))"
        }
    }

    @objc private func chapterSliderEnded() {
        let idx = Int(round(chapterSlider.value))
        transitionToChapter(idx, direction: 0)
    }

    @objc private func didTapFontSmaller() {
        let next = max(14, fontSize - 2)
        store.settings.readerFontSize = next
        chapterTitleLabel.font = .systemFont(ofSize: min(next + 6, 30), weight: .bold)
        renderBodyTypography()
    }

    @objc private func didTapFontLarger() {
        let next = min(28, fontSize + 2)
        store.settings.readerFontSize = next
        chapterTitleLabel.font = .systemFont(ofSize: min(next + 6, 30), weight: .bold)
        renderBodyTypography()
    }

    @objc private func didSelectPaperTheme(_ sender: UIButton) {
        let all = ReaderPaperTheme.allCases
        guard all.indices.contains(sender.tag) else { return }
        store.settings.readerPaperTheme = all[sender.tag]
        applyPaperTheme()
    }

    @objc private func didTapTOC() {
        let tocVC = ReaderTOCViewController(
            bookTitle: book.title,
            titles: chapterTitles,
            currentIndex: currentChapterIndex,
            paperTheme: paperTheme,
            accent: accentColor
        ) { [weak self] selectedIdx in
            self?.transitionToChapter(selectedIdx, direction: 0)
            self?.setHUDVisible(false, animated: true)
        }
        let nav = UINavigationController(rootViewController: tocVC)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Radius.sheet
        }
        present(nav, animated: true)
    }

    @objc private func didTapTogglePageMode() {
        store.settings.readerPagedMode.toggle()
        refreshControlStates()
        ToastPresenter.show(isPagedMode ? "已切换为翻页模式（点击左右翻章）" : "已切换为上下滚动模式", in: self)
    }

    @objc private func didTapCycleAutoRead() {
        let speeds = [0, 180, 260, 380]
        let idx = speeds.firstIndex(of: autoScrollWPM) ?? 0
        let next = speeds[(idx + 1) % speeds.count]
        store.settings.readerAutoScrollWPM = next
        refreshControlStates()
        if next > 0 {
            setHUDVisible(false, animated: true)
            ToastPresenter.show("自动阅读已开启（\(next) 字/分）", in: self)
        } else {
            stopAutoScrollTimer()
            ToastPresenter.show("自动阅读已关闭", in: self)
        }
    }
}

extension NovelReaderViewController: UIScrollViewDelegate {
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        saveProgress()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { saveProgress() }
    }
}

extension NovelReaderViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view: UIView? = touch.view
        while let current = view {
            if current is UIControl {
                return false
            }
            view = current.superview
        }
        return true
    }
}

// MARK: - Internal TOC Sheet

@MainActor
private final class ReaderTOCViewController: UITableViewController {
    private let bookTitle: String
    private let titles: [String]
    private let currentIndex: Int
    private let paperTheme: ReaderPaperTheme
    private let accent: UIColor
    private let onSelect: (Int) -> Void

    private var reversedOrder: Bool = false

    init(
        bookTitle: String,
        titles: [String],
        currentIndex: Int,
        paperTheme: ReaderPaperTheme,
        accent: UIColor,
        onSelect: @escaping (Int) -> Void
    ) {
        self.bookTitle = bookTitle
        self.titles = titles
        self.currentIndex = currentIndex
        self.paperTheme = paperTheme
        self.accent = accent
        self.onSelect = onSelect
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let colors = Theme.readerColors(for: paperTheme)
        overrideUserInterfaceStyle = (paperTheme == .oledInk) ? .dark : .light
        view.backgroundColor = colors.background
        tableView.backgroundColor = colors.background
        tableView.separatorColor = colors.inkDim.withAlphaComponent(0.18)
        tableView.rowHeight = 50
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "toc")

        navigationItem.title = "目录 · \(bookTitle)"
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "倒序",
            style: .plain,
            target: self,
            action: #selector(didTapReverse)
        )
        navigationItem.rightBarButtonItem?.tintColor = accent
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let row = reversedOrder ? (titles.count - 1 - currentIndex) : currentIndex
        if row >= 0 && row < titles.count {
            tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: false)
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        titles.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "toc", for: indexPath)
        let actualIdx = reversedOrder ? (titles.count - 1 - indexPath.row) : indexPath.row
        let isCurrent = actualIdx == currentIndex
        let colors = Theme.readerColors(for: paperTheme)

        cell.backgroundColor = .clear
        var content = cell.defaultContentConfiguration()
        content.text = titles[actualIdx]
        content.textProperties.font = isCurrent ? .systemFont(ofSize: 15, weight: .semibold) : .systemFont(ofSize: 15, weight: .regular)
        content.textProperties.color = isCurrent ? accent : colors.ink
        if isCurrent {
            content.secondaryText = "当前阅读"
            content.secondaryTextProperties.color = accent
            content.secondaryTextProperties.font = Theme.Font.meta()
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let actualIdx = reversedOrder ? (titles.count - 1 - indexPath.row) : indexPath.row
        dismiss(animated: true) { [onSelect] in
            onSelect(actualIdx)
        }
    }

    @objc private func didTapReverse() {
        reversedOrder.toggle()
        navigationItem.rightBarButtonItem?.title = reversedOrder ? "正序" : "倒序"
        tableView.reloadData()
    }
}

@MainActor
private final class ReaderEdgeFadeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    private var gradientLayer: CAGradientLayer {
        layer as! CAGradientLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        gradientLayer.locations = [0.0, 0.45, 1.0]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(paperColor: UIColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [
            paperColor.withAlphaComponent(0.0).cgColor,
            paperColor.withAlphaComponent(0.76).cgColor,
            paperColor.cgColor,
        ]
        CATransaction.commit()
    }
}
