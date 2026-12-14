import UIKit

/// 评论详情: one comment and every reply under it, paged from the core, with a composer that
/// answers the thread or one of its replies.
@MainActor
final class CommentThreadViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    /// The thread's root as it now stands (like, reply count, newest replies), for the list behind.
    var onRootChanged: ((CommentItem) -> Void)?
    var onOpenLink: ((URL) -> Void)?

    private var root: CommentItem
    private let card: MediaCard
    private let store: AppStore
    private let canPost: Bool
    private let accent: UIColor
    private let accentInk: UIColor

    private var replies: [CommentItem] = []
    private var cursor = ""
    private var hasMore = true
    private var isLoading = false
    private var loadError: String?
    private var replyTarget: CommentItem?
    private var isPosting = false
    private var emotes: [EmotePackageItem] = []

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let composer = UIView()
    private let replyLabel = UILabel()
    private let field = UITextField()
    private let emoteButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)

    init(card: MediaCard, root: CommentItem, store: AppStore, canPost: Bool) {
        self.card = card
        self.root = root
        self.store = store
        self.canPost = canPost
        accent = Theme.accent(for: card.source)
        accentInk = Theme.accentOnFillInk(for: card.source)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PlayerPalette.panelBg

        let title = UILabel()
        title.text = "评论详情"
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textColor = Theme.textPrimary
        title.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(title)

        let close = UIButton(type: .system)
        var closeConfig = UIButton.Configuration.plain()
        closeConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        closeConfig.baseForegroundColor = Theme.textSecondary
        close.configuration = closeConfig
        close.accessibilityLabel = "关闭"
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(close)

        let topLine = UIView()
        topLine.backgroundColor = Theme.hairline
        topLine.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topLine)

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.sectionHeaderTopPadding = 0
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .interactive
        tableView.register(CommentHostCell.self, forCellReuseIdentifier: "row")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "status")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        setupComposer()

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            close.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            topLine.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            topLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topLine.heightAnchor.constraint(equalToConstant: 0.5),

            tableView.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: composer.topAnchor),
        ])

        loadPage()
        Task { [weak self] in
            guard let self else { return }
            self.emotes = await EmotePanelCache.packages(for: self.card, store: self.store)
            self.emoteButton.isHidden = self.emotes.isEmpty
        }
    }

    // MARK: Composer

    private func setupComposer() {
        composer.backgroundColor = PlayerPalette.panelBg
        composer.isHidden = !canPost
        composer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composer)

        let line = UIView()
        line.backgroundColor = Theme.hairline
        line.translatesAutoresizingMaskIntoConstraints = false
        composer.addSubview(line)

        replyLabel.font = Theme.Font.meta()
        replyLabel.textColor = Theme.textSecondary

        field.font = .systemFont(ofSize: 14)
        field.textColor = Theme.textPrimary
        field.backgroundColor = PlayerPalette.inputBg
        field.applyContinuousCorners(18)
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .send
        field.enablesReturnKeyAutomatically = true
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.refreshSend() }, for: .editingChanged)

        var emoteConfig = UIButton.Configuration.plain()
        emoteConfig.image = UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
        emoteConfig.baseForegroundColor = Theme.textSecondary
        emoteConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        emoteButton.configuration = emoteConfig
        emoteButton.accessibilityLabel = "表情"
        emoteButton.isHidden = true
        emoteButton.addAction(UIAction { [weak self] _ in self?.toggleEmotes() }, for: .touchUpInside)

        sendButton.addAction(UIAction { [weak self] _ in self?.post() }, for: .touchUpInside)
        sendButton.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [field, emoteButton, sendButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        let stack = UIStackView(arrangedSubviews: [replyLabel, row])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        composer.addSubview(stack)

        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            line.topAnchor.constraint(equalTo: composer.topAnchor),
            line.leadingAnchor.constraint(equalTo: composer.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: composer.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 0.5),
            stack.topAnchor.constraint(equalTo: composer.topAnchor, constant: 8),
            stack.leadingAnchor.constraint(equalTo: composer.leadingAnchor, constant: Theme.Space.lg),
            stack.trailingAnchor.constraint(equalTo: composer.trailingAnchor, constant: -Theme.Space.lg),
            stack.bottomAnchor.constraint(equalTo: composer.bottomAnchor, constant: -8),
            field.heightAnchor.constraint(equalToConstant: 36),
        ])
        if !canPost {
            composer.heightAnchor.constraint(equalToConstant: 0).isActive = true
        }
        setReplyTarget(nil)
    }

    private func setReplyTarget(_ target: CommentItem?) {
        replyTarget = target
        let name = target?.author ?? root.author
        replyLabel.text = "回复 @\(name)"
        field.placeholder = "回复 @\(name)…"
        refreshSend()
    }

    private func refreshSend() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.baseBackgroundColor = accent
        config.baseForegroundColor = accentInk
        config.title = "发送"
        config.showsActivityIndicator = isPosting
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        sendButton.configuration = config
        sendButton.isEnabled = !text.isEmpty && !isPosting
        field.isEnabled = !isPosting
    }

    private func toggleEmotes() {
        field.toggleEmoteKeyboard(EmoteKeyboardView(
            packages: emotes,
            onInsert: { [weak self] text in self?.field.insertEmote(text) },
            onDelete: { [weak self] in self?.field.deleteEmoteBackward() }
        ))
        emoteButton.configuration?.image = UIImage(
            systemName: field.inputView == nil ? "face.smiling" : "keyboard",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        )
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        post()
        return false
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        textField.inputView = nil
        emoteButton.configuration?.image = UIImage(systemName: "face.smiling", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular))
    }

    private func post() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isPosting, let repository = store.coreRepository else { return }
        isPosting = true
        refreshSend()
        let target = replyTarget
        Task { [weak self] in
            guard let self else { return }
            do {
                var posted = try await repository.postComment(
                    on: self.card, episodeId: nil, text: text, replyId: self.root.id, replyToReplyId: target?.id
                )
                if posted.replyTo.isEmpty, let target { posted.replyTo = target.author }
                self.field.text = ""
                self.field.inputView = nil
                self.field.resignFirstResponder()
                self.replies.insert(posted, at: 0)
                self.root.replyCount += 1
                self.root.replies.insert(posted.asReply, at: 0)
                self.onRootChanged?(self.root)
                self.setReplyTarget(nil)
                self.tableView.reloadData()
                ToastPresenter.show("回复已发布", in: self)
            } catch {
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: self.card.source), in: self)
            }
            self.isPosting = false
            self.refreshSend()
        }
    }

    // MARK: Data

    private func loadPage() {
        guard hasMore, !isLoading, let repository = store.coreRepository else { return }
        isLoading = true
        let cursor = cursor
        Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await repository.commentReplies(for: self.card, parentId: self.root.id, cursor: cursor)
                let known = Set(self.replies.map(\.id))
                self.replies.append(contentsOf: page.items.filter { !known.contains($0.id) })
                self.cursor = page.nextCursor
                self.hasMore = page.hasMore && !page.nextCursor.isEmpty
                if page.totalCount > 0 { self.root.replyCount = max(page.totalCount, self.replies.count) }
                self.loadError = nil
            } catch {
                self.loadError = PlaybackEngine.message(for: error)
                self.hasMore = false
            }
            self.isLoading = false
            self.tableView.reloadData()
        }
    }

    private func toggleLike(replyIndex: Int?) {
        guard let repository = store.coreRepository else { return }
        let item = replyIndex.map { replies[$0] } ?? root
        let liked = !item.liked
        let count = max(0, item.likeCount + (liked ? 1 : -1))
        applyLike(id: item.id, liked: liked, count: count)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await repository.likeComment(on: self.card, episodeId: nil, commentId: item.id, like: liked)
            } catch {
                self.applyLike(id: item.id, liked: item.liked, count: item.likeCount)
                ToastPresenter.show(PlaybackEngine.interactionFailure(error, source: self.card.source), in: self)
            }
        }
    }

    private func applyLike(id: String, liked: Bool, count: Int) {
        if root.id == id {
            root.liked = liked
            root.likeCount = count
            onRootChanged?(root)
        } else if let index = replies.firstIndex(where: { $0.id == id }) {
            replies[index].liked = liked
            replies[index].likeCount = count
            if let preview = root.replies.firstIndex(where: { $0.id == id }) {
                root.replies[preview].liked = liked
                root.replies[preview].likeCount = count
                onRootChanged?(root)
            }
        }
        for cell in tableView.visibleCells {
            guard let host = cell as? CommentHostCell, host.commentId == id else { continue }
            host.row?.setLiked(liked, count: count)
        }
    }

    private func openImages(_ urls: [URL], at index: Int) {
        present(ImageGalleryViewController(urls: urls, startIndex: index), animated: true)
    }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : replies.count + 1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 1, indexPath.row == replies.count {
            let cell = tableView.dequeueReusableCell(withIdentifier: "status", for: indexPath)
            var config = cell.defaultContentConfiguration()
            config.text = loadError.map { "回复加载失败：\($0)" } ?? (isLoading || hasMore ? "加载中…" : (replies.isEmpty ? "还没有回复" : "没有更多回复了"))
            config.textProperties.font = Theme.Font.meta()
            config.textProperties.color = Theme.textTertiary
            config.textProperties.alignment = .center
            cell.contentConfiguration = config
            cell.backgroundColor = .clear
            cell.selectionStyle = .none
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath) as! CommentHostCell
        let isRoot = indexPath.section == 0
        let item = isRoot ? root : replies[indexPath.row]
        let row = CommentRowView(
            content: CommentContent(item), accent: accent, accentInk: accentInk,
            avatarSize: isRoot ? 36 : 30, canReply: canPost
        )
        if canPost {
            row.onReply = { [weak self] in
                self?.setReplyTarget(isRoot ? nil : item)
                self?.field.becomeFirstResponder()
            }
        }
        row.onLike = { [weak self] in self?.toggleLike(replyIndex: isRoot ? nil : indexPath.row) }
        row.onOpenImage = { [weak self] index in self?.openImages(item.imageURLs, at: index) }
        row.onOpenLink = { [weak self] url in self?.onOpenLink?(url) }
        cell.host(row, commentId: item.id)
        return cell
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 1 ? UITableView.automaticDimension : 0
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 1 else { return nil }
        let header = UIView()
        header.backgroundColor = PlayerPalette.panelBg
        let divider = UIView()
        divider.backgroundColor = PlayerPalette.wellBg
        divider.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(divider)
        let label = UILabel()
        label.text = root.replyCount > 0 ? "相关回复共 \(root.replyCount) 条" : "相关回复"
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = Theme.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(label)
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: header.topAnchor),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 8),
            label.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: Theme.Space.lg),
            label.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -4),
        ])
        return header
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if indexPath.section == 1, indexPath.row >= replies.count - 3 {
            loadPage()
        }
    }
}

/// A table cell that shows one `CommentRowView`, built fresh for each comment it hosts.
@MainActor
private final class CommentHostCell: UITableViewCell {
    private(set) var row: CommentRowView?
    private(set) var commentId = ""

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func host(_ row: CommentRowView, commentId: String) {
        self.row?.removeFromSuperview()
        self.row = row
        self.commentId = commentId
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.lg),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.lg),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }
}
