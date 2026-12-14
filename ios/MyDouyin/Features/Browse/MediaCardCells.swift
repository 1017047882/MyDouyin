import UIKit

// MARK: - Internal Helpers

/// Compact dark frosted badge pill with an optional colored dot or SF Symbol prefix.
@MainActor
private final class MediaOverlayPill: UIView {
    private let dotView = UIView()
    private let symbolView = UIImageView()
    private let label = UILabel()
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyContinuousCorners(Theme.Radius.badge)
        backgroundColor = UIColor(white: 0.06, alpha: 0.70)

        dotView.layer.cornerRadius = 3
        dotView.isHidden = true
        dotView.translatesAutoresizingMaskIntoConstraints = false

        symbolView.contentMode = .scaleAspectFit
        symbolView.isHidden = true
        symbolView.translatesAutoresizingMaskIntoConstraints = false

        label.font = Theme.Font.tabularMeta(size: 11, weight: .semibold)
        label.textColor = .white

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.addArrangedSubview(dotView)
        stack.addArrangedSubview(symbolView)
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            dotView.widthAnchor.constraint(equalToConstant: 6),
            dotView.heightAnchor.constraint(equalToConstant: 6),

            symbolView.widthAnchor.constraint(equalToConstant: 10),
            symbolView.heightAnchor.constraint(equalToConstant: 10),

            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        text: String,
        fill: UIColor = UIColor(white: 0.06, alpha: 0.70),
        ink: UIColor = .white,
        dotColor: UIColor? = nil,
        symbolName: String? = nil,
        symbolTint: UIColor = .white
    ) {
        backgroundColor = fill
        label.text = text
        label.textColor = ink

        if let dotColor {
            dotView.isHidden = false
            dotView.backgroundColor = dotColor
        } else {
            dotView.isHidden = true
        }

        if let symbolName {
            symbolView.isHidden = false
            let cfg = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            symbolView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
            symbolView.tintColor = symbolTint
        } else {
            symbolView.isHidden = true
        }
    }
}

private enum HongguoDotPalette {
    static let liveActionCoral = UIColor(hex: 0xFF5A4E)
    static let comicIndigo = UIColor(hex: 0x6366F1)
    static let scoreGold = UIColor(hex: 0xFBBF24)
}

// MARK: - 1. HeroSpotlightCell (16:9 Editorial Hero Banner)

@MainActor
final class HeroSpotlightCell: UICollectionViewCell {
    static let reuseId = "HeroSpotlightCell"

    private let cardFrame = UIView()
    private let artworkView = MediaArtworkView()
    private let bottomScrim = CAGradientLayer()
    private let metaBadge = MediaOverlayPill()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let ctaContainer = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let ctaIcon = UIImageView()
    private let ctaLabel = UILabel()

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

        cardFrame.backgroundColor = Theme.surface
        cardFrame.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardFrame)

        artworkView.applyContinuousCorners(18)
        artworkView.clipsToBounds = true
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(artworkView)

        bottomScrim.colors = [
            UIColor.clear.cgColor,
            UIColor(white: 0, alpha: 0.36).cgColor,
            UIColor(white: 0, alpha: 0.80).cgColor,
        ]
        bottomScrim.locations = [0.25, 0.62, 1.0]
        artworkView.layer.addSublayer(bottomScrim)

        metaBadge.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(metaBadge)

        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(titleLabel)

        subtitleLabel.font = Theme.Font.caption()
        subtitleLabel.textColor = UIColor(white: 1.0, alpha: 0.78)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(subtitleLabel)

        ctaContainer.applyContinuousCorners(16)
        ctaContainer.clipsToBounds = true
        ctaContainer.layer.borderWidth = 0.5
        ctaContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.24).cgColor
        ctaContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        ctaContainer.setContentHuggingPriority(.required, for: .horizontal)
        ctaContainer.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(ctaContainer)

        let playCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        ctaIcon.image = UIImage(systemName: "play.fill", withConfiguration: playCfg)
        ctaIcon.tintColor = .white
        ctaIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        ctaIcon.translatesAutoresizingMaskIntoConstraints = false

        ctaLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        ctaLabel.textColor = .white
        ctaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        ctaLabel.setContentHuggingPriority(.required, for: .horizontal)
        ctaLabel.translatesAutoresizingMaskIntoConstraints = false

        let ctaStack = UIStackView(arrangedSubviews: [ctaIcon, ctaLabel])
        ctaStack.axis = .horizontal
        ctaStack.alignment = .center
        ctaStack.spacing = 5
        ctaStack.translatesAutoresizingMaskIntoConstraints = false
        ctaContainer.contentView.addSubview(ctaStack)

        NSLayoutConstraint.activate([
            cardFrame.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardFrame.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardFrame.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardFrame.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            metaBadge.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 16),
            metaBadge.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -8),

            titleLabel.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: ctaContainer.leadingAnchor, constant: -12),
            titleLabel.bottomAnchor.constraint(equalTo: subtitleLabel.topAnchor, constant: -4),

            subtitleLabel.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 16),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: ctaContainer.leadingAnchor, constant: -12),
            subtitleLabel.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -16),

            ctaContainer.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -16),
            ctaContainer.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -16),
            ctaContainer.heightAnchor.constraint(equalToConstant: 32),

            ctaStack.leadingAnchor.constraint(equalTo: ctaContainer.contentView.leadingAnchor, constant: 12),
            ctaStack.trailingAnchor.constraint(equalTo: ctaContainer.contentView.trailingAnchor, constant: -12),
            ctaStack.centerYAnchor.constraint(equalTo: ctaContainer.contentView.centerYAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: HeroSpotlightCell, _) in
            self.cardFrame.applyCardChrome(cornerRadius: 18)
        }
        cardFrame.applyCardChrome(cornerRadius: 18)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bottomScrim.frame = artworkView.bounds
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardFrame.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(with card: MediaCard) {
        let accent = Theme.accent(for: card.source)
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            topLeftText: card.badge.isEmpty ? card.source.label : card.badge,
            topLeftAccent: accent.withAlphaComponent(0.92),
            progress: card.progressFraction,
            progressAccent: accent,
            showBottomScrim: false,
            coverURL: card.coverURL
        )

        titleLabel.text = card.title
        subtitleLabel.text = card.subtitle.isEmpty ? card.author : card.subtitle

        if !card.score.isEmpty {
            let metaText = card.categoryTag.isEmpty ? card.score : "\(card.score) · \(card.categoryTag)"
            metaBadge.isHidden = false
            metaBadge.configure(
                text: metaText,
                fill: UIColor(white: 0.08, alpha: 0.66),
                ink: .white,
                symbolName: "star.fill",
                symbolTint: HongguoDotPalette.scoreGold
            )
        } else if !card.categoryTag.isEmpty {
            let extra = card.viewerCountText.isEmpty ? card.publishedText : card.viewerCountText
            let text = extra.isEmpty ? card.categoryTag : "\(card.categoryTag) · \(extra)"
            metaBadge.isHidden = false
            metaBadge.configure(text: text)
        } else {
            metaBadge.isHidden = true
        }

        switch card.source {
        case .fanqie:
            ctaLabel.text = "立即阅读"
            ctaIcon.image = UIImage(systemName: "book.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        case .ximalaya:
            ctaLabel.text = "立即收听"
            ctaIcon.image = UIImage(systemName: "headphones", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        default:
            ctaLabel.text = "立即播放"
            ctaIcon.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        }
    }
}

// MARK: - 2. ShortVideoCardCell (3:4 Portrait Card for Douyin / TikTok)

@MainActor
final class ShortVideoCardCell: UICollectionViewCell {
    static let reuseId = "ShortVideoCardCell"

    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let avatarView = AvatarBadgeView()
    private let authorLabel = UILabel()
    private let heartIcon = UIImageView()
    private let likesLabel = UILabel()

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

        artworkView.applyContinuousCorners(Theme.Radius.card)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(avatarView)

        authorLabel.font = Theme.Font.meta()
        authorLabel.textColor = Theme.textSecondary
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(authorLabel)

        let heartCfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
        heartIcon.image = UIImage(systemName: "heart", withConfiguration: heartCfg)
        heartIcon.tintColor = Theme.textTertiary
        heartIcon.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(heartIcon)

        likesLabel.font = Theme.Font.tabularMeta(size: 11, weight: .medium)
        likesLabel.textColor = Theme.textSecondary
        likesLabel.setContentHuggingPriority(.required, for: .horizontal)
        likesLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        likesLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(likesLabel)

        let aspectConstraint = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: 4.0 / 3.0)
        aspectConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            titleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: Theme.Space.sm),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            avatarView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            avatarView.widthAnchor.constraint(equalToConstant: 16),
            avatarView.heightAnchor.constraint(equalToConstant: 16),
            avatarView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),

            authorLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 5),
            authorLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),
            authorLabel.trailingAnchor.constraint(lessThanOrEqualTo: heartIcon.leadingAnchor, constant: -6),

            heartIcon.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),
            heartIcon.trailingAnchor.constraint(equalTo: likesLabel.leadingAnchor, constant: -3),

            likesLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),
            likesLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
            }
        }
    }

    func configure(with card: MediaCard) {
        let accent = Theme.accent(for: card.source)
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            topLeftText: card.badge.isEmpty ? nil : card.badge,
            bottomRightText: card.formattedDuration.isEmpty ? nil : card.formattedDuration,
            progress: card.progressFraction,
            progressAccent: accent,
            coverURL: card.coverURL
        )
        titleLabel.text = card.title
        avatarView.configure(name: card.author, mood: card.artworkMood, fontSize: 9, avatarURL: card.authorAvatarURL)
        authorLabel.text = card.author
        likesLabel.text = card.likeCountText
        heartIcon.isHidden = card.likeCountText.isEmpty
    }
}

// MARK: - 3. DramaPosterCardCell (3:4 / 2:3 / 1:1 Poster Card)

@MainActor
final class DramaPosterCardCell: UICollectionViewCell {
    static let reuseId = "DramaPosterCardCell"

    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private var aspectConstraint: NSLayoutConstraint?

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

        artworkView.applyContinuousCorners(12)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        metaLabel.font = Theme.Font.meta()
        metaLabel.textColor = Theme.textSecondary
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        let defaultAspect = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: 4.0 / 3.0)
        defaultAspect.priority = .defaultHigh
        aspectConstraint = defaultAspect

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            defaultAspect,

            titleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
            }
        }
    }

    func configure(with card: MediaCard, aspectOverride: MediaAspect? = nil) {
        let aspect = aspectOverride ?? card.aspect
        let multiplier: CGFloat
        switch aspect {
        case .poster: multiplier = 3.0 / 2.0
        case .square: multiplier = 1.0
        case .landscape: multiplier = 9.0 / 16.0
        default: multiplier = 4.0 / 3.0
        }

        if let current = aspectConstraint, abs(current.multiplier - multiplier) > 0.01 {
            current.isActive = false
            let updated = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: multiplier)
            updated.priority = .defaultHigh
            updated.isActive = true
            aspectConstraint = updated
        }

        let accent = Theme.accent(for: card.source)
        let bottomTag: String? = {
            if !card.score.isEmpty { return "★ \(card.score)" }
            if card.totalEpisodes > 1 { return "全\(card.totalEpisodes)集" }
            if !card.badge.isEmpty { return card.badge }
            return nil
        }()

        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            bottomRightText: bottomTag,
            progress: card.progressFraction,
            progressAccent: accent,
            bookStyle: card.source == .fanqie,
            coverURL: card.coverURL
        )

        titleLabel.text = card.title

        if card.source == .hongguo {
            metaLabel.text = card.likeCountText.isEmpty ? card.publishedText : card.likeCountText
        } else if card.source == .fanqie {
            metaLabel.text = card.episode > 1 ? "读至第 \(card.episode) 章" : card.author
        } else if card.source == .ximalaya {
            metaLabel.text = "\(card.author) · \(card.viewerCountText)"
        } else {
            metaLabel.text = [card.categoryTag, card.publishedText].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }
}

// MARK: - 4. LandscapeVideoCardCell (16:9 Card for Bilibili / YouTube / History)

@MainActor
final class LandscapeVideoCardCell: UICollectionViewCell {
    static let reuseId = "LandscapeVideoCardCell"

    private let artworkView = MediaArtworkView()
    private let modeIconView = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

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

        artworkView.applyContinuousCorners(12)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        modeIconView.contentMode = .scaleAspectFit
        modeIconView.applyContinuousCorners(5)
        modeIconView.clipsToBounds = true
        modeIconView.isHidden = true
        modeIconView.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(modeIconView)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        metaLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
        metaLabel.textColor = Theme.textSecondary
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        let aspectConstraint = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: 9.0 / 16.0)
        aspectConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            modeIconView.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 8),
            modeIconView.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -8),
            modeIconView.widthAnchor.constraint(equalToConstant: 20),
            modeIconView.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: Theme.Space.sm),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            metaLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
            }
        }
    }

    func configure(with card: MediaCard, showModeBadge: Bool = false) {
        let accent = Theme.accent(for: card.source)
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            bottomRightText: card.formattedDuration.isEmpty ? nil : card.formattedDuration,
            progress: card.progressFraction,
            progressAccent: accent,
            coverURL: card.coverURL
        )

        modeIconView.isHidden = !showModeBadge
        if showModeBadge {
            modeIconView.image = UIImage(named: card.source.iconAssetName)
        }

        titleLabel.text = card.title

        let secondary = !card.viewerCountText.isEmpty ? card.viewerCountText : card.publishedText
        metaLabel.text = [card.author, secondary].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - 5. LiveRoomCardCell (16:9 Live Room Card)

@MainActor
final class LiveRoomCardCell: UICollectionViewCell {
    static let reuseId = "LiveRoomCardCell"

    private let artworkView = MediaArtworkView()
    private let livePill = MediaOverlayPill()
    private let viewerPill = MediaOverlayPill()
    private let titleLabel = UILabel()
    private let avatarView = AvatarBadgeView()
    private let streamerLabel = UILabel()
    private let qualityLabel = UILabel()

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

        artworkView.applyContinuousCorners(12)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        livePill.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(livePill)

        viewerPill.translatesAutoresizingMaskIntoConstraints = false
        artworkView.addSubview(viewerPill)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(avatarView)

        streamerLabel.font = Theme.Font.meta()
        streamerLabel.textColor = Theme.textSecondary
        streamerLabel.lineBreakMode = .byTruncatingTail
        streamerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        streamerLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(streamerLabel)

        qualityLabel.font = Theme.Font.tabularMeta(size: 11, weight: .regular)
        qualityLabel.textColor = Theme.textTertiary
        qualityLabel.setContentHuggingPriority(.required, for: .horizontal)
        qualityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        qualityLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(qualityLabel)

        let aspectConstraint = artworkView.heightAnchor.constraint(equalTo: artworkView.widthAnchor, multiplier: 9.0 / 16.0)
        aspectConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            livePill.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 8),
            livePill.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor, constant: 8),

            viewerPill.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: -8),
            viewerPill.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -8),

            titleLabel.topAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: Theme.Space.sm),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            avatarView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            avatarView.widthAnchor.constraint(equalToConstant: 16),
            avatarView.heightAnchor.constraint(equalToConstant: 16),
            avatarView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),

            streamerLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 5),
            streamerLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),
            streamerLabel.trailingAnchor.constraint(lessThanOrEqualTo: qualityLabel.leadingAnchor, constant: -6),

            qualityLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),
            qualityLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
            }
        }
    }

    func configure(with card: MediaCard) {
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            topRightText: card.categoryTag.isEmpty ? nil : card.categoryTag,
            coverURL: card.coverURL
        )
        livePill.configure(
            text: "LIVE",
            fill: Theme.positive,
            ink: .white,
            dotColor: .white
        )
        if card.viewerCountText.isEmpty {
            viewerPill.isHidden = true
        } else {
            viewerPill.isHidden = false
            viewerPill.configure(
                text: card.viewerCountText,
                symbolName: "person.2.fill",
                symbolTint: UIColor(white: 1.0, alpha: 0.85)
            )
        }
        titleLabel.text = card.title
        avatarView.configure(name: card.author, mood: card.artworkMood, fontSize: 9, avatarURL: card.authorAvatarURL)
        streamerLabel.text = card.author
        qualityLabel.text = card.publishedText
    }
}

// MARK: - 6. BookListRowCell (Editorial Fanqie Novel Row)

@MainActor
final class BookListRowCell: UICollectionViewCell {
    static let reuseId = "BookListRowCell"

    private let cardContainer = UIView()
    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let scoreBadge = PillBadgeView()
    private let categoryBadge = PillBadgeView()
    private let subtitleLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var progressFillWidth: NSLayoutConstraint?
    private let progressLabel = UILabel()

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

        artworkView.applyContinuousCorners(8)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(artworkView)

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(titleLabel)

        authorLabel.font = Theme.Font.meta()
        authorLabel.textColor = Theme.textSecondary
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let metaRow = UIStackView(arrangedSubviews: [authorLabel, scoreBadge, categoryBadge, UIView()])
        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 6
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(metaRow)

        subtitleLabel.font = Theme.Font.caption()
        subtitleLabel.textColor = Theme.textSecondary
        subtitleLabel.numberOfLines = 2
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(subtitleLabel)

        progressTrack.backgroundColor = Theme.well
        progressTrack.applyContinuousCorners(1.5)
        progressTrack.clipsToBounds = true
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressTrack)

        progressFill.backgroundColor = Theme.accent(for: .fanqie)
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        let initialWidth = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.01)
        progressFillWidth = initialWidth

        progressLabel.font = Theme.Font.tabularMeta(size: 11, weight: .medium)
        progressLabel.textColor = Theme.textTertiary
        progressLabel.setContentHuggingPriority(.required, for: .horizontal)
        progressLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(progressLabel)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 12),
            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 12),
            artworkView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -12),
            artworkView.widthAnchor.constraint(equalToConstant: 72),
            artworkView.heightAnchor.constraint(equalToConstant: 96),

            titleLabel.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 1),
            titleLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            metaRow.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            metaRow.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaRow.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: metaRow.bottomAnchor, constant: 5),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),

            progressTrack.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressTrack.centerYAnchor.constraint(equalTo: progressLabel.centerYAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: progressLabel.leadingAnchor, constant: -8),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            initialWidth,

            progressLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            progressLabel.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor, constant: -1),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: BookListRowCell, _) in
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
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            bookStyle: true,
            showBottomScrim: false,
            coverURL: card.coverURL
        )
        titleLabel.text = card.title
        authorLabel.text = card.author
        subtitleLabel.text = card.subtitle

        if card.score.isEmpty {
            scoreBadge.isHidden = true
        } else {
            scoreBadge.isHidden = false
            scoreBadge.configure(
                text: "\(card.score) 分",
                fill: accent.withAlphaComponent(0.14),
                ink: accent
            )
        }

        if card.categoryTag.isEmpty {
            categoryBadge.isHidden = true
        } else {
            categoryBadge.isHidden = false
            categoryBadge.configure(
                text: card.categoryTag,
                fill: Theme.surfaceElevated,
                ink: Theme.textSecondary
            )
        }

        let frac = card.progressFraction
        if frac > 0.01 {
            progressTrack.isHidden = false
            progressFill.backgroundColor = accent
            progressFillWidth?.isActive = false
            progressFillWidth = progressFill.widthAnchor.constraint(
                equalTo: progressTrack.widthAnchor,
                multiplier: min(max(frac, 0.05), 1.0)
            )
            progressFillWidth?.isActive = true
            progressLabel.text = "第 \(card.episode) 章 · \(Int(frac * 100))%"
        } else {
            progressTrack.isHidden = true
            progressLabel.text = card.viewerCountText.isEmpty ? "免费直读" : card.viewerCountText
        }
    }
}

// MARK: - 7. AudioRowCell (Editorial Ximalaya Audiobook / Podcast Row)

@MainActor
final class AudioRowCell: UICollectionViewCell {
    static let reuseId = "AudioRowCell"

    var onPlayTap: (() -> Void)?

    private let cardContainer = UIView()
    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let anchorLabel = UILabel()
    private let metaLabel = UILabel()
    private let playButton = UIButton(type: .system)
    private let playCircle = UIView()
    private let playIcon = UIImageView()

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

        artworkView.applyContinuousCorners(12)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(artworkView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail

        anchorLabel.font = Theme.Font.caption()
        anchorLabel.textColor = Theme.textSecondary
        anchorLabel.numberOfLines = 1
        anchorLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = Theme.Font.tabularMeta(size: 11.5, weight: .regular)
        metaLabel.textColor = Theme.textTertiary
        metaLabel.numberOfLines = 1

        let textStack = UIStackView(arrangedSubviews: [titleLabel, anchorLabel, metaLabel])
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(textStack)

        playCircle.layer.cornerRadius = 18
        playCircle.isUserInteractionEnabled = false
        playCircle.translatesAutoresizingMaskIntoConstraints = false

        playIcon.contentMode = .scaleAspectFit
        playIcon.translatesAutoresizingMaskIntoConstraints = false
        playCircle.addSubview(playIcon)

        playButton.addSubview(playCircle)
        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.accessibilityLabel = "播放节目"
        playButton.addTarget(self, action: #selector(didTapPlay), for: .touchUpInside)
        cardContainer.addSubview(playButton)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 12),
            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 12),
            artworkView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -12),
            artworkView.widthAnchor.constraint(equalToConstant: 64),
            artworkView.heightAnchor.constraint(equalToConstant: 64),

            textStack.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            textStack.centerYAnchor.constraint(equalTo: artworkView.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -8),

            playButton.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -8),
            playButton.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
            playButton.widthAnchor.constraint(equalToConstant: 44),
            playButton.heightAnchor.constraint(equalToConstant: 44),

            playCircle.centerXAnchor.constraint(equalTo: playButton.centerXAnchor),
            playCircle.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
            playCircle.widthAnchor.constraint(equalToConstant: 36),
            playCircle.heightAnchor.constraint(equalToConstant: 36),

            playIcon.centerXAnchor.constraint(equalTo: playCircle.centerXAnchor),
            playIcon.centerYAnchor.constraint(equalTo: playCircle.centerYAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: AudioRowCell, _) in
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

    func configure(with card: MediaCard, isPlaying: Bool = false, onPlayTap: (() -> Void)? = nil) {
        self.onPlayTap = onPlayTap
        let accent = Theme.accent(for: card.source)

        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            progress: card.progressFraction,
            progressAccent: accent,
            bookStyle: true,
            showBottomScrim: false,
            coverURL: card.coverURL
        )

        titleLabel.text = card.title
        anchorLabel.text = [card.author, card.categoryTag].filter { !$0.isEmpty }.joined(separator: " · ")

        let episodesPart = card.totalEpisodes > 0 ? "共 \(card.totalEpisodes) 期" : ""
        metaLabel.text = [episodesPart, card.viewerCountText].filter { !$0.isEmpty }.joined(separator: " · ")

        let symbolName = isPlaying ? "pause.fill" : "play.fill"
        let cfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        playIcon.image = UIImage(systemName: symbolName, withConfiguration: cfg)

        if isPlaying {
            playCircle.backgroundColor = accent
            playIcon.tintColor = Theme.accentOnFillInk(for: card.source)
            playButton.accessibilityLabel = "暂停播放 \(card.title)"
        } else {
            playCircle.backgroundColor = accent.withAlphaComponent(0.14)
            playIcon.tintColor = accent
            playButton.accessibilityLabel = "播放 \(card.title)"
        }
    }

    @objc private func didTapPlay() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onPlayTap?()
    }
}

// MARK: - 8. HongguoCompactRowCell (Compact Horizontal Row for Hongguo List Toggle)

@MainActor
final class HongguoCompactRowCell: UICollectionViewCell {
    static let reuseId = "HongguoCompactRowCell"

    private let cardContainer = UIView()
    private let artworkView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let categoryPill = MediaOverlayPill()
    private let scoreLabel = UILabel()
    private let episodeLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let chevronView = UIImageView()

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

        artworkView.applyContinuousCorners(8)
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(artworkView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(titleLabel)

        scoreLabel.font = Theme.Font.tabularMeta(size: 12, weight: .semibold)
        scoreLabel.textColor = Theme.accent(for: .hongguo)

        episodeLabel.font = Theme.Font.tabularMeta(size: 12, weight: .regular)
        episodeLabel.textColor = Theme.textSecondary

        let tagsRow = UIStackView(arrangedSubviews: [categoryPill, scoreLabel, episodeLabel, UIView()])
        tagsRow.axis = .horizontal
        tagsRow.alignment = .center
        tagsRow.spacing = 8
        tagsRow.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(tagsRow)

        subtitleLabel.font = Theme.Font.meta()
        subtitleLabel.textColor = Theme.textSecondary
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(subtitleLabel)

        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        chevronView.image = UIImage(systemName: "chevron.right", withConfiguration: cfg)
        chevronView.tintColor = Theme.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.addSubview(chevronView)

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkView.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 10),
            artworkView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 10),
            artworkView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -10),
            artworkView.widthAnchor.constraint(equalToConstant: 56),
            artworkView.heightAnchor.constraint(equalToConstant: 74),

            titleLabel.topAnchor.constraint(equalTo: artworkView.topAnchor, constant: 3),
            titleLabel.leadingAnchor.constraint(equalTo: artworkView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

            tagsRow.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            tagsRow.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            tagsRow.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: tagsRow.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -8),

            chevronView.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: cardContainer.centerYAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: HongguoCompactRowCell, _) in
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
        artworkView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            progress: card.progressFraction,
            progressAccent: accent,
            bookStyle: true,
            showBottomScrim: false,
            coverURL: card.coverURL
        )
        titleLabel.text = card.title

        let dotColor = card.categoryTag == "漫剧" ? HongguoDotPalette.comicIndigo : HongguoDotPalette.liveActionCoral
        categoryPill.configure(
            text: card.categoryTag.isEmpty ? "短剧" : card.categoryTag,
            fill: Theme.surfaceElevated,
            ink: Theme.textPrimary,
            dotColor: dotColor
        )

        scoreLabel.text = card.score.isEmpty ? "" : "\(card.score) 分"
        scoreLabel.isHidden = card.score.isEmpty
        episodeLabel.text = card.badge.isEmpty ? "全\(card.totalEpisodes)集" : card.badge
        subtitleLabel.text = card.subtitle.isEmpty ? card.likeCountText : card.subtitle
    }
}

// MARK: - 9. CinematicHeroCell (Full-Bleed Apple TV / Netflix Hero Carousel Item)

@MainActor
private final class HeroPlayButton: UIControl {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let iconView = UIImageView()
    private var iconCenterXConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        clipsToBounds = true

        blurView.isUserInteractionEnabled = false
        blurView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blurView)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        iconCenterXConstraint = iconView.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 1.5)

        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconCenterXConstraint,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
                self.alpha = self.isHighlighted ? 0.78 : 1.0
            }
        }
    }

    func configure(symbolName: String, accessibilityLabel: String) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        iconView.image = UIImage(systemName: symbolName, withConfiguration: cfg)
        iconCenterXConstraint.constant = (symbolName == "play.fill") ? 1.5 : 0
        self.accessibilityLabel = accessibilityLabel
    }

    func applyAppearance(isDark: Bool, traits: UITraitCollection) {
        blurView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        backgroundColor = UIColor(white: 1.0, alpha: isDark ? 0.08 : 0.12)
        layer.borderColor = UIColor(white: 1.0, alpha: 0.28).cgColor
        iconView.tintColor = .white
    }
}

@MainActor
private final class HeroGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    var gradientLayer: CAGradientLayer {
        layer as! CAGradientLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class CinematicHeroCell: UICollectionViewCell {
    static let reuseId = "CinematicHeroCell"

    var onPlay: (() -> Void)?
    var onCollect: (() -> Void)?

    private let cardFrame = UIView()

    // Full-card artwork (direct cover in landscape mode; ambient blurred backdrop in portrait/square mode)
    private let artworkView = MediaArtworkView()
    private let backdropBlurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let backdropTintView = UIView()
    private let darkVignetteView = HeroGradientView()

    // Portrait / square split spotlight layout (preserves full poster framing with zero face cropping)
    private let splitContainer = UIView()
    private let posterShadowView = UIView()
    private let posterView = MediaArtworkView()
    private var posterWidthConstraint: NSLayoutConstraint!
    private var posterHeightConstraint: NSLayoutConstraint!

    private let splitTextStack = UIStackView()
    private let splitEyebrowStack = UIStackView()
    private let splitEyebrowDot = UIView()
    private let splitEyebrowLabel = UILabel()
    private let splitTitleLabel = UILabel()
    private let splitSubtitleLabel = UILabel()
    private let splitActionRow = UIStackView()
    private let splitPlayButton = UIButton(type: .system)
    private let splitCollectButton = UIButton(type: .system)

    // Landscape cinema banner overlay (for native 16:9 Bilibili / YouTube / Live covers)
    private let landscapeOverlay = UIView()
    private let textBlockStack = UIStackView()
    private let eyebrowStack = UIStackView()
    private let eyebrowDot = UIView()
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let playButton = HeroPlayButton()

    // Shared slim carousel indicator dots
    private let dotsStack = UIStackView()
    private var dotViews: [UIView] = []
    private var dotWidthConstraints: [NSLayoutConstraint] = []

    private var currentCard: MediaCard?
    private var currentSource: ModeID = .hongguo
    private var currentCollected: Bool = false
    private var currentPageIndex: Int = 0
    private var currentPageCount: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onPlay = nil
        onCollect = nil
        currentCard = nil
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardFrame.applyContinuousCorners(18)
        cardFrame.clipsToBounds = true
        cardFrame.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 2.0)
        cardFrame.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardFrame)

        artworkView.applyContinuousCorners(0)
        artworkView.clipsToBounds = true
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(artworkView)

        backdropBlurView.isUserInteractionEnabled = false
        backdropBlurView.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(backdropBlurView)

        backdropTintView.isUserInteractionEnabled = false
        backdropTintView.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(backdropTintView)

        darkVignetteView.gradientLayer.colors = [
            UIColor.black.withAlphaComponent(0.0).cgColor,
            UIColor.black.withAlphaComponent(0.08).cgColor,
            UIColor.black.withAlphaComponent(0.42).cgColor,
            UIColor.black.withAlphaComponent(0.78).cgColor,
        ]
        darkVignetteView.gradientLayer.locations = [0.0, 0.42, 0.72, 1.0]
        darkVignetteView.isUserInteractionEnabled = false
        darkVignetteView.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(darkVignetteView)

        setupSplitSpotlight()
        setupLandscapeOverlay()

        dotsStack.axis = .horizontal
        dotsStack.alignment = .center
        dotsStack.spacing = 5
        dotsStack.isUserInteractionEnabled = false
        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(dotsStack)

        NSLayoutConstraint.activate([
            cardFrame.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            cardFrame.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Theme.Space.lg),
            cardFrame.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Theme.Space.lg),
            cardFrame.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),

            artworkView.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            backdropBlurView.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            backdropBlurView.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            backdropBlurView.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            backdropBlurView.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            backdropTintView.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            backdropTintView.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            backdropTintView.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            backdropTintView.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            darkVignetteView.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            darkVignetteView.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            darkVignetteView.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            darkVignetteView.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            dotsStack.heightAnchor.constraint(equalToConstant: 4),
            dotsStack.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor, constant: -16),
            dotsStack.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor, constant: -12),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: CinematicHeroCell, _) in
            self.updateTraitDependentColors()
        }
        updateTraitDependentColors()
    }

    private func setupSplitSpotlight() {
        splitContainer.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(splitContainer)

        posterShadowView.layer.shadowColor = UIColor.black.cgColor
        posterShadowView.layer.shadowOpacity = 0.34
        posterShadowView.layer.shadowRadius = 12
        posterShadowView.layer.shadowOffset = CGSize(width: 0, height: 6)
        posterShadowView.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(posterShadowView)

        posterView.applyContinuousCorners(11)
        posterView.clipsToBounds = true
        posterView.layer.borderWidth = 1.0 / max(traitCollection.displayScale, 2.0)
        posterView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        posterView.translatesAutoresizingMaskIntoConstraints = false
        posterShadowView.addSubview(posterView)

        splitEyebrowDot.layer.cornerRadius = 2.5
        splitEyebrowDot.isHidden = true
        splitEyebrowDot.translatesAutoresizingMaskIntoConstraints = false

        splitEyebrowLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        splitEyebrowLabel.textColor = UIColor(white: 1.0, alpha: 0.78)
        splitEyebrowLabel.numberOfLines = 1
        splitEyebrowLabel.lineBreakMode = .byTruncatingTail

        splitEyebrowStack.axis = .horizontal
        splitEyebrowStack.alignment = .center
        splitEyebrowStack.spacing = 5
        splitEyebrowStack.addArrangedSubview(splitEyebrowDot)
        splitEyebrowStack.addArrangedSubview(splitEyebrowLabel)

        splitTitleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        splitTitleLabel.textColor = .white
        splitTitleLabel.numberOfLines = 2
        splitTitleLabel.lineBreakMode = .byTruncatingTail

        splitSubtitleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        splitSubtitleLabel.textColor = UIColor(white: 1.0, alpha: 0.72)
        splitSubtitleLabel.numberOfLines = 2
        splitSubtitleLabel.lineBreakMode = .byTruncatingTail

        var playCfg = UIButton.Configuration.filled()
        playCfg.baseBackgroundColor = .white
        playCfg.baseForegroundColor = UIColor(hex: 0x111216)
        playCfg.cornerStyle = .capsule
        playCfg.imagePadding = 5
        playCfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 15)
        splitPlayButton.configuration = playCfg
        splitPlayButton.addTarget(self, action: #selector(didTapPlay), for: .touchUpInside)
        splitPlayButton.translatesAutoresizingMaskIntoConstraints = false

        var collectCfg = UIButton.Configuration.filled()
        collectCfg.baseBackgroundColor = UIColor(white: 1.0, alpha: 0.16)
        collectCfg.baseForegroundColor = .white
        collectCfg.cornerStyle = .capsule
        collectCfg.contentInsets = .zero
        splitCollectButton.configuration = collectCfg
        splitCollectButton.addTarget(self, action: #selector(didTapCollect), for: .touchUpInside)
        splitCollectButton.translatesAutoresizingMaskIntoConstraints = false

        splitActionRow.axis = .horizontal
        splitActionRow.alignment = .center
        splitActionRow.spacing = 8
        splitActionRow.addArrangedSubview(splitPlayButton)
        splitActionRow.addArrangedSubview(splitCollectButton)

        splitTextStack.axis = .vertical
        splitTextStack.alignment = .leading
        splitTextStack.spacing = 5
        splitTextStack.addArrangedSubview(splitEyebrowStack)
        splitTextStack.addArrangedSubview(splitTitleLabel)
        splitTextStack.addArrangedSubview(splitSubtitleLabel)
        splitTextStack.addArrangedSubview(splitActionRow)
        splitTextStack.setCustomSpacing(10, after: splitSubtitleLabel)
        splitTextStack.translatesAutoresizingMaskIntoConstraints = false
        splitContainer.addSubview(splitTextStack)

        posterWidthConstraint = posterShadowView.widthAnchor.constraint(equalToConstant: 112)
        posterHeightConstraint = posterShadowView.heightAnchor.constraint(equalToConstant: 154)

        NSLayoutConstraint.activate([
            splitContainer.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            splitContainer.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            splitContainer.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            splitContainer.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            posterShadowView.leadingAnchor.constraint(equalTo: splitContainer.leadingAnchor, constant: 16),
            posterShadowView.centerYAnchor.constraint(equalTo: splitContainer.centerYAnchor),
            posterWidthConstraint,
            posterHeightConstraint,

            posterView.topAnchor.constraint(equalTo: posterShadowView.topAnchor),
            posterView.leadingAnchor.constraint(equalTo: posterShadowView.leadingAnchor),
            posterView.trailingAnchor.constraint(equalTo: posterShadowView.trailingAnchor),
            posterView.bottomAnchor.constraint(equalTo: posterShadowView.bottomAnchor),

            splitEyebrowDot.widthAnchor.constraint(equalToConstant: 5),
            splitEyebrowDot.heightAnchor.constraint(equalToConstant: 5),

            splitPlayButton.heightAnchor.constraint(equalToConstant: 32),
            splitCollectButton.widthAnchor.constraint(equalToConstant: 32),
            splitCollectButton.heightAnchor.constraint(equalToConstant: 32),

            splitTextStack.leadingAnchor.constraint(equalTo: posterShadowView.trailingAnchor, constant: 15),
            splitTextStack.trailingAnchor.constraint(equalTo: splitContainer.trailingAnchor, constant: -16),
            splitTextStack.centerYAnchor.constraint(equalTo: splitContainer.centerYAnchor, constant: -4),
        ])
    }

    private func setupLandscapeOverlay() {
        landscapeOverlay.translatesAutoresizingMaskIntoConstraints = false
        cardFrame.addSubview(landscapeOverlay)

        eyebrowDot.layer.cornerRadius = 2.5
        eyebrowDot.isHidden = true
        eyebrowDot.translatesAutoresizingMaskIntoConstraints = false

        eyebrowLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        eyebrowLabel.textColor = UIColor(white: 1.0, alpha: 0.80)
        eyebrowLabel.numberOfLines = 1
        eyebrowLabel.lineBreakMode = .byTruncatingTail
        eyebrowLabel.layer.shadowColor = UIColor.black.cgColor
        eyebrowLabel.layer.shadowOpacity = 0.34
        eyebrowLabel.layer.shadowRadius = 3
        eyebrowLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        eyebrowLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        eyebrowStack.axis = .horizontal
        eyebrowStack.alignment = .center
        eyebrowStack.spacing = 5
        eyebrowStack.addArrangedSubview(eyebrowDot)
        eyebrowStack.addArrangedSubview(eyebrowLabel)

        titleLabel.font = .systemFont(ofSize: 18.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .left
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.38
        titleLabel.layer.shadowRadius = 4
        titleLabel.layer.shadowOffset = CGSize(width: 0, height: 1)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textBlockStack.axis = .vertical
        textBlockStack.alignment = .leading
        textBlockStack.spacing = 4
        textBlockStack.isUserInteractionEnabled = false
        textBlockStack.addArrangedSubview(eyebrowStack)
        textBlockStack.addArrangedSubview(titleLabel)
        textBlockStack.translatesAutoresizingMaskIntoConstraints = false
        landscapeOverlay.addSubview(textBlockStack)

        playButton.translatesAutoresizingMaskIntoConstraints = false
        playButton.addTarget(self, action: #selector(didTapPlay), for: .touchUpInside)
        landscapeOverlay.addSubview(playButton)

        NSLayoutConstraint.activate([
            landscapeOverlay.topAnchor.constraint(equalTo: cardFrame.topAnchor),
            landscapeOverlay.leadingAnchor.constraint(equalTo: cardFrame.leadingAnchor),
            landscapeOverlay.trailingAnchor.constraint(equalTo: cardFrame.trailingAnchor),
            landscapeOverlay.bottomAnchor.constraint(equalTo: cardFrame.bottomAnchor),

            eyebrowDot.widthAnchor.constraint(equalToConstant: 5),
            eyebrowDot.heightAnchor.constraint(equalToConstant: 5),

            textBlockStack.leadingAnchor.constraint(equalTo: landscapeOverlay.leadingAnchor, constant: 16),
            textBlockStack.trailingAnchor.constraint(lessThanOrEqualTo: playButton.leadingAnchor, constant: -14),
            textBlockStack.bottomAnchor.constraint(equalTo: landscapeOverlay.bottomAnchor, constant: -18),

            playButton.widthAnchor.constraint(equalToConstant: 42),
            playButton.heightAnchor.constraint(equalToConstant: 42),
            playButton.trailingAnchor.constraint(equalTo: landscapeOverlay.trailingAnchor, constant: -16),
            playButton.bottomAnchor.constraint(equalTo: landscapeOverlay.bottomAnchor, constant: -28),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.cardFrame.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
            }
        }
    }

    func configure(
        with card: MediaCard,
        isCollected: Bool,
        pageIndex: Int,
        pageCount: Int,
        onPlay: (() -> Void)?,
        onCollect: (() -> Void)?
    ) {
        self.onPlay = onPlay
        self.onCollect = onCollect
        self.currentCard = card
        self.currentSource = card.source
        self.currentCollected = isCollected
        self.currentPageIndex = pageIndex
        self.currentPageCount = pageCount

        let usesSplitLayout = card.aspect != .landscape
        splitContainer.isHidden = !usesSplitLayout
        backdropBlurView.isHidden = !usesSplitLayout
        backdropTintView.isHidden = !usesSplitLayout
        landscapeOverlay.isHidden = usesSplitLayout
        darkVignetteView.isHidden = usesSplitLayout

        artworkView.configure(
            mood: card.artworkMood,
            monogram: "",
            showBottomScrim: false,
            coverURL: card.coverURL
        )

        if usesSplitLayout {
            if card.aspect == .square {
                posterWidthConstraint.constant = 132
                posterHeightConstraint.constant = 132
            } else {
                posterWidthConstraint.constant = 112
                posterHeightConstraint.constant = 154
            }
            posterView.configure(
                mood: card.artworkMood,
                monogram: card.artworkMonogram,
                showBottomScrim: false,
                coverURL: card.coverURL
            )
            splitTitleLabel.text = card.title
            let detailLine = splitSubtitleText(for: card)
            splitSubtitleLabel.text = detailLine
            splitSubtitleLabel.isHidden = detailLine.isEmpty
            splitTextStack.setCustomSpacing(detailLine.isEmpty ? 12 : 10, after: detailLine.isEmpty ? splitTitleLabel : splitSubtitleLabel)
        } else {
            titleLabel.text = card.title
        }

        configurePlayButton(for: card)
        updateCollected(isCollected, source: card.source)
        configurePageDots(index: pageIndex, count: pageCount)
        updateTraitDependentColors()
    }

    private func splitSubtitleText(for card: MediaCard) -> String {
        if !card.subtitle.isEmpty { return card.subtitle }
        var parts: [String] = []
        if !card.author.isEmpty { parts.append(card.author) }
        // Hongguo already shows episode count in the eyebrow; avoid repeating it directly below the title.
        if card.totalEpisodes > 1 && card.source != .hongguo {
            let unit = card.source == .fanqie ? "章" : (card.source == .ximalaya ? "期" : "集")
            parts.append("全 \(card.totalEpisodes) \(unit)")
        }
        return parts.joined(separator: " · ")
    }

    func updateCollected(_ collected: Bool, source: ModeID) {
        currentCollected = collected
        currentSource = source
        let symbol = collected ? "bookmark.fill" : "bookmark"
        var cfg = splitCollectButton.configuration
        cfg?.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        cfg?.baseForegroundColor = collected ? Theme.accent(for: source) : .white
        splitCollectButton.configuration = cfg
        splitCollectButton.accessibilityLabel = collected ? "已收藏" : "加入收藏"
    }

    private func configurePlayButton(for card: MediaCard) {
        let symbolName: String
        let actionLabel: String

        switch card.source {
        case .fanqie:
            symbolName = "book.fill"
            actionLabel = card.episode > 1 ? "续读" : "开始阅读"
        case .ximalaya:
            symbolName = "headphones"
            actionLabel = card.episode > 1 ? "续听" : "立即收听"
        case .live:
            symbolName = "play.fill"
            actionLabel = "进入直播"
        default:
            symbolName = "play.fill"
            actionLabel = card.progressSec > 0 ? "继续播放" : "立即播放"
        }

        playButton.configure(symbolName: symbolName, accessibilityLabel: "\(actionLabel) \(card.title)")

        var cfg = splitPlayButton.configuration
        cfg?.image = UIImage(systemName: symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold))
        cfg?.attributedTitle = AttributedString(
            actionLabel,
            attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 12.5, weight: .semibold)])
        )
        splitPlayButton.configuration = cfg
    }

    private func configureEyebrow(for card: MediaCard) {
        let baseColor = UIColor(white: 1.0, alpha: 0.82)
        let sepColor = UIColor(white: 1.0, alpha: 0.56)
        let starColor = HongguoDotPalette.scoreGold.withAlphaComponent(0.95)

        if card.isLive {
            let parts = ["LIVE", card.categoryTag, card.viewerCountText].filter { !$0.isEmpty }
            let attr = NSAttributedString(
                string: parts.joined(separator: " · "),
                attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: baseColor,
                ]
            )
            eyebrowStack.isHidden = false
            eyebrowDot.isHidden = false
            eyebrowDot.backgroundColor = Theme.positive
            eyebrowLabel.attributedText = attr
            splitEyebrowStack.isHidden = false
            splitEyebrowDot.isHidden = false
            splitEyebrowDot.backgroundColor = Theme.positive
            splitEyebrowLabel.attributedText = attr
            return
        }

        eyebrowDot.isHidden = true
        splitEyebrowDot.isHidden = true
        var prefixParts: [String] = []
        switch card.source {
        case .bili, .youtube:
            if !card.badge.isEmpty { prefixParts.append(card.badge) }
            if !card.author.isEmpty { prefixParts.append(card.author) }
            else { prefixParts.append(card.source.label) }
        case .hongguo, .renren, .tvbox, .dongpian, .fanqie, .ximalaya:
            if !card.categoryTag.isEmpty {
                prefixParts.append(card.categoryTag)
            } else if !card.badge.isEmpty {
                prefixParts.append(card.badge)
            } else {
                prefixParts.append(card.source.label)
            }
            if card.score.isEmpty, !card.badge.isEmpty, prefixParts.first != card.badge {
                prefixParts.append(card.badge)
            } else if card.totalEpisodes > 1 && card.source == .hongguo && !card.subtitle.contains("集") {
                prefixParts.append("全 \(card.totalEpisodes) 集")
            }
        default:
            if !card.categoryTag.isEmpty { prefixParts.append(card.categoryTag) }
            if !card.badge.isEmpty { prefixParts.append(card.badge) }
            if prefixParts.isEmpty { prefixParts.append(card.source.label) }
        }

        let baseText = prefixParts.joined(separator: " · ")
        let attributed = NSMutableAttributedString(
            string: baseText,
            attributes: [
                .font: UIFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: baseColor,
            ]
        )

        if !card.score.isEmpty {
            let separator = baseText.isEmpty ? "" : " · "
            attributed.append(NSAttributedString(
                string: separator,
                attributes: [
                    .font: UIFont.systemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: sepColor,
                ]
            ))
            attributed.append(NSAttributedString(
                string: "★ ",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold),
                    .foregroundColor: starColor,
                ]
            ))
            attributed.append(NSAttributedString(
                string: card.score,
                attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                    .foregroundColor: baseColor,
                ]
            ))
        }

        eyebrowLabel.attributedText = attributed
        eyebrowStack.isHidden = attributed.length == 0
        splitEyebrowLabel.attributedText = attributed
        splitEyebrowStack.isHidden = attributed.length == 0
    }

    private func configurePageDots(index: Int, count: Int) {
        let clampedCount = max(0, count)
        dotsStack.isHidden = clampedCount <= 1

        if dotViews.count != clampedCount {
            dotViews.forEach {
                dotsStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }
            dotViews.removeAll()
            dotWidthConstraints.removeAll()

            for _ in 0..<clampedCount {
                let dot = UIView()
                dot.layer.cornerRadius = 1.75
                dot.layer.cornerCurve = .continuous
                dot.translatesAutoresizingMaskIntoConstraints = false
                let widthConstraint = dot.widthAnchor.constraint(equalToConstant: 3.5)
                NSLayoutConstraint.activate([
                    widthConstraint,
                    dot.heightAnchor.constraint(equalToConstant: 3.5),
                ])
                dotViews.append(dot)
                dotWidthConstraints.append(widthConstraint)
                dotsStack.addArrangedSubview(dot)
            }
        }

        for i in 0..<clampedCount {
            dotWidthConstraints[i].constant = (i == index) ? 14 : 3.5
        }
        updateDotColors()
    }

    private func updateTraitDependentColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        cardFrame.layer.borderColor = (isDark ? UIColor(white: 1.0, alpha: 0.10) : UIColor(white: 0.0, alpha: 0.08)).cgColor
        backdropTintView.backgroundColor = isDark
            ? UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.44)
            : UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 0.48)

        if let currentCard {
            configureEyebrow(for: currentCard)
        }
        playButton.applyAppearance(isDark: isDark, traits: traitCollection)
        updateDotColors()
    }

    private func updateDotColors() {
        let activeColor = UIColor(white: 1.0, alpha: 0.92)
        let inactiveColor = UIColor(white: 1.0, alpha: 0.34)

        for (idx, dot) in dotViews.enumerated() {
            dot.backgroundColor = (idx == currentPageIndex) ? activeColor : inactiveColor
        }
    }

    @objc private func didTapPlay() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onPlay?()
    }

    @objc private func didTapCollect() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onCollect?()
    }
}

// MARK: - 10. RankedPosterCardCell (Netflix Top 10 / Apple TV Top Charts Composite Card)

@MainActor
final class RankedPosterCardCell: UICollectionViewCell {
    static let reuseId = "RankedPosterCardCell"

    private let rankLabel = UILabel()
    private let posterView = MediaArtworkView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

    private var currentRank: Int = 1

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

        rankLabel.textAlignment = .right
        rankLabel.adjustsFontSizeToFitWidth = true
        rankLabel.minimumScaleFactor = 0.62
        rankLabel.lineBreakMode = .byClipping
        rankLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rankLabel)

        posterView.applyContinuousCorners(12)
        posterView.clipsToBounds = true
        posterView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(posterView)

        titleLabel.font = Theme.Font.cardTitleCompact()
        titleLabel.textColor = Theme.textPrimary
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)

        metaLabel.font = Theme.Font.meta()
        metaLabel.textColor = Theme.textSecondary
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(metaLabel)

        let aspectConstraint = posterView.heightAnchor.constraint(equalTo: posterView.widthAnchor, multiplier: 4.0 / 3.0)
        aspectConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            posterView.topAnchor.constraint(equalTo: contentView.topAnchor),
            posterView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 34),
            posterView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            rankLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rankLabel.trailingAnchor.constraint(equalTo: posterView.leadingAnchor, constant: 5),
            rankLabel.bottomAnchor.constraint(equalTo: posterView.bottomAnchor, constant: 7),

            titleLabel.topAnchor.constraint(equalTo: posterView.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: posterView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: posterView.trailingAnchor, constant: -2),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: posterView.leadingAnchor, constant: 2),
            metaLabel.trailingAnchor.constraint(equalTo: posterView.trailingAnchor, constant: -2),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -2),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: RankedPosterCardCell, _) in
            self.applyRankTypography()
        }
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.975, y: 0.975) : .identity
            }
        }
    }

    func configure(with card: MediaCard, rank: Int) {
        currentRank = max(1, rank)
        applyRankTypography()

        let accent = Theme.accent(for: card.source)
        posterView.configure(
            mood: card.artworkMood,
            monogram: card.artworkMonogram,
            progress: card.progressFraction,
            progressAccent: accent,
            bookStyle: card.source == .fanqie,
            showBottomScrim: card.progressFraction > 0.01,
            coverURL: card.coverURL
        )

        titleLabel.text = card.title

        switch card.source {
        case .hongguo:
            metaLabel.text = card.likeCountText.isEmpty ? card.categoryTag : card.likeCountText
        case .fanqie:
            metaLabel.text = card.viewerCountText.isEmpty ? card.author : card.viewerCountText
        case .bili, .youtube:
            metaLabel.text = card.viewerCountText.isEmpty ? card.author : card.viewerCountText
        default:
            metaLabel.text = [card.categoryTag, card.publishedText].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private func applyRankTypography() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let baseInk = Theme.textPrimary.resolvedColor(with: traitCollection)
        let fillColor = isDark ? UIColor(white: 1.0, alpha: 0.10) : baseInk.withAlphaComponent(0.08)
        let strokeColor = isDark ? UIColor(white: 1.0, alpha: 0.44) : baseInk.withAlphaComponent(0.34)

        rankLabel.attributedText = NSAttributedString(
            string: "\(currentRank)",
            attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 58, weight: .heavy),
                .foregroundColor: fillColor,
                .strokeColor: strokeColor,
                .strokeWidth: -2.0,
            ]
        )
    }
}
