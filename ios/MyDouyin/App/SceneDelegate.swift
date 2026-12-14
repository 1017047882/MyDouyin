import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?
    private var router: AppRouter?
    private var settingsObserver: NSObjectProtocol?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        AppPlatformChrome.configureWindowScene(windowScene)

        let store = AppStore.shared
        let router = AppRouter(store: store)
        self.router = router

        let shell = MainShellController(store: store, router: router)
        router.shell = shell

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = shell
        window.tintColor = Theme.accent(for: store.activeMode)
        window.overrideUserInterfaceStyle = store.settings.appearance.interfaceStyle
        window.makeKeyAndVisible()
        self.window = window

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .myDouyinSettingsDidChange,
            object: store,
            queue: .main
        ) { [weak window] _ in
            Task { @MainActor in
                window?.overrideUserInterfaceStyle = store.settings.appearance.interfaceStyle
            }
        }

        NotificationCenter.default.addObserver(
            forName: .myDouyinModeDidChange,
            object: store,
            queue: .main
        ) { [weak window] _ in
            Task { @MainActor in
                window?.tintColor = Theme.accent(for: store.activeMode)
            }
        }

        applyLaunchArgumentsIfPresent(store: store, router: router, shell: shell, window: window)
    }

    /// Supports deterministic preview / screenshot launches (`-appearance light|dark -screen <name>`).
    private func applyLaunchArgumentsIfPresent(
        store: AppStore,
        router: AppRouter,
        shell: MainShellController,
        window: UIWindow
    ) {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "-appearance"), idx + 1 < args.count {
            switch args[idx + 1].lowercased() {
            case "light":
                store.settings.appearance = .light
                window.overrideUserInterfaceStyle = .light
            case "dark":
                store.settings.appearance = .dark
                window.overrideUserInterfaceStyle = .dark
            default:
                break
            }
        }

        guard let screenIdx = args.firstIndex(of: "-screen"), screenIdx + 1 < args.count else { return }
        let target = args[screenIdx + 1].lowercased()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            let activeVC = shell.activeNavigationController.topViewController ?? shell
            switch target {
            case "browse", "douyin":
                store.selectMode(.douyin)
                store.selectChannel("recommend", for: .douyin)
                shell.selectTab(.discover)
            case "douyinpicks":
                store.selectMode(.douyin)
                store.selectChannel("picks", for: .douyin)
                shell.selectTab(.discover)
            case "hongguo":
                store.selectMode(.hongguo)
                store.selectChannel("recommend", for: .hongguo)
                shell.selectTab(.discover)
            case "hongguogrid":
                store.selectMode(.hongguo)
                store.selectChannel("theater", for: .hongguo)
                shell.selectTab(.discover)
            case "dramabinge":
                store.selectMode(.hongguo)
                if let card = store.repository.feed(mode: .hongguo, channelId: "recommend", filterChip: nil).gridItems.first {
                    router.openDramaBinge(card: card, episodeIndex: 11, from: shell)
                }
            case "bili":
                store.selectMode(.bili)
                shell.selectTab(.discover)
            case "live":
                store.selectMode(.live)
                shell.selectTab(.discover)
            case "fanqie":
                store.selectMode(.fanqie)
                shell.selectTab(.discover)
            case "ximalaya":
                store.selectMode(.ximalaya)
                if let track = store.repository.feed(mode: .ximalaya, channelId: "featured", filterChip: nil).gridItems.first {
                    store.startAudio(from: track)
                }
                shell.selectTab(.discover)
            case "modedeck":
                store.selectMode(.douyin)
                router.presentModeDeck(from: shell)
            case "search":
                shell.selectTab(.search)
            case "library":
                shell.selectTab(.library)
            case "settings":
                shell.selectTab(.settings)
            case "companion":
                shell.selectTab(.settings)
                router.openCompanion(from: shell.activeNavigationController.topViewController ?? shell)
            case "detail":
                store.selectMode(.hongguo)
                if let card = store.repository.feed(mode: .hongguo, channelId: "orbit", filterChip: nil).gridItems.first {
                    router.openDetail(for: card, from: activeVC)
                }
            case "creator":
                router.openCreator(authorId: "u-yolo", name: "与我同行Yolo", source: .douyin, from: activeVC)
            case "shortplayer":
                let items = store.repository.feed(mode: .douyin, channelId: "recommend", filterChip: nil).gridItems
                router.openShortFeed(items: items, startIndex: 0, from: shell)
            case "longplayer":
                if let card = store.repository.feed(mode: .bili, channelId: "app", filterChip: nil).gridItems.first {
                    router.openLongPlayer(card: card, episodeIndex: 0, multiLive: false, from: shell)
                }
            case "livequad":
                if let card = store.repository.feed(mode: .live, channelId: "all", filterChip: nil).gridItems.first {
                    router.openLongPlayer(card: card, episodeIndex: 0, multiLive: true, from: shell)
                }
            case "reader":
                if let book = store.repository.feed(mode: .fanqie, channelId: "shelf", filterChip: nil).gridItems.first {
                    router.openNovelReader(book: book, chapterIndex: 17, from: shell)
                }
            case "audioplayer":
                if let track = store.repository.feed(mode: .ximalaya, channelId: "featured", filterChip: nil).gridItems.first {
                    store.startAudio(from: track)
                    router.openAudioPlayer(from: shell)
                }
            default:
                break
            }
        }
    }
}
