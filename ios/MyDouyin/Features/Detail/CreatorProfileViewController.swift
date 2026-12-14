import UIKit

@MainActor
final class CreatorProfileViewController: UIViewController {

    private let authorId: String
    private let initialName: String
    private let source: ModeID
    private let store: AppStore
    private let router: AppRouting

    private var profile: CreatorProfile
    private var isFollowed: Bool
    private var avatarURL: URL?
    /// Douyin has a creator feed (`author:<secUid>`) and a follow; other modes show a name search.
    private var hasCreatorFeed: Bool { source == .douyin && !store.usesMockData && !authorId.isEmpty }
    private var nextCursor = ""
    private var hasMore = false
    private var isLoading = false
    private var loadError: String?

    private var collectionView: UICollectionView!

    private var accentColor: UIColor { Theme.accent(for: source) }
    private var accentOnFill: UIColor { Theme.accentOnFillInk(for: source) }

    // MARK: - Init

    init(authorId: String, initialName: String, source: ModeID, store: AppStore, router: AppRouting) {
        self.authorId = authorId
        self.initialName = initialName
        self.source = source
        self.store = store
        self.router = router
        self.profile = CreatorProfile(
            id: authorId, source: source, name: initialName, handle: "", location: "", signature: "",
            followersText: "", likesText: "", worksCountText: "", followed: false, liveRoomCard: nil,
            artworkMood: CoreMediaRepository.mood(seed: source.rawValue + "/" + initialName), works: []
        )
        self.isFollowed = false
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.canvas
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = profile.name

        if navigationController?.viewControllers.first === self, presentingViewController != nil {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                image: UIImage(systemName: "xmark"),
                style: .plain,
                target: self,
                action: #selector(didTapClose)
            )
        }

        setupCollectionView()
        loadWorks(reset: true)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: CreatorProfileViewController, _) in
            self.collectionView.reloadData()
        }
    }

    // MARK: - Collection View

    private func setupCollectionView() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.backgroundColor = Theme.canvas
        collectionView.alwaysBounceVertical = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.dataSource = self
        collectionView.delegate = self

        collectionView.register(CreatorHeaderCell.self, forCellWithReuseIdentifier: CreatorHeaderCell.reuseId)
        collectionView.register(CreatorWorkCell.self, forCellWithReuseIdentifier: CreatorWorkCell.reuseId)
        collectionView.register(
            ShelfSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: ShelfSectionHeaderView.reuseId
        )

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        let isLandscapeWorks = profile.works.first?.aspect == .landscape
        return UICollectionViewCompositionalLayout { sectionIndex, env in
            if sectionIndex == 0 {
                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(280))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                return NSCollectionLayoutSection(group: group)
            }

            let containerWidth = env.container.effectiveContentSize.width
            let columns: Int
            if isLandscapeWorks {
                columns = containerWidth > 680 ? 3 : 2
            } else {
                columns = containerWidth > 680 ? 4 : 3
            }

            let spacing: CGFloat = isLandscapeWorks ? 12 : 10
            let inset: CGFloat = Theme.Space.lg
            let available = max(200, containerWidth - inset * 2 - spacing * CGFloat(columns - 1))
            let colWidth = available / CGFloat(columns)
            let artRatio: CGFloat = isLandscapeWorks ? (9.0 / 16.0) : (4.0 / 3.0)
            let estHeight = colWidth * artRatio + 58

            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(estHeight)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)

            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(estHeight)
            )
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = Theme.Space.md
            section.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: 40, trailing: inset)

            let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(38))
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            return section
        }
    }

    // MARK: - Actions

    @objc private func didTapClose() {
        dismiss(animated: true)
    }

    /// Demo data: the mock profile. Douyin: a page of the creator's feed. Others: a search for the name.
    private func loadWorks(reset: Bool) {
        if store.usesMockData {
            profile = store.repository.creatorProfile(authorId: authorId, name: initialName, source: source)
            isFollowed = profile.followed
            collectionView.setCollectionViewLayout(makeLayout(), animated: false)
            collectionView.reloadData()
            return
        }
        guard !isLoading, reset || hasMore else { return }
        isLoading = true
        loadError = nil
        let cursor = reset ? "" : nextCursor
        Task { [weak self] in
            guard let self else { return }
            do {
                let media = try await self.store.media()
                let works: [MediaCard]
                if self.hasCreatorFeed {
                    let page = try await media.feed(mode: .douyin, channelId: "author:\(self.authorId)", cursor: cursor, filter: [:])
                    works = page.snapshot.gridItems
                    self.nextCursor = page.nextCursor
                    self.hasMore = page.hasMore && !page.nextCursor.isEmpty
                } else {
                    let sections = try await media.search(query: self.initialName, mode: self.source, cursor: "")
                    works = sections.first { $0.source == self.source }?.items ?? sections.first?.items ?? []
                    self.hasMore = false
                }
                self.apply(works: works, reset: reset)
            } catch {
                self.loadError = error.localizedDescription
            }
            self.isLoading = false
            self.collectionView.reloadData()
        }
        collectionView.reloadData()
    }

    private func apply(works newWorks: [MediaCard], reset: Bool) {
        let seen = Set(reset ? [] : profile.works.map(\.id))
        let works = (reset ? [] : profile.works) + newWorks.filter { !seen.contains($0.id) }
        let first = works.first { !$0.author.isEmpty }
        avatarURL = avatarURL ?? first?.authorAvatarURL
        profile = CreatorProfile(
            id: profile.id, source: source, name: first?.author ?? profile.name, handle: profile.handle,
            location: profile.location, signature: profile.signature, followersText: profile.followersText,
            likesText: profile.likesText, worksCountText: hasMore ? "\(works.count)+" : "\(works.count)",
            followed: isFollowed, liveRoomCard: works.first(where: \.isLive), artworkMood: profile.artworkMood, works: works
        )
        navigationItem.title = profile.name
        if reset {
            collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        }
    }

    /// Douyin follow (POST /api/v1/play/interact, id `user:<secUid>`); flips back with a toast on a refusal.
    private func toggleFollow() {
        let wanted = !isFollowed
        isFollowed = wanted
        collectionView.reloadSections(IndexSet(integer: 0))
        Task { [weak self] in
            guard let self else { return }
            do {
                self.isFollowed = try await self.store.setFollowing(
                    wanted, source: self.source, id: "user:\(self.authorId)", authorId: self.authorId
                )
                ToastPresenter.show(wanted ? "已关注 \(self.profile.name)" : "已取消关注", in: self)
            } catch {
                self.isFollowed = !wanted
                ToastPresenter.show("关注失败：\(error.localizedDescription)", in: self)
            }
            self.collectionView.reloadSections(IndexSet(integer: 0))
        }
    }

    private func openLiveRoom() {
        guard let liveCard = profile.liveRoomCard else { return }
        router.openLongPlayer(card: liveCard, episodeIndex: 0, multiLive: false, from: self)
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension CreatorProfileViewController: UICollectionViewDataSource, UICollectionViewDelegate {

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        2
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? 1 : profile.works.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: CreatorHeaderCell.reuseId,
                for: indexPath
            ) as! CreatorHeaderCell
            cell.configure(
                profile: profile,
                avatarURL: avatarURL,
                canFollow: hasCreatorFeed || store.usesMockData,
                followed: isFollowed,
                accent: accentColor,
                onFillInk: accentOnFill,
                onToggleFollow: { [weak self] in self?.toggleFollow() },
                onTapLive: { [weak self] in self?.openLiveRoom() }
            )
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CreatorWorkCell.reuseId,
            for: indexPath
        ) as! CreatorWorkCell
        cell.configure(card: profile.works[indexPath.item])
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: ShelfSectionHeaderView.reuseId,
            for: indexPath
        ) as! ShelfSectionHeaderView
        let subtitle: String
        if let loadError {
            subtitle = loadError
        } else if isLoading && profile.works.isEmpty {
            subtitle = "加载中…"
        } else if profile.works.isEmpty {
            subtitle = "没有找到作品"
        } else {
            subtitle = "\(profile.works.count) 部 · \(hasCreatorFeed || store.usesMockData ? source.label : "\(source.label)搜索")"
        }
        header.configure(title: "全部作品", subtitle: subtitle)
        return header
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.section == 1, indexPath.item >= profile.works.count - 6 {
            loadWorks(reset: false)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.section == 1, profile.works.indices.contains(indexPath.item) else { return }
        let card = profile.works[indexPath.item]
        router.openCard(card, playlist: profile.works, from: self)
    }
}

// MARK: - Creator Header Cell

@MainActor
private final class CreatorHeaderCell: UICollectionViewCell {
    static let reuseId = "CreatorHeaderCell"

    private let bannerView = UIView()
    private let bannerGradient = CAGradientLayer()
    private let bannerFade = CAGradientLayer()

    private let avatarView = AvatarBadgeView()
    private let nameLabel = UILabel()
    private let modeChip = UIView()
    private let modeIconView = UIImageView()
    private let modeLabel = UILabel()
    private let metaLabel = UILabel()

    private let statsCard = UIView()
    private let followersValue = UILabel()
    private let likesValue = UILabel()
    private let worksValue = UILabel()

    private let signatureLabel = UILabel()
    private let followButton = UIButton(type: .system)
    private let livePillButton = UIButton(type: .system)
    private let livePulseDot = UIView()

    private var onToggleFollow: (() -> Void)?
    private var onTapLive: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bannerGradient.frame = bannerView.bounds
        bannerFade.frame = bannerView.bounds
    }

    private func setup() {
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bannerView)
        bannerGradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        bannerGradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        bannerView.layer.addSublayer(bannerGradient)
        bannerFade.locations = [0.0, 0.65, 1.0]
        bannerView.layer.addSublayer(bannerFade)

        let mainStack = UIStackView()
        mainStack.axis = .vertical
        mainStack.spacing = Theme.Space.md
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(mainStack)

        // Top identity row
        let identityRow = UIStackView()
        identityRow.axis = .horizontal
        identityRow.alignment = .center
        identityRow.spacing = Theme.Space.lg

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.layer.borderWidth = 2.5
        avatarView.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 72),
            avatarView.heightAnchor.constraint(equalToConstant: 72),
        ])

        let nameStack = UIStackView()
        nameStack.axis = .vertical
        nameStack.alignment = .leading
        nameStack.spacing = 6

        let nameLine = UIStackView()
        nameLine.axis = .horizontal
        nameLine.alignment = .center
        nameLine.spacing = 8

        nameLabel.font = .systemFont(ofSize: 22, weight: .bold)
        nameLabel.textColor = Theme.textPrimary

        modeChip.backgroundColor = Theme.surface
        modeChip.applyContinuousCorners(11)
        modeChip.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)
        modeChip.translatesAutoresizingMaskIntoConstraints = false

        modeIconView.contentMode = .scaleAspectFit
        modeIconView.applyContinuousCorners(4)
        modeIconView.clipsToBounds = true
        modeIconView.translatesAutoresizingMaskIntoConstraints = false

        modeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        modeLabel.textColor = Theme.textSecondary
        modeLabel.translatesAutoresizingMaskIntoConstraints = false

        modeChip.addSubview(modeIconView)
        modeChip.addSubview(modeLabel)
        NSLayoutConstraint.activate([
            modeChip.heightAnchor.constraint(equalToConstant: 22),
            modeIconView.leadingAnchor.constraint(equalTo: modeChip.leadingAnchor, constant: 4),
            modeIconView.centerYAnchor.constraint(equalTo: modeChip.centerYAnchor),
            modeIconView.widthAnchor.constraint(equalToConstant: 14),
            modeIconView.heightAnchor.constraint(equalToConstant: 14),
            modeLabel.leadingAnchor.constraint(equalTo: modeIconView.trailingAnchor, constant: 4),
            modeLabel.trailingAnchor.constraint(equalTo: modeChip.trailingAnchor, constant: -7),
            modeLabel.centerYAnchor.constraint(equalTo: modeChip.centerYAnchor),
        ])

        nameLine.addArrangedSubview(nameLabel)
        nameLine.addArrangedSubview(modeChip)

        metaLabel.font = Theme.Font.caption()
        metaLabel.textColor = Theme.textSecondary

        nameStack.addArrangedSubview(nameLine)
        nameStack.addArrangedSubview(metaLabel)

        identityRow.addArrangedSubview(avatarView)
        identityRow.addArrangedSubview(nameStack)

        // 3-column tabular stats card
        statsCard.backgroundColor = Theme.surface
        statsCard.applyContinuousCorners(Theme.Radius.card)
        statsCard.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)

        let statsRow = UIStackView(arrangedSubviews: [
            makeStatColumn(valueLabel: followersValue, caption: "粉丝"),
            makeVerticalDivider(),
            makeStatColumn(valueLabel: likesValue, caption: "获赞"),
            makeVerticalDivider(),
            makeStatColumn(valueLabel: worksValue, caption: "作品"),
        ])
        statsRow.axis = .horizontal
        statsRow.alignment = .center
        statsRow.distribution = .fill
        statsRow.translatesAutoresizingMaskIntoConstraints = false
        statsCard.addSubview(statsRow)

        let col1 = statsRow.arrangedSubviews[0]
        let col2 = statsRow.arrangedSubviews[2]
        let col3 = statsRow.arrangedSubviews[4]

        NSLayoutConstraint.activate([
            statsRow.topAnchor.constraint(equalTo: statsCard.topAnchor, constant: 14),
            statsRow.bottomAnchor.constraint(equalTo: statsCard.bottomAnchor, constant: -14),
            statsRow.leadingAnchor.constraint(equalTo: statsCard.leadingAnchor, constant: 8),
            statsRow.trailingAnchor.constraint(equalTo: statsCard.trailingAnchor, constant: -8),
            col2.widthAnchor.constraint(equalTo: col1.widthAnchor),
            col3.widthAnchor.constraint(equalTo: col1.widthAnchor),
        ])

        signatureLabel.font = Theme.Font.body()
        signatureLabel.textColor = Theme.textSecondary
        signatureLabel.numberOfLines = 0

        // Buttons row
        let buttonsRow = UIStackView()
        buttonsRow.axis = .horizontal
        buttonsRow.spacing = Theme.Space.sm
        buttonsRow.alignment = .fill

        followButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.addTarget(self, action: #selector(handleFollow), for: .touchUpInside)

        var liveConfig = UIButton.Configuration.filled()
        liveConfig.baseBackgroundColor = Theme.positive
        liveConfig.baseForegroundColor = .white
        liveConfig.cornerStyle = .capsule
        liveConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 26, bottom: 10, trailing: 16)
        liveConfig.attributedTitle = AttributedString(
            "LIVE 直播中 · 进入直播间",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .semibold)])
        )
        livePillButton.configuration = liveConfig
        livePillButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        livePillButton.addTarget(self, action: #selector(handleLive), for: .touchUpInside)

        livePulseDot.backgroundColor = .white
        livePulseDot.layer.cornerRadius = 3.5
        livePulseDot.translatesAutoresizingMaskIntoConstraints = false
        livePillButton.addSubview(livePulseDot)
        NSLayoutConstraint.activate([
            livePulseDot.leadingAnchor.constraint(equalTo: livePillButton.leadingAnchor, constant: 13),
            livePulseDot.centerYAnchor.constraint(equalTo: livePillButton.centerYAnchor),
            livePulseDot.widthAnchor.constraint(equalToConstant: 7),
            livePulseDot.heightAnchor.constraint(equalToConstant: 7),
        ])

        buttonsRow.addArrangedSubview(followButton)
        buttonsRow.addArrangedSubview(livePillButton)

        mainStack.addArrangedSubview(identityRow)
        mainStack.addArrangedSubview(statsCard)
        mainStack.addArrangedSubview(signatureLabel)
        mainStack.addArrangedSubview(buttonsRow)

        NSLayoutConstraint.activate([
            bannerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            bannerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bannerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bannerView.heightAnchor.constraint(equalToConstant: 156),

            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.lg),
            mainStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.lg),
            mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.lg),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.lg),
        ])
    }

    private func makeStatColumn(valueLabel: UILabel, caption: String) -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 3

        valueLabel.font = Theme.Font.tabularMeta(size: 18, weight: .bold)
        valueLabel.textColor = Theme.textPrimary

        let cap = UILabel()
        cap.text = caption
        cap.font = Theme.Font.meta()
        cap.textColor = Theme.textTertiary

        stack.addArrangedSubview(valueLabel)
        stack.addArrangedSubview(cap)
        return stack
    }

    private func makeVerticalDivider() -> UIView {
        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),
            line.heightAnchor.constraint(equalToConstant: 26),
        ])
        return line
    }

    /// `canFollow` false hides 关注 (a mode without a creator API).
    func configure(
        profile: CreatorProfile,
        avatarURL: URL?,
        canFollow: Bool,
        followed: Bool,
        accent: UIColor,
        onFillInk: UIColor,
        onToggleFollow: @escaping () -> Void,
        onTapLive: @escaping () -> Void
    ) {
        self.onToggleFollow = onToggleFollow
        self.onTapLive = onTapLive

        let palette = MediaArtworkView.palette(for: profile.artworkMood)
        bannerGradient.colors = [palette.0.cgColor, palette.1.cgColor]

        let canvas = Theme.canvas.resolvedColor(with: traitCollection)
        let isDark = traitCollection.userInterfaceStyle == .dark
        bannerFade.colors = [
            canvas.withAlphaComponent(isDark ? 0.25 : 0.50).cgColor,
            canvas.withAlphaComponent(0.88).cgColor,
            canvas.cgColor,
        ]

        let border = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        statsCard.layer.borderColor = border
        modeChip.layer.borderColor = border

        avatarView.configure(name: profile.name, mood: profile.artworkMood, fontSize: 28, avatarURL: avatarURL)
        nameLabel.text = profile.name
        modeIconView.image = UIImage(named: profile.source.iconAssetName)
        modeLabel.text = profile.source.shortLabel
        let meta = [profile.handle.isEmpty ? "" : "@\(profile.handle)", profile.location].filter { !$0.isEmpty }
        metaLabel.text = meta.isEmpty ? profile.source.label : meta.joined(separator: " · ")

        followersValue.text = profile.followersText.isEmpty ? "—" : profile.followersText
        likesValue.text = profile.likesText.isEmpty ? "—" : profile.likesText
        worksValue.text = profile.worksCountText.isEmpty ? "—" : profile.worksCountText
        signatureLabel.text = profile.signature
        signatureLabel.isHidden = profile.signature.isEmpty
        followButton.isHidden = !canFollow

        var fConfig = UIButton.Configuration.filled()
        fConfig.cornerStyle = .capsule
        fConfig.imagePadding = 6
        fConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        if followed {
            fConfig.baseBackgroundColor = Theme.surfaceElevated
            fConfig.baseForegroundColor = Theme.textSecondary
            fConfig.image = UIImage(
                systemName: "checkmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            )
            fConfig.attributedTitle = AttributedString(
                "已关注",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)])
            )
        } else {
            fConfig.baseBackgroundColor = accent
            fConfig.baseForegroundColor = onFillInk
            fConfig.image = UIImage(
                systemName: "plus",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            )
            fConfig.attributedTitle = AttributedString(
                "关注",
                attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)])
            )
        }
        followButton.configuration = fConfig

        livePillButton.isHidden = profile.liveRoomCard == nil
        if !livePillButton.isHidden {
            livePulseDot.layer.removeAllAnimations()
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.25
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            livePulseDot.layer.add(pulse, forKey: "livePulse")
        }
    }

    @objc private func handleFollow() {
        onToggleFollow?()
    }

    @objc private func handleLive() {
        onTapLive?()
    }
}

// MARK: - Creator Work Cell

@MainActor
private final class CreatorWorkCell: UICollectionViewCell {
    static let reuseId = "CreatorWorkCell"

    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private var aspectConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)

        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        metaLabel.font = Theme.Font.tabularMeta(size: 11, weight: .regular)
        metaLabel.textColor = Theme.textTertiary
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        let ratio = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: 4.0 / 3.0)
        ratio.priority = .defaultHigh
        aspectConstraint = ratio

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ratio,

            titleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(card: MediaCard) {
        let multiplier: CGFloat = card.aspect == .landscape ? (9.0 / 16.0) : (4.0 / 3.0)
        if let old = aspectConstraint, abs(old.multiplier - multiplier) > 0.01 {
            old.isActive = false
            let updated = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: multiplier)
            updated.priority = .defaultHigh
            updated.isActive = true
            aspectConstraint = updated
        }

        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            topLeftText: card.isLive ? "LIVE" : (card.badge.isEmpty ? nil : card.badge),
            topLeftAccent: card.isLive ? Theme.positive : nil,
            bottomRightText: card.durationSec > 0 ? card.formattedDuration : nil,
            progress: card.progressFraction,
            progressAccent: Theme.accent(for: card.source),
            bookStyle: card.source == .fanqie,
            coverURL: card.coverURL
        )

        titleLabel.text = card.title
        let stat = !card.likeCountText.isEmpty ? "♥ \(card.likeCountText)" : card.viewerCountText
        metaLabel.text = [stat, card.publishedText].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
