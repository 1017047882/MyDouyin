import UIKit

@MainActor
final class CommentsSheetController: UIViewController {

    private let card: MediaCard
    private let store: AppStore

    private var allComments: [CommentItem]
    private var sortNewestFirst: Bool = false

    private let headerContainer = UIView()
    private let headerTitleLabel = UILabel()
    private let countBadge = PillBadgeView()
    private let sortSegmented = UISegmentedControl(items: ["最热", "最新"])
    private let headerHairline = UIView()

    private let tableView = UITableView(frame: .zero, style: .plain)

    private let composerContainer = UIView()
    private let composerHairline = UIView()
    private let textField = UITextField()
    private let sendButton = UIButton(type: .system)

    private var accentColor: UIColor { Theme.accent(for: card.source) }
    private var accentOnFill: UIColor { Theme.accentOnFillInk(for: card.source) }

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
        self.allComments = store.repository.comments(for: card)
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
        setupComposer()
        refreshHeaderCount()
        updateSendButtonState()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: CommentsSheetController, _) in
            self.textField.layer.borderColor = Theme.hairline.resolvedColor(with: self.traitCollection).cgColor
        }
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
        tableView.keyboardDismissMode = .interactive
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(CommentTableViewCell.self, forCellReuseIdentifier: CommentTableViewCell.reuseId)
        view.addSubview(tableView)
    }

    private func setupComposer() {
        composerContainer.backgroundColor = Theme.surface
        composerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composerContainer)

        composerHairline.backgroundColor = Theme.hairline
        composerHairline.translatesAutoresizingMaskIntoConstraints = false
        composerContainer.addSubview(composerHairline)

        textField.placeholder = "善语结善缘，说说你的看法..."
        textField.font = Theme.Font.body()
        textField.textColor = Theme.textPrimary
        textField.backgroundColor = Theme.surfaceElevated
        textField.applyContinuousCorners(20)
        textField.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 1)
        textField.layer.borderColor = Theme.hairline.resolvedColor(with: traitCollection).cgColor
        textField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 40))
        textField.leftViewMode = .always
        textField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 40))
        textField.rightViewMode = .always
        textField.returnKeyType = .send
        textField.delegate = self
        textField.addTarget(self, action: #selector(textDidChange), for: .editingChanged)
        textField.translatesAutoresizingMaskIntoConstraints = false

        var sendCfg = UIButton.Configuration.filled()
        sendCfg.baseBackgroundColor = accentColor
        sendCfg.baseForegroundColor = accentOnFill
        sendCfg.cornerStyle = .capsule
        sendCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        sendCfg.attributedTitle = AttributedString(
            "发送",
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)])
        )
        sendButton.configuration = sendCfg
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.addTarget(self, action: #selector(didTapSend), for: .touchUpInside)

        composerContainer.addSubview(textField)
        composerContainer.addSubview(sendButton)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: composerContainer.topAnchor),

            composerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composerContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            composerHairline.topAnchor.constraint(equalTo: composerContainer.topAnchor),
            composerHairline.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor),
            composerHairline.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor),
            composerHairline.heightAnchor.constraint(equalToConstant: 1.0 / max(traitCollection.displayScale, 1)),

            textField.topAnchor.constraint(equalTo: composerContainer.topAnchor, constant: 10),
            textField.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: Theme.Space.lg),
            textField.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -10),
            textField.heightAnchor.constraint(equalToConstant: 40),

            sendButton.leadingAnchor.constraint(equalTo: textField.trailingAnchor, constant: Theme.Space.sm),
            sendButton.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -Theme.Space.lg),
            sendButton.centerYAnchor.constraint(equalTo: textField.centerYAnchor),
            sendButton.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    // MARK: - Helpers

    private func refreshHeaderCount() {
        let label = card.commentCountText.isEmpty ? "\(allComments.count)" : "\(allComments.count) · \(card.commentCountText)"
        countBadge.configure(text: label, fill: Theme.surfaceElevated, ink: Theme.textSecondary)
    }

    private func updateSendButtonState() {
        let hasText = !(textField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        sendButton.isEnabled = hasText
        sendButton.alpha = hasText ? 1.0 : 0.45
    }

    private func submitComment() {
        let trimmed = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let created = CommentItem(
            id: "local-\(UUID().uuidString.prefix(8))",
            author: "我",
            location: "本地",
            text: trimmed,
            timeText: "刚刚",
            likeCount: 0,
            liked: false,
            isPinned: false,
            replies: [],
            avatarMood: card.artworkMood
        )

        if let firstNonPinned = allComments.firstIndex(where: { !$0.isPinned }) {
            allComments.insert(created, at: firstNonPinned)
        } else {
            allComments.append(created)
        }

        sortNewestFirst = true
        sortSegmented.selectedSegmentIndex = 1
        textField.text = ""
        textField.resignFirstResponder()
        updateSendButtonState()
        refreshHeaderCount()
        tableView.reloadData()

        if !displayedComments.isEmpty {
            tableView.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: true)
        }
        ToastPresenter.show("评论已发送", in: self)
    }

    // MARK: - Actions

    @objc private func didChangeSort() {
        sortNewestFirst = sortSegmented.selectedSegmentIndex == 1
        tableView.reloadData()
    }

    @objc private func textDidChange() {
        updateSendButtonState()
    }

    @objc private func didTapSend() {
        submitComment()
    }

    private func toggleLike(for commentId: String) {
        guard let idx = allComments.firstIndex(where: { $0.id == commentId }) else { return }
        allComments[idx].liked.toggle()
        allComments[idx].likeCount = max(0, allComments[idx].likeCount + (allComments[idx].liked ? 1 : -1))
        tableView.reloadData()
    }
}

// MARK: - UITextFieldDelegate

extension CommentsSheetController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        submitComment()
        return true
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
        let item = displayedComments[indexPath.row]
        cell.configure(item: item, accent: accentColor) { [weak self] in
            self?.toggleLike(for: item.id)
        }
        return cell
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
    private let repliesWell = UIView()
    private let repliesStack = UIStackView()
    private let likeButton = UIButton(type: .system)

    private var onToggleLike: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = Theme.canvas
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        likeButton.translatesAutoresizingMaskIntoConstraints = false
        likeButton.addTarget(self, action: #selector(handleLike), for: .touchUpInside)
        likeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            likeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            likeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])

        topRow.addArrangedSubview(nameMetaStack)
        topRow.addArrangedSubview(likeButton)

        bodyLabel.font = Theme.Font.body()
        bodyLabel.textColor = Theme.textPrimary
        bodyLabel.numberOfLines = 0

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

    func configure(item: CommentItem, accent: UIColor, onToggleLike: @escaping () -> Void) {
        self.onToggleLike = onToggleLike

        avatarView.configure(name: item.author, mood: item.avatarMood, fontSize: 14)
        authorLabel.text = item.author
        metaLabel.text = "\(item.location) · \(item.timeText)"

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

        var lCfg = UIButton.Configuration.plain()
        lCfg.image = UIImage(
            systemName: item.liked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        )
        lCfg.imagePadding = 4
        lCfg.baseForegroundColor = item.liked ? UIColor(hex: 0xE61F47) : Theme.textTertiary
        lCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 2)
        lCfg.attributedTitle = AttributedString(
            MediaFormat.compactCount(item.likeCount),
            attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .medium)])
        )
        likeButton.configuration = lCfg

        repliesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        repliesWell.isHidden = item.replies.isEmpty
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
            attr.append(NSAttributedString(
                string: "  \(reply.timeText)",
                attributes: [
                    .font: Theme.Font.meta(),
                    .foregroundColor: Theme.textTertiary,
                ]
            ))
            rLabel.attributedText = attr
            repliesStack.addArrangedSubview(rLabel)
        }
    }

    @objc private func handleLike() {
        UIView.animate(withDuration: 0.12, animations: {
            self.likeButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        }, completion: { _ in
            UIView.animate(withDuration: 0.15) {
                self.likeButton.transform = .identity
            }
        })
        onToggleLike?()
    }
}
