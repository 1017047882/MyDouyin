import UIKit

/// Typed navigation actions shared across every feature screen.
@MainActor
protocol AppRouting: AnyObject {
    func presentModeDeck(from presenter: UIViewController)
    /// A tap on a card: playable cards start playing, see `MediaCard.destination`.
    func openCard(_ card: MediaCard, playlist: [MediaCard], from presenter: UIViewController)
    /// Starts `card` in its player at `episodeIndex` (nil: where it was left off). `playlist` is the
    /// short feed around it; a loaded `detail` saves the drama player a fetch.
    func play(_ card: MediaCard, episodeIndex: Int?, playlist: [MediaCard], detail: MediaDetailData?, from presenter: UIViewController)
    func openDetail(for card: MediaCard, from presenter: UIViewController)
    func openCreator(authorId: String, name: String, source: ModeID, from presenter: UIViewController)
    func openShortFeed(items: [MediaCard], startIndex: Int, from presenter: UIViewController)
    /// `episodeIndex` nil starts at the episode the series was left off at.
    func openDramaBinge(card: MediaCard, episodeIndex: Int?, from presenter: UIViewController)
    func openDramaBinge(card: MediaCard, detail: MediaDetailData, episodeIndex: Int, from presenter: UIViewController)
    /// `episodeIndex` nil fetches the detail first and starts at its resume episode.
    func openLongPlayer(card: MediaCard, episodeIndex: Int?, multiLive: Bool, from presenter: UIViewController)
    func openNovelReader(book: MediaCard, chapterIndex: Int, from presenter: UIViewController)
    func openAudioPlayer(from presenter: UIViewController)
    /// Plays a finished download with no network: audio in the audio player, else the long player.
    func openOfflineDownload(_ item: CoreDownloadItem, from presenter: UIViewController)
    func openComments(for card: MediaCard, episode: EpisodeItem?, defaultToEpisode: Bool, from presenter: UIViewController)
    func openCompanion(from presenter: UIViewController)
    /// The accounts & proxy page; with a mode, its login methods open right away.
    func openAccounts(highlighting mode: ModeID?, from presenter: UIViewController)
    func switchToSearchTab()
    func switchToTab(_ tab: AppTab)
}

extension AppRouting {
    func openComments(for card: MediaCard, from presenter: UIViewController) {
        openComments(for: card, episode: nil, defaultToEpisode: false, from: presenter)
    }
}

@MainActor
final class AppRouter: AppRouting {
    let store: AppStore
    weak var shell: MainShellController?

    init(store: AppStore) {
        self.store = store
    }

    func presentModeDeck(from presenter: UIViewController) {
        let vc = ModeDeckSheetController(store: store, router: self)
        if let sheet = vc.sheetPresentationController {
            let deckDetent = UISheetPresentationController.Detent.custom(identifier: .init("modeDeck")) { context in
                min(context.maximumDetentValue * 0.78, 620)
            }
            sheet.detents = [deckDetent, .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Radius.sheet
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        presenter.present(vc, animated: true)
    }

    func openCard(_ card: MediaCard, playlist: [MediaCard] = [], from presenter: UIViewController) {
        switch card.destination {
        case .player:
            play(card, episodeIndex: card.startEpisodeIndex, playlist: playlist, detail: nil, from: presenter)
        case .creator:
            openCreator(authorId: card.creatorId, name: card.author, source: card.source, from: presenter)
        case .post:
            openDetail(for: card, from: presenter)
        case .upcoming:
            ToastPresenter.show("「\(card.title)」还未上线", in: presenter)
        }
    }

    func play(_ card: MediaCard, episodeIndex: Int?, playlist: [MediaCard], detail: MediaDetailData?, from presenter: UIViewController) {
        store.recordHistory(card)
        switch card.player {
        case .shortFeed:
            let items = playlist.contains(card) ? playlist : [card]
            openShortFeed(items: items, startIndex: items.firstIndex(of: card) ?? 0, from: presenter)
        case .dramaBinge:
            if let detail, !(detail.routes.first?.episodes.isEmpty ?? true) {
                openDramaBinge(card: card, detail: detail, episodeIndex: episodeIndex ?? detail.resumeEpisodeIndex, from: presenter)
            } else {
                openDramaBinge(card: card, episodeIndex: episodeIndex, from: presenter)
            }
        case .longPlayer:
            openLongPlayer(card: card, episodeIndex: episodeIndex, multiLive: false, from: presenter)
        case .reader:
            // Chapter 0 opens where the book was left off.
            openNovelReader(book: card, chapterIndex: episodeIndex ?? 0, from: presenter)
        case .audio:
            store.startAudio(from: card, episodeIndex: episodeIndex)
            openAudioPlayer(from: presenter)
        }
    }

    func openDetail(for card: MediaCard, from presenter: UIViewController) {
        let vc = MediaDetailViewController(card: card, store: store, router: self)
        vc.hidesBottomBarWhenPushed = true
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            presenter.present(nav, animated: true)
        }
    }

    func openCreator(authorId: String, name: String, source: ModeID, from presenter: UIViewController) {
        let vc = CreatorProfileViewController(authorId: authorId, initialName: name, source: source, store: store, router: self)
        vc.hidesBottomBarWhenPushed = true
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            presenter.present(nav, animated: true)
        }
    }

    func openShortFeed(items: [MediaCard], startIndex: Int, from presenter: UIViewController) {
        let vc = ShortFeedViewController(
            items: items,
            startIndex: startIndex,
            kind: .shortVideo,
            embedded: false,
            store: store,
            router: self
        )
        vc.modalPresentationStyle = .overFullScreen
        vc.modalTransitionStyle = .coverVertical
        presenter.present(vc, animated: true)
    }

    /// Loads the series' episodes first; a detail screen that has them calls the `detail:` variant.
    func openDramaBinge(card: MediaCard, episodeIndex: Int?, from presenter: UIViewController) {
        Task { [weak self, weak presenter] in
            do {
                let detail = try await self?.store.media().detail(for: card)
                guard let self, let presenter, let detail else { return }
                self.openDramaBinge(card: card, detail: detail, episodeIndex: episodeIndex ?? detail.resumeEpisodeIndex, from: presenter)
            } catch {
                guard let presenter else { return }
                ToastPresenter.show("打不开「\(card.title)」：\(error.localizedDescription)", in: presenter)
            }
        }
    }

    func openDramaBinge(card: MediaCard, detail: MediaDetailData, episodeIndex: Int, from presenter: UIViewController) {
        let vc = ShortFeedViewController(
            items: [card],
            startIndex: episodeIndex,
            kind: .dramaBinge(card: card, detail: detail, startEpisode: episodeIndex),
            embedded: false,
            store: store,
            router: self
        )
        vc.modalPresentationStyle = .overFullScreen
        vc.modalTransitionStyle = .coverVertical
        presenter.present(vc, animated: true)
    }

    func openLongPlayer(card: MediaCard, episodeIndex: Int?, multiLive: Bool = false, from presenter: UIViewController) {
        let vc = LongPlayerViewController(card: card, episodeIndex: episodeIndex, multiLive: multiLive, store: store, router: self)
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .crossDissolve
        presenter.present(vc, animated: true)
    }

    func openNovelReader(book: MediaCard, chapterIndex: Int = 0, from presenter: UIViewController) {
        let vc = NovelReaderViewController(book: book, chapterIndex: chapterIndex, store: store)
        vc.modalPresentationStyle = .fullScreen
        presenter.present(vc, animated: true)
    }

    func openAudioPlayer(from presenter: UIViewController) {
        let vc = AudioPlayerViewController(store: store)
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 24
        }
        presenter.present(vc, animated: true)
    }

    func openOfflineDownload(_ item: CoreDownloadItem, from presenter: UIViewController) {
        guard let repository = store.coreRepository else { return }
        if item.isAudio {
            let vc = AudioPlayerViewController(store: store, offlineDownload: item)
            if let sheet = vc.sheetPresentationController {
                sheet.detents = [.large()]
                sheet.prefersGrabberVisible = true
                sheet.preferredCornerRadius = 24
            }
            presenter.present(vc, animated: true)
            return
        }
        let vc = LongPlayerViewController(
            card: repository.offlineCard(item), episodeIndex: item.episodeIndex, multiLive: false,
            store: store, router: self, offlineDownload: item
        )
        vc.modalPresentationStyle = .fullScreen
        vc.modalTransitionStyle = .crossDissolve
        presenter.present(vc, animated: true)
    }

    func openComments(
        for card: MediaCard,
        episode: EpisodeItem? = nil,
        defaultToEpisode: Bool = false,
        from presenter: UIViewController
    ) {
        let vc = CommentsSheetController(
            card: card,
            store: store,
            episode: episode,
            defaultToEpisode: defaultToEpisode
        )
        if let sheet = vc.sheetPresentationController {
            let douyinDetent = UISheetPresentationController.Detent.custom(identifier: .init("commentsSheet")) { context in
                context.maximumDetentValue * 0.70
            }
            sheet.detents = [douyinDetent, .large()]
            sheet.selectedDetentIdentifier = douyinDetent.identifier
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = 16
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
        }
        presenter.present(vc, animated: true)
    }

    func openCompanion(from presenter: UIViewController) {
        let vc = CompanionViewController(store: store)
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            presenter.present(nav, animated: true)
        }
    }

    func openAccounts(highlighting mode: ModeID?, from presenter: UIViewController) {
        let vc = AccountAndProxyViewController(store: store, loginMode: mode)
        vc.hidesBottomBarWhenPushed = true
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            presenter.present(UINavigationController(rootViewController: vc), animated: true)
        }
    }

    func switchToSearchTab() {
        shell?.selectTab(.search)
    }

    func switchToTab(_ tab: AppTab) {
        shell?.selectTab(tab)
    }
}
