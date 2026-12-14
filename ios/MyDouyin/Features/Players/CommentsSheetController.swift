import UIKit

@MainActor
final class CommentsSheetController: UIViewController {

    private let card: MediaCard
    private let store: AppStore

    private var allComments: [CommentItem]
    private var sortNewestFirst: Bool = false
    private var nextCursor = ""
    private var hasMore = false
    private var isLoading = false
    private var errorMessage: String?
    /// The first page's `canPost`; nil until it arrives.
    private var serverCanPost: Bool?
    private var replyTarget: CommentItem?
    private var isPosting = false

    /// Modes whose comments the core can post; the compose bar shows for them while the first page loads.
    private static let postableSources: Set<ModeID> = [.douyin, .bili, .tiktok]

    private var showsCompose: Bool {
        store.coreRepository != nil && (serverCanPost ?? Self.postableSources.contains(card.source))
    }

    private let headerContainer = UIView()
    private let headerTitleLabel = UILabel()
    private let countBadge = PillBadgeView()
    private let sortSegmented = UISegmentedControl(items: ["最热", "最新"])
    private let headerHairline = UIView()

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let pagingSpinner = UIActivityIndicatorView(style: .medium)

    private let footerBackdrop = UIView()
    private let footerContainer = UIView()
    private let footerHairline = UIView()
    private let footerNotice = UILabel()
    private let replyBar = UIView()
    private let replyLabel = UILabel()
    private let inputRow = UIView()
    private let inputField = UITextField()
    private let sendButton = UIButton(type: .system)

    private var accentColor: UIColor { Theme.accent(for: card.source) }

    /// "最新" keeps the core's order; "最热" sorts by likes. Pinned comments stay on top.
    private var displayedComments: [CommentItem] {
        let pinned = allComments.filter(\.isPinned)
        let normal = allComments.filter { !$0.isPinned }
        if sortNewestFirst {
            return pinned + normal
        } else {
            return pinned + normal.sorted { $0.likeCount > $1.likeCount }
        }
    }

    // MARK: - Init

    init(card: MediaCard, store: AppStore) {
        self.card = card
        self.store = store
        // Without a core the catalogue's sample comments show; with one they load in viewDidLoad.
        self.allComments = store.coreRepository == nil ? store.repository.comments(for: card) : []
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.surfacePopover

        setupHeader()
        setupTableView()
        setupFooter()
        refreshHeaderCount()
        refreshBackground()
        loadPage(reset: true)
    }

    // MARK: - Setup

    private func setupHeader() {
        headerContainer.backgroundColor = Theme.surfacePopover
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerContainer)

        headerTitleLabel.text = "评论"
        headerTitleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        headerTitleLabel.textColor = Theme.textPrimary
        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        countBadge.translatesAutoresizingMaskIntoConstraints = false

        sortSegmented.selectedSegmentIndex = 0
        sortSegmented.translatesAutoresizingMaskIntoConstraints = false
        sortSegmented.addTarget(self, action: #selector(didChangeSort), for: .valueChanged)

        headerHairline.backgroundColor = Theme.hairline
        headerHairline.translatesAutoresizingMaskIntoConstraints = false

        headerContainer.addSubview(headerTitleLabel)
        headerContainer.addSubview(countBadge)
        headerContainer.addSubview(sortSegmented)
        headerContainer.addSubview(headerHairline)

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: 54),

            headerTitleLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: Theme.Space.xl),
            headerTitleLabel.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),

            countBadge.leadingAnchor.constraint(equalTo: headerTitleLabel.trailingAnchor, constant: 8),
            countBadge.centerYAnchor.constraint(equalTo: headerTitleLabel.centerYAnchor),

            sortSegmented.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -Theme.Space.xl),
            sortSegmented.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            sortSegmented.widthAnchor.constraint(equalToConstant: 112),

            headerHairline.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerHairline.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            headerHairline.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            headerHairline.heightAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),
        ])
    }

    private func setupTableView() {
        tableView.backgroundColor = Theme.canvas
        tableView.separatorStyle = .singleLine
        tableView.separatorColor = Theme.hairline
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 66, bottom: 0, right: 20)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 120
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(CommentTableViewCell.self, forCellReuseIdentifier: CommentTableViewCell.reuseId)
        pagingSpinner.frame = CGRect(x: 0, y: 0, width: 0, height: 52)
        pagingSpinner.hidesWhenStopped = true
        tableView.tableFooterView = pagingSpinner
        view.addSubview(tableView)
    }

    /// The bottom bar rides the keyboard (`keyboardLayoutGuide` is the safe area when it is down): the
    /// read-only notice, or the compose row with a dismissible reply target above it.
    private func setupFooter() {
        footerBackdrop.backgroundColor = Theme.surface
        footerBackdrop.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerBackdrop)

        footerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footerContainer)

        footerHairline.backgroundColor = Theme.hairline
        footerHairline.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(footerHairline)

        footerNotice.text = "评论区当前为只读浏览"
        footerNotice.font = Theme.Font.meta()
        footerNotice.textColor = Theme.textTertiary
        footerNotice.textAlignment = .center

        replyLabel.font = Theme.Font.meta()
        replyLabel.textColor = Theme.textSecondary
        replyLabel.lineBreakMode = .byTruncatingTail
        replyLabel.translatesAutoresizingMaskIntoConstraints = false
        let clearReply = UIButton(type: .system)
        clearReply.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        clearReply.tintColor = Theme.textTertiary
        clearReply.accessibilityLabel = "取消回复"
        clearReply.translatesAutoresizingMaskIntoConstraints = false
        clearReply.addAction(UIAction { [weak self] _ in self?.setReplyTarget(nil) }, for: .touchUpInside)
        replyBar.addSubview(replyLabel)
        replyBar.addSubview(clearReply)

        inputField.placeholder = "说点什么…"
        inputField.font = Theme.Font.body()
        inputField.textColor = Theme.textPrimary
        inputField.backgroundColor = Theme.surfaceElevated
        inputField.applyContinuousCorners(18)
        inputField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        inputField.leftViewMode = .always
        inputField.clearButtonMode = .whileEditing
        inputField.returnKeyType = .send
        inputField.enablesReturnKeyAutomatically = true
        inputField.delegate = self
        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.addAction(UIAction { [weak self] _ in self?.refreshSendButton() }, for: .editingChanged)

        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
        sendButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sendButton.addAction(UIAction { [weak self] _ in self?.postComment() }, for: .touchUpInside)
        inputRow.addSubview(inputField)
        inputRow.addSubview(sendButton)

        let stack = UIStackView(arrangedSubviews: [replyBar, inputRow, footerNotice])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: footerContainer.topAnchor),

            footerBackdrop.topAnchor.constraint(equalTo: footerContainer.topAnchor),
            footerBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footerBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footerBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            footerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footerContainer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            footerHairline.topAnchor.constraint(equalTo: footerContainer.topAnchor),
            footerHairline.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor),
            footerHairline.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor),
            footerHairline.heightAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),

            stack.topAnchor.constraint(equalTo: footerContainer.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: Theme.Space.lg),
            stack.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -Theme.Space.lg),
            stack.bottomAnchor.constraint(equalTo: footerContainer.bottomAnchor, constant: -10),

            replyLabel.leadingAnchor.constraint(equalTo: replyBar.leadingAnchor, constant: 4),
            replyLabel.centerYAnchor.constraint(equalTo: replyBar.centerYAnchor),
            clearReply.leadingAnchor.constraint(greaterThanOrEqualTo: replyLabel.trailingAnchor, constant: 8),
            clearReply.trailingAnchor.constraint(equalTo: replyBar.trailingAnchor),
            clearReply.topAnchor.constraint(equalTo: replyBar.topAnchor),
            clearReply.bottomAnchor.constraint(equalTo: replyBar.bottomAnchor),
            clearReply.widthAnchor.constraint(equalToConstant: 28),
            clearReply.heightAnchor.constraint(equalToConstant: 24),

            inputField.leadingAnchor.constraint(equalTo: inputRow.leadingAnchor),
            inputField.topAnchor.constraint(equalTo: inputRow.topAnchor),
            inputField.bottomAnchor.constraint(equalTo: inputRow.bottomAnchor),
            inputField.heightAnchor.constraint(equalToConstant: 36),
            sendButton.leadingAnchor.constraint(equalTo: inputField.trailingAnchor, constant: 10),
            sendButton.trailingAnchor.constraint(equalTo: inputRow.trailingAnchor),
            sendButton.centerYAnchor.constraint(equalTo: inputRow.centerYAnchor),
        ])
        refreshCompose()
    }

    // MARK: - Compose

    /// The compose row or the read-only notice, the reply target and the send button's state.
    private func refreshCompose() {
        let compose = showsCompose
        inputRow.isHidden = !compose
        footerNotice.isHidden = compose
        replyBar.isHidden = !compose || replyTarget == nil
        if let replyTarget {
            replyLabel.text = "回复 @\(replyTarget.author)"
            inputField.placeholder = "回复 @\(replyTarget.author)…"
        } else {
            inputField.placeholder = "说点什么…"
        }
        if !compose, inputField.isFirstResponder { inputField.resignFirstResponder() }
        refreshSendButton()
    }

    private func refreshSendButton() {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = accentColor
        config.baseForegroundColor = Theme.accentOnFillInk(for: card.source)
        config.title = "发送"
        config.showsActivityIndicator = isPosting
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        sendButton.configuration = config
        sendButton.isEnabled = !isPosting && !draftText.isEmpty
        inputField.isEnabled = !isPosting
    }

    private var draftText: String {
        (inputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func setReplyTarget(_ comment: CommentItem?) {
        replyTarget = comment
        refreshCompose()
        if comment != nil { inputField.becomeFirstResponder() }
    }

    /// POST /api/v1/modes/{mode}/comments. Success clears the draft and shows the comment (or reply)
    /// in place; a failure keeps the draft.
    private func postComment() {
        let text = draftText
        guard let repository = store.coreRepository, !text.isEmpty, !isPosting else { return }
        let parent = replyTarget
        isPosting = true
        refreshSendButton()
        let card = card
        Task { [weak self] in
            do {
                let posted = try await repository.postComment(on: card, text: text, replyId: parent?.id)
                guard let self else { return }
                self.inputField.text = ""
                self.replyTarget = nil
                self.insertPosted(posted, under: parent)
                ToastPresenter.show("评论已发布", in: self)
            } catch {
                guard let self else { return }
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: card.source), in: self)
            }
            guard let self else { return }
            self.isPosting = false
            self.refreshCompose()
        }
    }

    /// A reply joins its parent's thread; a new comment goes on top of the "最新" order.
    private func insertPosted(_ posted: CommentItem, under parent: CommentItem?) {
        if let parent, let index = allComments.firstIndex(where: { $0.id == parent.id }) {
            let reply = CommentReplyItem(
                id: posted.id.isEmpty ? "\(parent.id)-mine-\(allComments[index].replies.count)" : posted.id,
                author: posted.author, text: posted.text, timeText: posted.timeText
            )
            allComments[index].replies.append(reply)
            allComments[index].replyCount += 1
        } else {
            allComments.insert(posted, at: 0)
            sortSegmented.selectedSegmentIndex = 1
            sortNewestFirst = true
        }
        refreshHeaderCount()
        refreshBackground()
        tableView.reloadData()
        if parent == nil, !allComments.isEmpty {
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: true)
        }
    }

    // MARK: - Loading

    /// Loads the first page (`reset`) or the next one from the core.
    private func loadPage(reset: Bool) {
        guard let repository = store.coreRepository, !isLoading else { return }
        if !reset, !hasMore { return }
        isLoading = true
        errorMessage = nil
        let cursor = reset ? "" : nextCursor
        if reset || allComments.isEmpty {
            refreshBackground()
        } else {
            pagingSpinner.startAnimating()
        }
        let card = card
        Task { [weak self] in
            do {
                let page = try await repository.comments(for: card, cursor: cursor)
                guard let self, !Task.isCancelled else { return }
                let known = Set(self.allComments.map(\.id))
                self.allComments = reset ? page.items : self.allComments + page.items.filter { !known.contains($0.id) }
                self.nextCursor = page.nextCursor
                self.hasMore = page.hasMore && !page.nextCursor.isEmpty
                if reset {
                    self.serverCanPost = page.canPost
                    self.refreshCompose()
                }
            } catch {
                guard let self, !(error is CancellationError) else { return }
                self.errorMessage = PlaybackEngine.message(for: error)
            }
            guard let self else { return }
            self.isLoading = false
            self.pagingSpinner.stopAnimating()
            self.refreshHeaderCount()
            self.refreshBackground()
            self.tableView.reloadData()
        }
    }

    /// Spinner, empty state or error with Retry when there are no rows to show.
    private func refreshBackground() {
        guard allComments.isEmpty else {
            tableView.backgroundView = nil
            if let errorMessage, !isLoading {
                ToastPresenter.show("加载更多评论失败：\(errorMessage)", in: self)
                self.errorMessage = nil
            }
            return
        }
        let container = UIView()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -30),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -32),
        ])
        if isLoading {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            stack.addArrangedSubview(spinner)
        } else {
            let label = UILabel()
            label.text = errorMessage.map { "评论加载失败：\($0)" } ?? "还没有评论"
            label.font = Theme.Font.body()
            label.textColor = Theme.textTertiary
            label.textAlignment = .center
            label.numberOfLines = 0
            stack.addArrangedSubview(label)
            if errorMessage != nil {
                var cfg = UIButton.Configuration.filled()
                cfg.baseBackgroundColor = accentColor
                cfg.baseForegroundColor = Theme.accentOnFillInk(for: card.source)
                cfg.cornerStyle = .capsule
                cfg.title = "重试"
                let retry = UIButton(configuration: cfg)
                retry.addAction(UIAction { [weak self] _ in self?.loadPage(reset: true) }, for: .touchUpInside)
                stack.addArrangedSubview(retry)
            }
        }
        tableView.backgroundView = container
    }

    private func refreshHeaderCount() {
        let label = card.commentCountText.isEmpty ? "\(allComments.count)" : "\(allComments.count) · \(card.commentCountText)"
        countBadge.configure(text: label, fill: Theme.surfaceElevated, ink: Theme.textSecondary)
    }

    // MARK: - Actions

    @objc private func didChangeSort() {
        sortNewestFirst = sortSegmented.selectedSegmentIndex == 1
        tableView.reloadData()
    }
}

// MARK: - UITableViewDataSource & Delegate

extension CommentsSheetController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        displayedComments.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: CommentTableViewCell.reuseId,
            for: indexPath
        ) as! CommentTableViewCell
        cell.configure(item: displayedComments[indexPath.row], accent: accentColor)
        return cell
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if indexPath.row >= allComments.count - 4 {
            loadPage(reset: false)
        }
    }

    /// Tapping a comment replies to it.
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard showsCompose, displayedComments.indices.contains(indexPath.row) else { return }
        setReplyTarget(displayedComments[indexPath.row])
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard showsCompose, displayedComments.indices.contains(indexPath.row) else { return nil }
        let comment = displayedComments[indexPath.row]
        let reply = UIContextualAction(style: .normal, title: "回复") { [weak self] _, _, done in
            self?.setReplyTarget(comment)
            done(true)
        }
        reply.backgroundColor = accentColor
        return UISwipeActionsConfiguration(actions: [reply])
    }
}

extension CommentsSheetController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        postComment()
        return false
    }
}

// MARK: - Comment Table View Cell

@MainActor
private final class CommentTableViewCell: UITableViewCell {
    static let reuseId = "CommentTableViewCell"

    private let avatarView = AvatarBadgeView()
    private let authorLabel = UILabel()
    private let pinnedBadge = PillBadgeView()
    private let metaLabel = UILabel()
    private let bodyLabel = UILabel()
    private let imageStrip = UIStackView()
    private var imageViews: [UIImageView] = []
    private var imageLoaders: [RemoteImageLoader] = []
    private let repliesWell = UIView()
    private let repliesStack = UIStackView()
    private let likeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = Theme.canvas
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        avatarView.prepareForReuse()
        imageLoaders.forEach { $0.cancel() }
    }

    private func setup() {
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(avatarView)

        let mainStack = UIStackView()
        mainStack.axis = .vertical
        mainStack.spacing = 6
        mainStack.alignment = .fill
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(mainStack)

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 6

        let nameMetaStack = UIStackView()
        nameMetaStack.axis = .vertical
        nameMetaStack.spacing = 2

        let authorRow = UIStackView()
        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 6

        authorLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        authorLabel.textColor = Theme.textPrimary

        pinnedBadge.isHidden = true

        authorRow.addArrangedSubview(authorLabel)
        authorRow.addArrangedSubview(pinnedBadge)
        authorRow.addArrangedSubview(UIView())

        metaLabel.font = Theme.Font.meta()
        metaLabel.textColor = Theme.textTertiary

        nameMetaStack.addArrangedSubview(authorRow)
        nameMetaStack.addArrangedSubview(metaLabel)

        likeLabel.font = Theme.Font.tabularMeta(size: 12, weight: .medium)
        likeLabel.textColor = Theme.textTertiary
        likeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        likeLabel.setContentHuggingPriority(.required, for: .horizontal)

        topRow.addArrangedSubview(nameMetaStack)
        topRow.addArrangedSubview(likeLabel)

        bodyLabel.font = Theme.Font.body()
        bodyLabel.textColor = Theme.textPrimary
        bodyLabel.numberOfLines = 0

        imageStrip.axis = .horizontal
        imageStrip.spacing = 6
        imageStrip.alignment = .leading
        for _ in 0..<3 {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.backgroundColor = Theme.surfaceElevated
            imageView.applyContinuousCorners(8)
            imageView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: 84),
                imageView.heightAnchor.constraint(equalToConstant: 84),
            ])
            imageViews.append(imageView)
            imageLoaders.append(RemoteImageLoader())
            imageStrip.addArrangedSubview(imageView)
        }
        imageStrip.addArrangedSubview(UIView())

        repliesWell.backgroundColor = Theme.surfaceElevated
        repliesWell.applyContinuousCorners(10)

        repliesStack.axis = .vertical
        repliesStack.spacing = 6
        repliesStack.translatesAutoresizingMaskIntoConstraints = false
        repliesWell.addSubview(repliesStack)

        NSLayoutConstraint.activate([
            repliesStack.topAnchor.constraint(equalTo: repliesWell.topAnchor, constant: 10),
            repliesStack.leadingAnchor.constraint(equalTo: repliesWell.leadingAnchor, constant: 12),
            repliesStack.trailingAnchor.constraint(equalTo: repliesWell.trailingAnchor, constant: -12),
            repliesStack.bottomAnchor.constraint(equalTo: repliesWell.bottomAnchor, constant: -10),
        ])

        mainStack.addArrangedSubview(topRow)
        mainStack.addArrangedSubview(bodyLabel)
        mainStack.addArrangedSubview(imageStrip)
        mainStack.addArrangedSubview(repliesWell)

        NSLayoutConstraint.activate([
            avatarView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.lg),
            avatarView.widthAnchor.constraint(equalToConstant: 36),
            avatarView.heightAnchor.constraint(equalToConstant: 36),

            mainStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            mainStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            mainStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.lg),
            mainStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
        ])
    }

    func configure(item: CommentItem, accent: UIColor) {
        avatarView.configure(name: item.author, mood: item.avatarMood, fontSize: 14, avatarURL: item.avatarURL)
        authorLabel.text = item.author
        metaLabel.text = [item.location, item.timeText].filter { !$0.isEmpty }.joined(separator: " · ")

        if item.isPinned {
            pinnedBadge.isHidden = false
            pinnedBadge.configure(text: "置顶", fill: accent.withAlphaComponent(0.14), ink: accent)
        } else {
            pinnedBadge.isHidden = true
        }

        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3
        bodyLabel.attributedText = NSAttributedString(
            string: item.text,
            attributes: [
                .font: Theme.Font.body(),
                .foregroundColor: Theme.textPrimary,
                .paragraphStyle: para,
            ]
        )

        let likeIcon = NSTextAttachment(image: UIImage(
            systemName: "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        )?.withTintColor(Theme.textTertiary, renderingMode: .alwaysOriginal) ?? UIImage())
        let likeText = NSMutableAttributedString(attachment: likeIcon)
        likeText.append(NSAttributedString(string: " \(MediaFormat.compactCount(item.likeCount))"))
        likeLabel.attributedText = likeText

        imageStrip.isHidden = item.imageURLs.isEmpty
        for (index, imageView) in imageViews.enumerated() {
            let url = item.imageURLs.indices.contains(index) ? item.imageURLs[index] : nil
            imageView.isHidden = url == nil
            imageLoaders[index].load(url) { image, _ in imageView.image = image }
        }

        repliesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let moreReplies = item.replyCount - item.replies.count
        repliesWell.isHidden = item.replies.isEmpty && moreReplies <= 0
        for reply in item.replies {
            let rLabel = UILabel()
            rLabel.numberOfLines = 0
            let attr = NSMutableAttributedString(
                string: "\(reply.author)：",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
                    .foregroundColor: Theme.textPrimary,
                ]
            )
            attr.append(NSAttributedString(
                string: reply.text,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: Theme.textSecondary,
                ]
            ))
            if !reply.timeText.isEmpty {
                attr.append(NSAttributedString(
                    string: "  \(reply.timeText)",
                    attributes: [
                        .font: Theme.Font.meta(),
                        .foregroundColor: Theme.textTertiary,
                    ]
                ))
            }
            rLabel.attributedText = attr
            repliesStack.addArrangedSubview(rLabel)
        }
        if moreReplies > 0 {
            let more = UILabel()
            more.text = "共 \(item.replyCount) 条回复"
            more.font = .systemFont(ofSize: 12.5, weight: .medium)
            more.textColor = accent
            repliesStack.addArrangedSubview(more)
        }
    }
}
