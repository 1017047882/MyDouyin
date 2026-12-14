import UIKit

/// Personal library screen unifying Continue Watching, Collections, Bookshelf & Audio Subscriptions,
/// and TVBox / OpenList / M3U source management.
@MainActor
final class LibraryViewController: UIViewController {

    private enum LibraryTab: Int, CaseIterable {
        case history = 0
        case collections = 1
        case bookshelf = 2
        case sources = 3

        var title: String {
            switch self {
            case .history: return "继续观看"
            case .collections: return "收藏追剧"
            case .bookshelf: return "书架订阅"
            case .sources: return "影视源"
            }
        }
    }

    private enum LibrarySection {
        case history([MediaCard])
        case posterCollection(title: String, items: [MediaCard])
        case landscapeCollection(title: String, items: [MediaCard])
        case books(title: String, items: [MediaCard])
        case audio(title: String, items: [MediaCard])
        case sources([TvboxSourceItem])
        case addSourceAction

        var itemCount: Int {
            switch self {
            case .history(let items): return items.count
            case .posterCollection(_, let items): return items.count
            case .landscapeCollection(_, let items): return items.count
            case .books(_, let items): return items.count
            case .audio(_, let items): return items.count
            case .sources(let items): return items.count
            case .addSourceAction: return 1
            }
        }
    }

    private let store: AppStore
    private let router: AppRouting

    private var selectedTab: LibraryTab = .history
    private var sections: [LibrarySection] = []
    private var localAddedSources: [TvboxSourceItem] = []
    private var sourceActiveOverrides: [String: Bool] = [:]

    private let segmentContainer = UIView()
    private let segmentControl = UISegmentedControl(items: LibraryTab.allCases.map(\.title))
    private let segmentHairline = UIView()
    private var collectionView: UICollectionView!
    private let emptyStateView = LibraryEmptyStateView()

    init(store: AppStore, router: AppRouting) {
        self.store = store
        self.router = router
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.canvas
        navigationItem.title = "片库"
        navigationItem.largeTitleDisplayMode = .never

        setupSegmentHeader()
        setupCollectionView()
        setupEmptyState()
        updateNavBarItems()
        rebuildSections()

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
            selector: #selector(handleModeDidChange),
            name: .myDouyinModeDidChange,
            object: store
        )
    }

    // MARK: - Header & Collection View

    private func setupSegmentHeader() {
        segmentContainer.backgroundColor = Theme.canvas
        segmentContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(segmentContainer)

        segmentControl.selectedSegmentIndex = selectedTab.rawValue
        segmentControl.addTarget(self, action: #selector(handleSegmentChanged), for: .valueChanged)
        segmentControl.translatesAutoresizingMaskIntoConstraints = false
        segmentContainer.addSubview(segmentControl)

        segmentHairline.backgroundColor = Theme.hairline
        segmentHairline.translatesAutoresizingMaskIntoConstraints = false
        segmentContainer.addSubview(segmentHairline)

        let scale = max(traitCollection.displayScale, 2.0)

        NSLayoutConstraint.activate([
            segmentContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            segmentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            segmentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            segmentControl.topAnchor.constraint(equalTo: segmentContainer.topAnchor, constant: Theme.Space.sm),
            segmentControl.leadingAnchor.constraint(equalTo: segmentContainer.leadingAnchor, constant: Theme.Space.lg),
            segmentControl.trailingAnchor.constraint(equalTo: segmentContainer.trailingAnchor, constant: -Theme.Space.lg),
            segmentControl.bottomAnchor.constraint(equalTo: segmentContainer.bottomAnchor, constant: -Theme.Space.md),

            segmentHairline.leadingAnchor.constraint(equalTo: segmentContainer.leadingAnchor),
            segmentHairline.trailingAnchor.constraint(equalTo: segmentContainer.trailingAnchor),
            segmentHairline.bottomAnchor.constraint(equalTo: segmentContainer.bottomAnchor),
            segmentHairline.heightAnchor.constraint(equalToConstant: 1.0 / scale),
        ])
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, self.sections.indices.contains(sectionIndex) else {
                return Self.fallbackLayout()
            }
            return self.makeLayout(for: self.sections[sectionIndex], environment: environment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = Theme.canvas
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self

        collectionView.register(ContinueWatchingCell.self, forCellWithReuseIdentifier: ContinueWatchingCell.reuseId)
        collectionView.register(DramaPosterCardCell.self, forCellWithReuseIdentifier: DramaPosterCardCell.reuseId)
        collectionView.register(LandscapeVideoCardCell.self, forCellWithReuseIdentifier: LandscapeVideoCardCell.reuseId)
        collectionView.register(BookListRowCell.self, forCellWithReuseIdentifier: BookListRowCell.reuseId)
        collectionView.register(AudioRowCell.self, forCellWithReuseIdentifier: AudioRowCell.reuseId)
        collectionView.register(LibrarySourceRowCell.self, forCellWithReuseIdentifier: LibrarySourceRowCell.reuseId)
        collectionView.register(AddSourceActionCell.self, forCellWithReuseIdentifier: AddSourceActionCell.reuseId)
        collectionView.register(
            ShelfSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: ShelfSectionHeaderView.reuseId
        )

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: segmentContainer.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupEmptyState() {
        emptyStateView.isHidden = true
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyStateView)

        NSLayoutConstraint.activate([
            emptyStateView.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -24),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func updateNavBarItems() {
        if selectedTab == .sources {
            let addItem = UIBarButtonItem(
                image: UIImage(systemName: "plus"),
                style: .plain,
                target: self,
                action: #selector(didTapAddSource)
            )
            addItem.accessibilityLabel = "添加订阅或网盘"
            navigationItem.rightBarButtonItem = addItem
        } else {
            navigationItem.rightBarButtonItem = nil
        }
    }

    // MARK: - Layout

    private func makeLayout(
        for section: LibrarySection,
        environment: any NSCollectionLayoutEnvironment
    ) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width
        let inset = Theme.Space.lg

        switch section {
        case .history:
            let columns = width >= 680 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(102)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(102))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.md, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            return layoutSection

        case .posterCollection:
            let columns = width >= 960 ? 5 : (width >= 600 ? 4 : 3)
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(216)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(216))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(10)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.lg
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .landscapeCollection:
            let columns = width >= 960 ? 3 : 2
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(180)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(180))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.lg
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .books:
            let columns = width >= 760 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(122)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(122))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = Theme.Space.md
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .audio:
            let columns = width >= 760 ? 2 : 1
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0 / CGFloat(columns)),
                heightDimension: .estimated(90)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(90))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(Theme.Space.md)

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .sources:
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(74))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])

            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.interGroupSpacing = 10
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.sm, leading: inset, bottom: Theme.Space.md, trailing: inset)
            layoutSection.boundarySupplementaryItems = [makeHeaderItem()]
            return layoutSection

        case .addSourceAction:
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(52))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
            let layoutSection = NSCollectionLayoutSection(group: group)
            layoutSection.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.xs, leading: inset, bottom: Theme.Space.xxl, trailing: inset)
            return layoutSection
        }
    }

    private func makeHeaderItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(36))
        return NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size,
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
    }

    private static func fallbackLayout() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(60))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }

    // MARK: - Section Data

    private var effectiveSources: [TvboxSourceItem] {
        (store.tvboxSources + localAddedSources).map { item in
            guard let overrideActive = sourceActiveOverrides[item.id] else { return item }
            return TvboxSourceItem(
                id: item.id,
                name: item.name,
                kindLabel: item.kindLabel,
                url: item.url,
                active: overrideActive
            )
        }
    }

    private func rebuildSections() {
        var built: [LibrarySection] = []

        switch selectedTab {
        case .history:
            if !store.watchHistory.isEmpty {
                built.append(.history(store.watchHistory))
            }

        case .collections:
            let posters = store.collections.filter {
                $0.aspect == .poster || $0.aspect == .portrait || $0.aspect == .vertical
            }
            let landscapes = store.collections.filter { $0.aspect == .landscape }
            let audios = store.collections.filter { $0.source == .ximalaya }
            let books = store.collections.filter { $0.source == .fanqie }

            let dramaPosters = posters.filter { $0.source != .fanqie }
            if !dramaPosters.isEmpty {
                built.append(.posterCollection(title: "追剧与短剧", items: dramaPosters))
            }
            if !landscapes.isEmpty {
                built.append(.landscapeCollection(title: "收藏视频", items: landscapes))
            }
            if !books.isEmpty {
                built.append(.books(title: "收藏小说", items: books))
            }
            if !audios.isEmpty {
                built.append(.audio(title: "收藏有声节目", items: audios))
            }

        case .bookshelf:
            let books = store.bookshelf.filter { $0.source == .fanqie }
            let audios = store.bookshelf.filter { $0.source == .ximalaya }
            let others = store.bookshelf.filter { $0.source != .fanqie && $0.source != .ximalaya }
            if !books.isEmpty {
                built.append(.books(title: "番茄小说 · 云书架", items: books))
            }
            if !audios.isEmpty {
                built.append(.audio(title: "喜马拉雅 · 有声订阅", items: audios))
            }
            if !others.isEmpty {
                built.append(.posterCollection(title: "其他订阅", items: others))
            }

        case .sources:
            built.append(.sources(effectiveSources))
            built.append(.addSourceAction)
        }

        sections = built
        collectionView.reloadData()
        updateEmptyState()
    }

    private func updateEmptyState() {
        let isEmpty = sections.isEmpty
        emptyStateView.isHidden = !isEmpty
        guard isEmpty else { return }

        switch selectedTab {
        case .history:
            emptyStateView.configure(
                symbol: "clock.arrow.circlepath",
                title: "暂无观看记录",
                subtitle: "在发现页播放视频、阅读小说或听书后，进度会自动同步到这里"
            )
        case .collections:
            emptyStateView.configure(
                symbol: "bookmark",
                title: "暂无收藏追剧",
                subtitle: "长按任意卡片或在详情页点按收藏，即可集中追更"
            )
        case .bookshelf:
            emptyStateView.configure(
                symbol: "books.vertical",
                title: "书架与订阅为空",
                subtitle: "前往番茄小说或喜马拉雅添加想读想听的作品"
            )
        case .sources:
            emptyStateView.configure(
                symbol: "tv.and.mediabox",
                title: "暂无影视源",
                subtitle: "点按下方按钮添加 TVBox 订阅、OpenList 网盘或 M3U 直播源"
            )
        }
    }

    // MARK: - Actions & Observers

    @objc private func handleSegmentChanged() {
        guard let tab = LibraryTab(rawValue: segmentControl.selectedSegmentIndex) else { return }
        selectedTab = tab
        updateNavBarItems()
        rebuildSections()
    }

    @objc private func didTapAddSource() {
        let alert = UIAlertController(
            title: "添加订阅 / 网盘源",
            message: "支持 TVBox JSON 订阅、OpenList / WebDAV 网盘或 M3U 直播源地址",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "名称（例如：客厅 4K 主源）"
        }
        alert.addTextField { field in
            field.placeholder = "地址 URL（https:// 或 http://）"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
        }
        alert.addTextField { field in
            field.placeholder = "类型（TVBox 订阅 / WebDAV 网盘 / M3U 直播源）"
            field.text = "TVBox 订阅"
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "添加", style: .default) { [weak self, weak alert] _ in
            guard let self, let fields = alert?.textFields else { return }
            let rawName = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawURL = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawKind = fields[2].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            guard !rawURL.isEmpty else {
                ToastPresenter.show("请输入有效的订阅或网盘地址", in: self)
                return
            }

            let newItem = TvboxSourceItem(
                id: "local-\(UUID().uuidString.prefix(6))",
                name: rawName.isEmpty ? "自定义源" : rawName,
                kindLabel: rawKind.isEmpty ? "TVBox 订阅" : rawKind,
                url: rawURL,
                active: true
            )
            self.localAddedSources.append(newItem)
            self.rebuildSections()
            ToastPresenter.show("已添加「\(newItem.name)」并启用", in: self)
        })

        present(alert, animated: true)
    }

    @objc private func handleLibraryDidChange() {
        if selectedTab != .sources {
            rebuildSections()
        }
    }

    @objc private func handleAudioDidChange() {
        if selectedTab == .bookshelf || selectedTab == .collections {
            collectionView.reloadData()
        }
    }

    @objc private func handleModeDidChange() {
        if selectedTab == .sources {
            collectionView.reloadData()
        }
    }

    private func routeCardFromLibrary(_ card: MediaCard, playlist: [MediaCard]) {
        switch card.source {
        case .fanqie:
            store.recordHistory(card)
            router.openNovelReader(book: card, chapterIndex: max(0, card.episode - 1), from: self)
        case .ximalaya:
            store.startAudio(from: card)
            router.openAudioPlayer(from: self)
        default:
            router.openCard(card, playlist: playlist, from: self)
        }
    }

    private func handleAudioPlayAction(for card: MediaCard) {
        if store.activeAudio?.card.id == card.id {
            store.toggleAudioPlayPause()
        } else {
            store.startAudio(from: card)
            ToastPresenter.show("正在播放《\(card.title)》", in: self)
        }
    }
}

// MARK: - UICollectionViewDataSource & Delegate

extension LibraryViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].itemCount
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let section = sections[indexPath.section]

        switch section {
        case .history(let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ContinueWatchingCell.reuseId,
                for: indexPath
            ) as? ContinueWatchingCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .posterCollection(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: DramaPosterCardCell.reuseId,
                for: indexPath
            ) as? DramaPosterCardCell else { return UICollectionViewCell() }
            let card = items[indexPath.item]
            cell.configure(with: card, aspectOverride: card.source == .hongguo ? .portrait : .poster)
            return cell

        case .landscapeCollection(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: LandscapeVideoCardCell.reuseId,
                for: indexPath
            ) as? LandscapeVideoCardCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item], showModeBadge: true)
            return cell

        case .books(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: BookListRowCell.reuseId,
                for: indexPath
            ) as? BookListRowCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .audio(_, let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: AudioRowCell.reuseId,
                for: indexPath
            ) as? AudioRowCell else { return UICollectionViewCell() }
            let card = items[indexPath.item]
            let isPlaying = store.activeAudio?.card.id == card.id && store.activeAudio?.isPlaying == true
            cell.configure(with: card, isPlaying: isPlaying) { [weak self] in
                self?.handleAudioPlayAction(for: card)
            }
            return cell

        case .sources(let items):
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: LibrarySourceRowCell.reuseId,
                for: indexPath
            ) as? LibrarySourceRowCell else { return UICollectionViewCell() }
            cell.configure(with: items[indexPath.item])
            return cell

        case .addSourceAction:
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: AddSourceActionCell.reuseId,
                for: indexPath
            ) as? AddSourceActionCell else { return UICollectionViewCell() }
            cell.configure(accent: Theme.accent(for: store.activeMode))
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        guard kind == UICollectionView.elementKindSectionHeader,
              let header = collectionView.dequeueReusableSupplementaryView(
                  ofKind: kind,
                  withReuseIdentifier: ShelfSectionHeaderView.reuseId,
                  for: indexPath
              ) as? ShelfSectionHeaderView,
              sections.indices.contains(indexPath.section) else {
            return UICollectionReusableView()
        }

        switch sections[indexPath.section] {
        case .posterCollection(let title, _),
             .landscapeCollection(let title, _),
             .books(let title, _),
             .audio(let title, _):
            header.configure(title: title)
        case .sources(let items):
            let activeCount = items.filter(\.active).count
            header.configure(
                title: "TVBox · 网盘 · 直播源",
                subtitle: "\(activeCount)/\(items.count) 已启用",
                actionTitle: "+ 添加订阅/网盘",
                accent: Theme.accent(for: store.activeMode)
            ) { [weak self] in
                self?.didTapAddSource()
            }
        default:
            break
        }
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard sections.indices.contains(indexPath.section) else { return }

        switch sections[indexPath.section] {
        case .history(let items):
            guard items.indices.contains(indexPath.item) else { return }
            routeCardFromLibrary(items[indexPath.item], playlist: items)

        case .posterCollection(_, let items),
             .landscapeCollection(_, let items),
             .books(_, let items),
             .audio(_, let items):
            guard items.indices.contains(indexPath.item) else { return }
            routeCardFromLibrary(items[indexPath.item], playlist: items)

        case .sources(let items):
            guard items.indices.contains(indexPath.item) else { return }
            let item = items[indexPath.item]
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            let nextActive = !item.active
            sourceActiveOverrides[item.id] = nextActive
            rebuildSections()
            ToastPresenter.show(nextActive ? "已启用「\(item.name)」" : "已停用「\(item.name)」", in: self)

        case .addSourceAction:
            didTapAddSource()
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard sections.indices.contains(indexPath.section) else { return nil }

        switch sections[indexPath.section] {
        case .history(let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let card = items[indexPath.item]
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                let collected = self.store.isCollected(card)

                let openAction = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { [weak self] _ in
                    guard let self else { return }
                    self.router.openDetail(for: card, from: self)
                }
                let collectAction = UIAction(
                    title: collected ? "移出收藏" : "加入收藏",
                    image: UIImage(systemName: collected ? "bookmark.slash" : "bookmark")
                ) { [weak self] _ in
                    guard let self else { return }
                    let now = self.store.toggleCollection(card)
                    ToastPresenter.show(now ? "已加入收藏「\(card.title)」" : "已移出收藏", in: self)
                }
                let deleteAction = UIAction(
                    title: "删除观看记录",
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    guard let self else { return }
                    self.store.removeHistory(card)
                    ToastPresenter.show("已移除「\(card.title)」", in: self)
                }
                return UIMenu(title: card.title, children: [openAction, collectAction, deleteAction])
            }

        case .posterCollection(_, let items),
             .landscapeCollection(_, let items),
             .books(_, let items),
             .audio(_, let items):
            guard items.indices.contains(indexPath.item) else { return nil }
            let card = items[indexPath.item]
            let isInCollectionsTab = selectedTab == .collections

            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                guard let self else { return nil }
                var actions: [UIAction] = [
                    UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { [weak self] _ in
                        guard let self else { return }
                        self.router.openDetail(for: card, from: self)
                    }
                ]
                if card.source == .fanqie {
                    actions.append(UIAction(title: "继续阅读", image: UIImage(systemName: "book")) { [weak self] _ in
                        guard let self else { return }
                        self.router.openNovelReader(book: card, chapterIndex: max(0, card.episode - 1), from: self)
                    })
                }
                if isInCollectionsTab {
                    actions.append(UIAction(
                        title: "取消收藏",
                        image: UIImage(systemName: "bookmark.slash"),
                        attributes: .destructive
                    ) { [weak self] _ in
                        guard let self else { return }
                        _ = self.store.toggleCollection(card)
                        ToastPresenter.show("已取消收藏「\(card.title)」", in: self)
                    })
                }
                return UIMenu(title: card.title, children: actions)
            }

        case .sources, .addSourceAction:
            return nil
        }
    }
}

// MARK: - Continue Watching Wide Card Cell

@MainActor
private final class ContinueWatchingCell: UICollectionViewCell {
    static let reuseId = "ContinueWatchingCell"

    private let cardContainer = UIView()
    private let artworkView = MediaArtworkView()
    private let modeIconView = UIImageView()
    private let titleLabel = UILabel()
    private let progressMetaLabel = UILabel()
    private let authorLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var progressFillWidth: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        artworkView.applyContinuousCorners(10)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(artworkView)

        modeIconView.contentMode = .scaleAspectFit
        modeIconView.applyContinuousCorners(5)
        modeIconView.clipsToBounds = true
        modeIconView.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(modeIconView)

        titleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(titleLabel)

        progressMetaLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .medium)
        progressMetaLabel.textColor = Theme.textSecondary
        progressMetaLabel.numberOfLines = 1
        progressMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressMetaLabel)

        authorLabel.font = Theme.Font.meta()
        authorLabel.textColor = Theme.textTertiary
        authorLabel.numberOfLines = 1
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(authorLabel)

        progressTrack.backgroundColor = Theme.well
        progressTrack.applyContinuousCorners(1.5)
        progressTrack.clipsToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        let initialWidth = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.05)
        progressFillWidth = initialWidth

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 10),
            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 10),
            artworkView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -10),
            artworkView.widthAnchor.constraint(equalToConstant: 128),
            artworkView.heightAnchor.constraint(equalToConstant: 78),

            modeIconView.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 6),
            modeIconView.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 6),
            modeIconView.widthAnchor.constraint(equalToConstant: 20),
            modeIconView.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 1),
            titleLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            progressMetaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressMetaLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            progressMetaLabel.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -5),

            authorLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            authorLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            progressTrack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            progressTrack.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -1),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            initialWidth,
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: ContinueWatchingCell, _) in
            self.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(with card: MediaCard) {
        let accent = Theme.accent(for: card.source)
        let frac = card.progressFraction

        let bottomBadge: String?
        if card.source == .fanqie {
            bottomBadge = "第\(max(1, card.episode))章"
        } else {
            bottomBadge = card.formattedDuration.isEmpty ? nil : card.formattedDuration
        }

        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            bottomRightText: bottomBadge,
            progress: frac,
            progressAccent: accent,
            bookStyle: card.source == .fanqie
        )
        modeIconView.image = UIImage(named: card.source.iconAssetName)
        titleLabel.text = card.title
        authorLabel.text = "\(card.source.label) · \(card.author)"

        let percent = Int((frac > 0 ? frac : 0.12) * 100)
        if card.source == .fanqie {
            progressMetaLabel.text = "读至第 \(card.episode) 章 · \(percent)%"
        } else if card.source == .ximalaya {
            progressMetaLabel.text = "听到第 \(card.episode) 期 · \(percent)%"
        } else if card.totalEpisodes > 1 {
            progressMetaLabel.text = "看到第 \(card.episode)/\(card.totalEpisodes) 集 · \(percent)%"
        } else {
            progressMetaLabel.text = frac > 0 ? "已观看 \(percent)%" : "上次浏览"
        }

        progressFill.backgroundColor = accent
        progressFillWidth?.isActive = false
        progressFillWidth = progressFill.widthAnchor.constraint(
            equalTo: progressTrack.widthAnchor,
            multiplier: min(max(frac > 0 ? frac : 0.12, 0.06), 1.0)
        )
        progressFillWidth?.isActive = true
    }
}

// MARK: - Source Management Cells

@MainActor
private final class LibrarySourceRowCell: UICollectionViewCell {
    static let reuseId = "LibrarySourceRowCell"

    private let cardContainer = UIView()
    private let iconContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let kindBadge = PillBadgeView()
    private let urlLabel = UILabel()
    private let statusDot = UIView()
    private let statusLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        iconContainer.applyContinuousCorners(10)
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(iconContainer)

        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        kindBadge.setContentHuggingPriority(.required, for: .horizontal)
        kindBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, kindBadge, UIView()])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 6

        urlLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        urlLabel.textColor = Theme.textTertiary
        urlLabel.lineBreakMode = .byTruncatingMiddle

        let textStack = UIStackView(arrangedSubviews: [titleRow, urlLabel])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(textStack)

        statusDot.layer.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = Theme.Font.meta()
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let statusStack = UIStackView(arrangedSubviews: [statusDot, statusLabel])
        statusStack.axis = .horizontal
        statusStack.alignment = .center
        statusStack.spacing = 5
        statusStack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(statusStack)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconContainer.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 12),
            iconContainer.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 38),
            iconContainer.heightAnchor.constraint(equalToConstant: 38),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

            textStack.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 13),
            textStack.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -13),
            textStack.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: statusStack.leadingAnchor, constant: -10),

            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),

            statusStack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -14),
            statusStack.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LibrarySourceRowCell, _) in
            self.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(with item: TvboxSourceItem) {
        let symbolName: String
        let iconTint: UIColor
        if item.kindLabel.contains("直播") || item.kindLabel.contains("M3U") {
            symbolName = "antenna.radiowaves.left.and.right"
            iconTint = Theme.accent(for: .live)
        } else if item.kindLabel.contains("网盘") || item.kindLabel.contains("WebDAV") {
            symbolName = "externaldrive.connected.to.line.below"
            iconTint = Theme.accent(for: .renren)
        } else {
            symbolName = "tv.and.mediabox"
            iconTint = Theme.accent(for: .tvbox)
        }

        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
        iconView.tintColor = iconTint
        iconContainer.backgroundColor = iconTint.withAlphaComponent(0.12)

        titleLabel.text = item.name
        kindBadge.configure(text: item.kindLabel, fill: Theme.surfaceElevated, ink: Theme.textSecondary)
        urlLabel.text = item.url

        if item.active {
            statusDot.backgroundColor = Theme.positive
            statusLabel.text = "已启用"
            statusLabel.textColor = Theme.positive
        } else {
            statusDot.backgroundColor = Theme.textTertiary
            statusLabel.text = "备用"
            statusLabel.textColor = Theme.textTertiary
        }
    }
}

@MainActor
private final class AddSourceActionCell: UICollectionViewCell {
    static let reuseId = "AddSourceActionCell"

    private let cardContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var accentColor = Theme.accent(for: .tvbox)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.backgroundColor = Theme.surface
        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardContainer)

        let cfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        iconView.image = UIImage(systemName: "plus.circle.fill", withConfiguration: cfg)

        titleLabel.text = "添加订阅 / 网盘"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: cardContainer.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: AddSourceActionCell, _) in
            self.cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
        }
        cardContainer.applyCardChrome(cornerRadius: Theme.Radius.card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardContainer.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }

    func configure(accent: UIColor) {
        accentColor = accent
        iconView.tintColor = accent
        titleLabel.textColor = accent
    }
}

// MARK: - Empty State View

@MainActor
private final class LibraryEmptyStateView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)

        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = Theme.textTertiary

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.textAlignment = .center

        subtitleLabel.font = Theme.Font.caption()
        subtitleLabel.textColor = Theme.textSecondary
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [iconView, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(symbol: String, title: String, subtitle: String) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .light)
        iconView.image = UIImage(systemName: symbol, withConfiguration: cfg)
        titleLabel.text = title
        subtitleLabel.text = subtitle
    }
}
