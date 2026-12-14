import UIKit

// MARK: - Content

/// What a comment row draws: a top-level comment, or a reply in its thread.
struct CommentContent {
    let id: String
    let author: String
    var avatarURL: URL?
    var avatarMood: ArtworkMood
    var level = 0
    var isVIP = false
    var isAuthor = false
    var isPinned = false
    var timeText = ""
    var location = ""
    /// Whom a reply answers; drawn as 「回复 @name :」 before the text.
    var replyTo = ""
    let text: String
    var segments: [CommentSegment] = []
    var imageURLs: [URL] = []
    var likeCount = 0
    var liked = false

    init(_ item: CommentItem) {
        id = item.id
        author = item.author
        avatarURL = item.avatarURL
        avatarMood = item.avatarMood
        level = item.level
        isVIP = item.isVIP
        isAuthor = item.isAuthor
        isPinned = item.isPinned
        timeText = item.timeText
        location = item.location
        replyTo = item.replyTo
        text = item.text
        segments = item.segments
        imageURLs = item.imageURLs
        likeCount = item.likeCount
        liked = item.liked
    }

    init(_ reply: CommentReplyItem) {
        id = reply.id
        author = reply.author
        avatarURL = reply.avatarURL
        avatarMood = reply.avatarMood
        timeText = reply.timeText
        location = reply.location
        replyTo = reply.replyTo
        text = reply.text
        segments = reply.segments
        imageURLs = reply.imageURLs
        likeCount = reply.likeCount
        liked = reply.liked
    }
}

extension CommentItem {
    /// The preview a thread keeps of one of its replies.
    var asReply: CommentReplyItem {
        CommentReplyItem(
            id: id, author: author, text: text, timeText: timeText,
            avatarURL: avatarURL, avatarMood: avatarMood, replyTo: replyTo, location: location,
            likeCount: likeCount, liked: liked, imageURLs: imageURLs, segments: segments
        )
    }
}

// MARK: - Rich text

extension NSAttributedString.Key {
    /// The address a link run opens.
    static let commentLink = NSAttributedString.Key("MyDouyin.commentLink")
}

/// Turns a comment's segments into text: emotes as inline pictures, mentions and links in the link color.
@MainActor
enum CommentRichText {
    static func make(
        text: String,
        segments: [CommentSegment],
        replyTo: String = "",
        font: UIFont,
        color: UIColor,
        linkColor: UIColor,
        onEmotesLoaded: @escaping @MainActor () -> Void
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        var link = base
        link[.foregroundColor] = linkColor

        let out = NSMutableAttributedString()
        if !replyTo.isEmpty {
            out.append(NSAttributedString(string: "回复 ", attributes: base))
            out.append(NSAttributedString(string: "@\(replyTo)", attributes: link))
            out.append(NSAttributedString(string: " : ", attributes: base))
        }

        let runs = segments.isEmpty ? [CommentSegment(kind: .text, text: text)] : segments
        let emoteSide = ceil(font.lineHeight * 1.25)
        var missing = Set<URL>()
        for run in runs {
            switch run.kind {
            case .text:
                out.append(NSAttributedString(string: run.text, attributes: base))
            case .mention:
                out.append(NSAttributedString(string: run.text, attributes: link))
            case .emote:
                guard let url = run.url, !EmoteImages.failed.contains(url) else {
                    out.append(NSAttributedString(string: run.text, attributes: base))
                    continue
                }
                let attachment = NSTextAttachment()
                if let image = ImagePipeline.shared.cachedImage(for: url) {
                    attachment.image = image
                } else {
                    attachment.image = UIImage()
                    missing.insert(url)
                }
                attachment.bounds = CGRect(x: 0, y: (font.capHeight - emoteSide) / 2, width: emoteSide, height: emoteSide)
                let piece = NSMutableAttributedString(attachment: attachment)
                piece.addAttributes(base, range: NSRange(location: 0, length: piece.length))
                out.append(piece)
            case .url:
                var attrs = link
                if let url = run.url { attrs[.commentLink] = url }
                out.append(symbol("link", font: font, color: linkColor, attributes: attrs))
                out.append(NSAttributedString(string: run.text, attributes: attrs))
            case .search:
                out.append(NSAttributedString(string: run.text, attributes: link))
                out.append(symbol("magnifyingglass", font: font, color: linkColor, attributes: link))
            }
        }
        if !missing.isEmpty {
            EmoteImages.whenLoaded(missing, onEmotesLoaded)
        }
        return out
    }

    private static func symbol(_ name: String, font: UIFont, color: UIColor, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let config = UIImage.SymbolConfiguration(font: font.withSize(font.pointSize * 0.8))
        guard let image = UIImage(systemName: name, withConfiguration: config)?.withTintColor(color, renderingMode: .alwaysOriginal) else {
            return NSAttributedString()
        }
        let piece = NSMutableAttributedString(attachment: NSTextAttachment(image: image))
        piece.addAttributes(attributes, range: NSRange(location: 0, length: piece.length))
        return piece
    }
}

/// Emote pictures in flight: every label waiting on one hears when it lands, and one that fails
/// is drawn as its text from then on.
@MainActor
enum EmoteImages {
    fileprivate static var failed = Set<URL>()
    private static var waiting: [URL: [@MainActor () -> Void]] = [:]

    static func whenLoaded(_ urls: Set<URL>, _ done: @escaping @MainActor () -> Void) {
        var remaining = urls.count
        let landed: @MainActor () -> Void = {
            remaining -= 1
            if remaining == 0 { done() }
        }
        for url in urls {
            if waiting[url] != nil {
                waiting[url]?.append(landed)
                continue
            }
            waiting[url] = [landed]
            Task { @MainActor in
                if (try? await ImagePipeline.shared.image(for: url)) == nil {
                    failed.insert(url)
                }
                for callback in waiting.removeValue(forKey: url) ?? [] { callback() }
            }
        }
    }
}

/// A label that tells which link run a point falls on.
@MainActor
final class CommentBodyLabel: UILabel {
    func link(at point: CGPoint) -> URL? {
        guard let attributed = attributedText, attributed.length > 0 else { return nil }
        let storage = NSTextStorage(attributedString: attributed)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: bounds.size)
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = numberOfLines
        container.lineBreakMode = lineBreakMode
        layout.addTextContainer(container)
        let index = layout.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < attributed.length else { return nil }
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: index, length: 1), actualCharacterRange: nil)
        guard layout.boundingRect(forGlyphRange: glyphs, in: container).insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        return attributed.attribute(.commentLink, at: index, effectiveRange: nil) as? URL
    }
}

// MARK: - Row

/// One comment in the Bilibili layout: avatar, name with level and UP badges, date and IP, rich text,
/// pictures, then 👍 and 💬. Tapping the text replies (or opens the link under the finger); a long
/// press copies.
@MainActor
final class CommentRowView: UIView, UIGestureRecognizerDelegate {
    var onReply: (() -> Void)?
    var onLike: (() -> Void)?
    var onOpenImage: ((Int) -> Void)?
    var onOpenLink: ((URL) -> Void)?
    /// Extra content under the action bar, such as a thread's preview.
    let footerStack = UIStackView()

    private let content: CommentContent
    private let accent: UIColor
    private let accentInk: UIColor
    private let bodyLabel = CommentBodyLabel()
    private let likeButton = UIButton(type: .system)
    private var imageLoaders: [RemoteImageLoader] = []

    init(content: CommentContent, accent: UIColor, accentInk: UIColor, avatarSize: CGFloat = 36, canReply: Bool) {
        self.content = content
        self.accent = accent
        self.accentInk = accentInk
        super.init(frame: .zero)
        build(avatarSize: avatarSize, canReply: canReply)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setLiked(_ liked: Bool, count: Int) {
        var config = likeButton.configuration ?? .plain()
        config.image = UIImage(
            systemName: liked ? "hand.thumbsup.fill" : "hand.thumbsup",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        )
        config.baseForegroundColor = liked ? accent : Theme.textTertiary
        config.attributedTitle = count > 0
            ? AttributedString(MediaFormat.compactCount(count), attributes: AttributeContainer([.font: Theme.Font.tabularMeta(size: 12, weight: .regular)]))
            : nil
        likeButton.configuration = config
        likeButton.accessibilityLabel = liked ? "取消点赞" : "点赞"
        likeButton.accessibilityValue = "\(count)"
    }

    private func build(avatarSize: CGFloat, canReply: Bool) {
        let avatar = AvatarBadgeView()
        avatar.configure(name: content.author, mood: content.avatarMood, fontSize: avatarSize * 0.36, avatarURL: content.avatarURL)
        avatar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(avatar)

        let column = UIStackView()
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = 6
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)

        column.addArrangedSubview(makeHeader())

        bodyLabel.numberOfLines = 0
        renderBody()
        column.addArrangedSubview(bodyLabel)

        if !content.imageURLs.isEmpty {
            column.addArrangedSubview(makePictures())
        }

        let actions = UIStackView()
        actions.axis = .horizontal
        actions.alignment = .center
        actions.spacing = 12
        var likeConfig = UIButton.Configuration.plain()
        likeConfig.imagePadding = 4
        likeConfig.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 6)
        likeButton.configuration = likeConfig
        setLiked(content.liked, count: content.likeCount)
        likeButton.addAction(UIAction { [weak self] _ in self?.onLike?() }, for: .touchUpInside)
        actions.addArrangedSubview(likeButton)
        if canReply {
            let replyButton = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: "bubble.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .regular))
            config.baseForegroundColor = Theme.textTertiary
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 6)
            replyButton.configuration = config
            replyButton.accessibilityLabel = "回复 \(content.author)"
            replyButton.addAction(UIAction { [weak self] _ in self?.onReply?() }, for: .touchUpInside)
            actions.addArrangedSubview(replyButton)
        }
        actions.addArrangedSubview(UIView())
        column.addArrangedSubview(actions)
        column.setCustomSpacing(2, after: actions)

        footerStack.axis = .vertical
        footerStack.spacing = 6
        column.addArrangedSubview(footerStack)

        NSLayoutConstraint.activate([
            avatar.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            avatar.leadingAnchor.constraint(equalTo: leadingAnchor),
            avatar.widthAnchor.constraint(equalToConstant: avatarSize),
            avatar.heightAnchor.constraint(equalToConstant: avatarSize),

            column.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            column.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 12),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        bodyLabel.isUserInteractionEnabled = true
        bodyLabel.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    private func renderBody() {
        let body = NSMutableAttributedString()
        if content.isPinned {
            body.append(NSAttributedString(attachment: Self.pinnedBadge(accent: accent, traits: traitCollection)))
            body.append(NSAttributedString(string: " "))
        }
        body.append(CommentRichText.make(
            text: content.text, segments: content.segments, replyTo: content.replyTo,
            font: .systemFont(ofSize: 15, weight: .regular), color: Theme.textPrimary, linkColor: PlayerPalette.linkBlue,
            onEmotesLoaded: { [weak self] in self?.renderBody() }
        ))
        bodyLabel.attributedText = body
    }

    private func makeHeader() -> UIView {
        let authorRow = UIStackView()
        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 5

        let name = UILabel()
        name.text = content.author
        name.font = .systemFont(ofSize: 13.5, weight: .semibold)
        name.textColor = (content.isVIP || content.isAuthor) ? accent : Theme.textSecondary
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorRow.addArrangedSubview(name)
        if content.level > 0 {
            authorRow.addArrangedSubview(Self.badge("LV\(content.level)", fill: Self.levelColor(content.level), ink: .white))
        }
        if content.isAuthor {
            authorRow.addArrangedSubview(Self.badge("UP", fill: accent, ink: accentInk))
        }
        authorRow.addArrangedSubview(UIView())

        let header = UIStackView(arrangedSubviews: [authorRow])
        header.axis = .vertical
        header.spacing = 2
        let date = MediaFormat.shortCommentDate(content.timeText)
        let place = content.location.isEmpty ? "" : "IP属地：\(content.location)"
        let meta = [date, place].filter { !$0.isEmpty }.joined(separator: "  ")
        if !meta.isEmpty {
            let metaLabel = UILabel()
            metaLabel.text = meta
            metaLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
            metaLabel.textColor = Theme.textTertiary
            header.addArrangedSubview(metaLabel)
        }
        return header
    }

    /// One picture large, several in a grid of three; the ninth shows how many more there are.
    private func makePictures() -> UIView {
        let urls = content.imageURLs
        let side: CGFloat = urls.count == 1 ? 132 : 84
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 4
        grid.alignment = .leading
        let shown = Array(urls.prefix(9))
        for rowStart in stride(from: 0, to: shown.count, by: 3) {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 4
            for index in rowStart..<min(rowStart + 3, shown.count) {
                let cell = PlayerPressControl()
                cell.backgroundColor = PlayerPalette.wellBg
                cell.applyContinuousCorners(8)
                cell.clipsToBounds = true
                cell.accessibilityLabel = "图片 \(index + 1)"
                cell.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    cell.widthAnchor.constraint(equalToConstant: side),
                    cell.heightAnchor.constraint(equalToConstant: side),
                ])
                let imageView = UIImageView()
                imageView.contentMode = .scaleAspectFill
                imageView.isUserInteractionEnabled = false
                imageView.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(imageView)
                NSLayoutConstraint.activate([
                    imageView.topAnchor.constraint(equalTo: cell.topAnchor),
                    imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                    imageView.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                    imageView.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
                ])
                let loader = RemoteImageLoader()
                loader.load(shown[index]) { image, _ in imageView.image = image }
                imageLoaders.append(loader)
                if index == 8, urls.count > 9 {
                    let more = UILabel()
                    more.text = "+\(urls.count - 9)"
                    more.font = .systemFont(ofSize: 18, weight: .semibold)
                    more.textColor = .white
                    more.textAlignment = .center
                    more.backgroundColor = UIColor(white: 0, alpha: 0.45)
                    more.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(more)
                    NSLayoutConstraint.activate([
                        more.topAnchor.constraint(equalTo: cell.topAnchor),
                        more.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                        more.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                        more.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
                    ])
                }
                cell.addAction(UIAction { [weak self] _ in self?.onOpenImage?(index) }, for: .touchUpInside)
                row.addArrangedSubview(cell)
            }
            grid.addArrangedSubview(row)
        }
        return grid
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        if let url = bodyLabel.link(at: gesture.location(in: bodyLabel)) {
            onOpenLink?(url)
        } else {
            onReply?()
        }
    }

    /// Buttons, pictures and the thread preview keep their own taps.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== self {
            if current is UIControl { return false }
            view = current.superview
        }
        return true
    }

    static func levelColor(_ level: Int) -> UIColor {
        switch level {
        case 6...: UIColor(hex: 0xFF4D3B)
        case 5: UIColor(hex: 0xFF6C00)
        case 4: UIColor(hex: 0xFF9A00)
        case 3: UIColor(hex: 0x7BCDEF)
        case 2: UIColor(hex: 0x95DDB2)
        default: UIColor(hex: 0xBFBFBF)
        }
    }

    static func badge(_ text: String, fill: UIColor, ink: UIColor) -> UIView {
        let label = CommentBadgeLabel()
        label.text = text
        label.font = .systemFont(ofSize: 9.5, weight: .bold)
        label.textColor = ink
        label.backgroundColor = fill
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    static func pinnedBadge(accent: UIColor, traits: UITraitCollection) -> NSTextAttachment {
        let resolved = accent.resolvedColor(with: traits)
        let size = CGSize(width: 28, height: 17)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let path = UIBezierPath(roundedRect: CGRect(x: 0.75, y: 0.75, width: size.width - 1.5, height: size.height - 1.5), cornerRadius: 3)
            path.lineWidth = 1
            resolved.setStroke()
            path.stroke()
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: resolved]
            let text = "置顶" as NSString
            let textSize = text.size(withAttributes: attrs)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2), withAttributes: attrs)
        }
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(x: 0, y: -3, width: size.width, height: size.height)
        return attachment
    }
}

extension CommentRowView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(title: "复制", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                    UIPasteboard.general.string = self?.content.text
                },
            ]
            if self.onReply != nil {
                actions.append(UIAction(title: "回复", image: UIImage(systemName: "arrowshape.turn.up.left")) { [weak self] _ in
                    self?.onReply?()
                })
            }
            return UIMenu(children: actions)
        }
    }
}

@MainActor
private final class CommentBadgeLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 3
        clipsToBounds = true
        textAlignment = .center
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + 8, height: size.height + 3)
    }
}

// MARK: - Emote panel

/// Each site's emote panel, fetched once; a site without one stays empty.
@MainActor
enum EmotePanelCache {
    private static var panels: [String: [EmotePackageItem]] = [:]

    static func packages(for card: MediaCard, store: AppStore) async -> [EmotePackageItem] {
        let key = card.rawSourceID ?? card.source.rawValue
        if let cached = panels[key] { return cached }
        guard let repository = store.coreRepository else { return [] }
        do {
            let packages = try await repository.emotePanel(for: card)
            panels[key] = packages
            return packages
        } catch CoreClientError.server(_, let detail) where detail.code == "unsupported" {
            panels[key] = []
            return []
        } catch {
            return []
        }
    }
}

/// The keyboard a comment field switches to for emotes: a grid of the open tab, the tabs below,
/// and a delete key. Picture emotes go in as their text ([doge]), which the site draws.
@MainActor
final class EmoteKeyboardView: UIInputView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let packages: [EmotePackageItem]
    private let onInsert: (String) -> Void
    private let onDelete: () -> Void
    private var selected = 0
    private let grid: UICollectionView
    private let tabs = UIStackView()

    init(packages: [EmotePackageItem], onInsert: @escaping (String) -> Void, onDelete: @escaping () -> Void) {
        self.packages = packages
        self.onInsert = onInsert
        self.onDelete = onDelete
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 4
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 280), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 280) }

    private func build() {
        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.contentInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        grid.register(EmoteCell.self, forCellWithReuseIdentifier: "emote")
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)

        let bar = UIView()
        bar.backgroundColor = Theme.surface
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)

        let tabScroll = UIScrollView()
        tabScroll.showsHorizontalScrollIndicator = false
        tabScroll.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(tabScroll)
        tabs.axis = .horizontal
        tabs.spacing = 4
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabScroll.addSubview(tabs)
        for (index, pkg) in packages.enumerated() {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
            if pkg.isText || pkg.iconURL == nil {
                config.title = pkg.title
            }
            button.configuration = config
            button.accessibilityLabel = pkg.title
            if !pkg.isText, let icon = pkg.iconURL {
                let iconView = UIImageView()
                iconView.contentMode = .scaleAspectFit
                iconView.isUserInteractionEnabled = false
                iconView.translatesAutoresizingMaskIntoConstraints = false
                button.addSubview(iconView)
                NSLayoutConstraint.activate([
                    iconView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                    iconView.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                    iconView.widthAnchor.constraint(equalToConstant: 26),
                    iconView.heightAnchor.constraint(equalToConstant: 26),
                    button.widthAnchor.constraint(equalToConstant: 44),
                ])
                Task { iconView.image = try? await ImagePipeline.shared.image(for: icon) }
            }
            button.addAction(UIAction { [weak self] _ in self?.select(index) }, for: .touchUpInside)
            tabs.addArrangedSubview(button)
        }

        let delete = UIButton(type: .system)
        var deleteConfig = UIButton.Configuration.plain()
        deleteConfig.image = UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular))
        deleteConfig.baseForegroundColor = Theme.textSecondary
        delete.configuration = deleteConfig
        delete.accessibilityLabel = "删除"
        delete.addAction(UIAction { [weak self] _ in self?.onDelete() }, for: .touchUpInside)
        delete.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(delete)

        let empty = UILabel()
        empty.text = "暂无表情"
        empty.font = Theme.Font.meta()
        empty.textColor = Theme.textTertiary
        empty.isHidden = !packages.isEmpty
        empty.translatesAutoresizingMaskIntoConstraints = false
        addSubview(empty)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: bar.topAnchor),

            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),

            tabScroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6),
            tabScroll.topAnchor.constraint(equalTo: bar.topAnchor),
            tabScroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            tabScroll.trailingAnchor.constraint(equalTo: delete.leadingAnchor, constant: -4),
            tabs.topAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.bottomAnchor),
            tabs.leadingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: tabScroll.contentLayoutGuide.trailingAnchor),
            tabs.heightAnchor.constraint(equalTo: tabScroll.frameLayoutGuide.heightAnchor),

            delete.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            delete.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            delete.widthAnchor.constraint(equalToConstant: 48),

            empty.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: grid.centerYAnchor),
        ])
        select(0)
    }

    private func select(_ index: Int) {
        guard packages.indices.contains(index) else { return }
        selected = index
        for (i, view) in tabs.arrangedSubviews.enumerated() {
            view.backgroundColor = i == index ? Theme.textTertiary.withAlphaComponent(0.18) : .clear
            view.layer.cornerRadius = 8
        }
        grid.reloadData()
        grid.setContentOffset(CGPoint(x: -grid.contentInset.left, y: -grid.contentInset.top), animated: false)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        packages.indices.contains(selected) ? packages[selected].emotes.count : 0
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "emote", for: indexPath) as! EmoteCell
        cell.configure(packages[selected].emotes[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = collectionView.bounds.width - collectionView.contentInset.left - collectionView.contentInset.right
        let columns: CGFloat = packages[selected].isText ? 3 : 8
        return CGSize(width: floor(width / columns), height: packages[selected].isText ? 38 : 44)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        UIDevice.current.playInputClick()
        onInsert(packages[selected].emotes[indexPath.item].text)
    }
}

extension EmoteKeyboardView: UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

@MainActor
private final class EmoteCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let label = UILabel()
    private let loader = RemoteImageLoader()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 13)
        label.textColor = Theme.textPrimary
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 32),
            imageView.heightAnchor.constraint(equalToConstant: 32),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ emote: EmoteItem) {
        accessibilityLabel = emote.text
        isAccessibilityElement = true
        if let url = emote.url {
            label.isHidden = true
            imageView.isHidden = false
            loader.load(url) { [weak self] image, _ in self?.imageView.image = image }
        } else {
            loader.cancel()
            imageView.isHidden = true
            label.isHidden = false
            label.text = emote.text
        }
    }
}

extension UITextField {
    /// Switches between the system keyboard and `emotes`, keeping the field focused.
    func toggleEmoteKeyboard(_ emotes: @autoclosure () -> EmoteKeyboardView) {
        inputView = inputView == nil ? emotes() : nil
        if isFirstResponder {
            reloadInputViews()
        } else {
            becomeFirstResponder()
        }
    }

    /// Inserts at the caret, as typing would.
    func insertEmote(_ text: String) {
        insertText(text)
        sendActions(for: .editingChanged)
    }

    /// Deletes back over the character, or the whole [emote], before the caret.
    func deleteEmoteBackward() {
        if let range = selectedTextRange, range.isEmpty,
           let before = textRange(from: beginningOfDocument, to: range.start), let head = text(in: before),
           head.hasSuffix("]"), let open = head.lastIndex(of: "["),
           let start = position(from: range.start, offset: -head[open...].count),
           let emote = textRange(from: start, to: range.start) {
            replace(emote, withText: "")
        } else {
            deleteBackward()
        }
        sendActions(for: .editingChanged)
    }
}
