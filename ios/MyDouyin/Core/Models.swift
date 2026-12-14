import Foundation
import UIKit

// MARK: - Mode & Grouping (aligned with internal/core Mode & ModeGroup)

enum ModeID: String, CaseIterable, Hashable, Sendable, Codable {
    case douyin
    case tiktok
    case hongguo
    case bili
    case youtube
    case renren
    case tvbox
    case dongpian
    case live
    case fanqie
    case ximalaya

    var brandName: String {
        switch self {
        case .douyin: return "MyDouyin"
        case .tiktok: return "MyTikTok"
        case .hongguo: return "MyHongguo"
        case .bili: return "MyBili"
        case .youtube: return "MyYouTube"
        case .renren: return "MyRenren"
        case .tvbox: return "MyTV"
        case .dongpian: return "MyDongpian"
        case .live: return "MyLive"
        case .fanqie: return "MyFanqie"
        case .ximalaya: return "MyXimalaya"
        }
    }

    var label: String {
        switch self {
        case .douyin: return "抖音"
        case .tiktok: return "TikTok"
        case .hongguo: return "红果短剧"
        case .bili: return "哔哩哔哩"
        case .youtube: return "YouTube"
        case .renren: return "人人视频"
        case .tvbox: return "TVBox 影视"
        case .dongpian: return "懂片帝"
        case .live: return "聚合直播"
        case .fanqie: return "番茄小说"
        case .ximalaya: return "喜马拉雅"
        }
    }

    var shortLabel: String {
        switch self {
        case .tvbox: return "影视"
        case .hongguo: return "红果"
        case .bili: return "B 站"
        case .ximalaya: return "喜马拉雅"
        case .fanqie: return "番茄"
        default: return label
        }
    }

    var iconAssetName: String {
        "mode_\(rawValue)"
    }

    var group: ModeGroup {
        switch self {
        case .douyin, .tiktok: return .shortVideo
        case .hongguo: return .hongguo
        case .bili, .youtube: return .videoCommunity
        case .renren, .tvbox, .dongpian: return .vodDrama
        case .live: return .liveHub
        case .fanqie, .ximalaya: return .readListen
        }
    }

    var isVerticalFeed: Bool {
        switch self {
        case .douyin, .tiktok: return true
        default: return false
        }
    }

    var needsProxy: Bool {
        self == .tiktok || self == .youtube
    }

    var supportsAccount: Bool {
        self != .tvbox && self != .dongpian
    }

    var isPlugin: Bool {
        self == .dongpian
    }

    var tagline: String {
        switch self {
        case .douyin: return "短视频、精选长视频与直播"
        case .tiktok: return "For You · 字幕译中 · 海外代理隔离"
        case .hongguo: return "免登录看真人短剧与漫剧"
        case .bili: return "App / 网页双推荐 · 分段弹幕"
        case .youtube: return "纯原生硬解 · 双语字幕与章节"
        case .renren: return "美剧、韩剧、日剧、电影与动漫"
        case .tvbox: return "订阅源、网盘与 M3U 直播"
        case .dongpian: return "插件运行时 · 秒开切线与全量弹幕"
        case .live: return "虎牙、斗鱼、B 站、抖音四平台同播"
        case .fanqie: return "免登录直读免费章节与听书"
        case .ximalaya: return "有声书与播客 · 后台常驻续播"
        }
    }
}

enum ModeGroup: String, CaseIterable, Hashable, Sendable {
    case shortVideo = "short_video"
    case hongguo = "hongguo"
    case videoCommunity = "video_community"
    case vodDrama = "vod_drama"
    case liveHub = "live_hub"
    case readListen = "read_listen"

    var title: String {
        switch self {
        case .shortVideo: return "短视频"
        case .hongguo: return "红果短剧"
        case .videoCommunity: return "视频社区"
        case .vodDrama: return "影视剧集"
        case .liveHub: return "聚合直播"
        case .readListen: return "阅读听书"
        }
    }

    var shortcutNumber: Int {
        switch self {
        case .shortVideo: return 1
        case .hongguo: return 2
        case .videoCommunity: return 3
        case .vodDrama: return 4
        case .liveHub: return 5
        case .readListen: return 6
        }
    }

    var modes: [ModeID] {
        switch self {
        case .shortVideo: return [.douyin, .tiktok]
        case .hongguo: return [.hongguo]
        case .videoCommunity: return [.bili, .youtube]
        case .vodDrama: return [.renren, .tvbox, .dongpian]
        case .liveHub: return [.live]
        case .readListen: return [.fanqie, .ximalaya]
        }
    }
}

struct ModeStatusInfo: Hashable, Sendable {
    let mode: ModeID
    var signedIn: Bool
    var accountName: String
    var proxyReady: Bool

    var statusLabel: String {
        if mode.needsProxy && !proxyReady {
            return "需配置代理"
        }
        if signedIn {
            return accountName.isEmpty ? "已登录" : accountName
        }
        if !mode.supportsAccount {
            return mode.isPlugin ? "插件就绪" : "本地配置"
        }
        if mode == .hongguo || mode == .fanqie {
            return "免登录可用"
        }
        return "未登录"
    }
}

// MARK: - Media Domain Models (matching internal/core contract)

enum MediaAspect: String, Hashable, Sendable {
    case landscape = "16:9"
    case poster = "2:3"
    case portrait = "3:4"
    case vertical = "9:16"
    case square = "1:1"

    var widthToHeight: CGFloat {
        switch self {
        case .landscape: return 16.0 / 9.0
        case .poster: return 2.0 / 3.0
        case .portrait: return 3.0 / 4.0
        case .vertical: return 9.0 / 16.0
        case .square: return 1.0
        }
    }
}

enum ChannelKind: String, Hashable, Sendable {
    case shelves
    case grid
    case shortFeed
    case dramaFeed
    case live
    case books
    case audio
    case sources

    var isImmersiveSwipe: Bool {
        self == .shortFeed || self == .dramaFeed
    }
}

enum SwipeFeedKind: Sendable {
    case shortVideo
    case dramaRecommend
    case dramaBinge(card: MediaCard, detail: MediaDetailData, startEpisode: Int)
}

struct ChannelTab: Hashable, Sendable {
    let id: String
    let title: String
    let kind: ChannelKind
}

enum ArtworkMood: String, Hashable, Sendable {
    case crimsonGold
    case midnightCyan
    case obsidianEmber
    case slateCobalt
    case forestJade
    case violetNoir
    case warmOchre
    case inkPorcelain
    case coralRose
    case indigoMist

    var assetName: String {
        switch self {
        case .crimsonGold: return "art_crimson_gold"
        case .midnightCyan: return "art_midnight_cyan"
        case .obsidianEmber: return "art_obsidian_ember"
        case .slateCobalt: return "art_slate_cobalt"
        case .forestJade: return "art_forest_jade"
        case .violetNoir: return "art_violet_noir"
        case .warmOchre: return "art_warm_ochre"
        case .inkPorcelain: return "art_ink_porcelain"
        case .coralRose: return "art_coral_rose"
        case .indigoMist: return "art_indigo_mist"
        }
    }
}

struct MediaCard: Hashable, Sendable {
    let id: String
    let source: ModeID
    let title: String
    let subtitle: String
    let author: String
    let authorId: String
    let aspect: MediaAspect
    let badge: String
    let categoryTag: String
    let score: String
    let durationSec: Int
    let progressSec: Int
    let episode: Int
    let totalEpisodes: Int
    let isLive: Bool
    let isVertical: Bool
    let viewerCountText: String
    let likeCountText: String
    let commentCountText: String
    let publishedText: String
    let artworkMood: ArtworkMood
    let artworkMonogram: String
    let coverURL: URL?

    var progressFraction: CGFloat {
        guard durationSec > 0, progressSec > 0 else { return 0 }
        return min(max(CGFloat(progressSec) / CGFloat(durationSec), 0), 1)
    }

    var formattedDuration: String {
        guard durationSec > 0 else { return "" }
        let h = durationSec / 3600
        let m = (durationSec % 3600) / 60
        let s = durationSec % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    var opensDirectlyInPlayer: Bool {
        source == .douyin || source == .tiktok || source == .live
    }
}

struct MediaShelf: Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let aspect: MediaAspect
    let items: [MediaCard]
}

struct FeedSnapshot: Hashable, Sendable {
    let mode: ModeID
    let channelId: String
    let hero: MediaCard?
    let filterChips: [String]
    let shelves: [MediaShelf]
    let gridItems: [MediaCard]
}

struct EpisodeItem: Hashable, Sendable {
    let index: Int
    let id: String
    let title: String
    let durationSec: Int
    let isCurrent: Bool
    let badge: String
}

struct MediaRoute: Hashable, Sendable {
    let id: String
    let name: String
    let qualityHint: String
    let episodes: [EpisodeItem]
}

struct SeasonItem: Hashable, Sendable {
    let seasonNumber: Int
    let label: String
    let title: String
    let episodeCount: Int
    let score: String
    let ratingCountText: String
    let heatValueText: String
    let heatLabel: String
    let collectCountText: String
    let description: String
    let mood: ArtworkMood
    let monogram: String
    let episodes: [EpisodeItem]
}

struct CastMember: Hashable, Sendable {
    let id: String
    let name: String
    let role: String
    let mood: ArtworkMood
    var followed: Bool
}

struct MediaDetailData: Hashable, Sendable {
    let card: MediaCard
    let seriesTitle: String
    let seriesMeta: String
    let studioName: String
    let description: String
    let year: String
    let area: String
    let tags: [String]
    let actors: [String]
    let castMembers: [CastMember]
    let seasons: [SeasonItem]
    let activeSeasonIndex: Int
    let originalNovelCard: MediaCard?
    let routes: [MediaRoute]
    let resumeRouteId: String
    let resumeEpisodeIndex: Int
    let resumePositionSec: Int
    let collected: Bool
    let followed: Bool
    let related: [MediaCard]
    let comments: [CommentItem]
}

struct CreatorProfile: Hashable, Sendable {
    let id: String
    let source: ModeID
    let name: String
    let handle: String
    let location: String
    let signature: String
    let followersText: String
    let likesText: String
    let worksCountText: String
    let followed: Bool
    let liveRoomCard: MediaCard?
    let artworkMood: ArtworkMood
    let works: [MediaCard]
}

struct CommentReplyItem: Hashable, Sendable {
    let id: String
    let author: String
    let text: String
    let timeText: String
}

struct CommentItem: Hashable, Sendable {
    let id: String
    let author: String
    let location: String
    let text: String
    let timeText: String
    var likeCount: Int
    var liked: Bool
    let isPinned: Bool
    let replies: [CommentReplyItem]
    let avatarMood: ArtworkMood
}

struct ReadChapterData: Hashable, Sendable {
    let bookId: String
    let bookTitle: String
    let author: String
    let chapterIndex: Int
    let totalChapters: Int
    let title: String
    let wordCount: Int
    let paragraphs: [String]
    let tocTitles: [String]
}

struct AudioTrackState: Hashable, Sendable {
    let card: MediaCard
    let trackTitle: String
    let albumTitle: String
    let anchor: String
    var isPlaying: Bool
    var currentSec: Int
    let durationSec: Int
    var speed: Float
    let transcriptLines: [String]
    let playlist: [EpisodeItem]
    var currentIndex: Int

    var progress: CGFloat {
        guard durationSec > 0 else { return 0 }
        return min(max(CGFloat(currentSec) / CGFloat(durationSec), 0), 1)
    }
}

struct SearchSectionData: Hashable, Sendable {
    let id: String
    let source: ModeID
    let title: String
    let items: [MediaCard]
}

struct TvboxSourceItem: Hashable, Sendable {
    let id: String
    let name: String
    let kindLabel: String
    let url: String
    let active: Bool
}

struct CompanionDevice: Hashable, Sendable {
    let id: String
    let name: String
    let host: String
    let port: Int
    let version: String
    let online: Bool
    let active: Bool
    let capabilities: [String]
    let lastSyncText: String
}

// MARK: - Settings & App Appearance

enum AppAppearanceMode: String, CaseIterable, Sendable {
    case system
    case light
    case dark

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "极净瓷白"
        case .dark: return "纯黑黑洞"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum VideoScaleOption: String, CaseIterable, Sendable {
    case fitCenter = "自适应居中"
    case fitTop = "置顶自适应"
    case cropZoom = "铺满裁剪"
    case stretchFill = "拉伸填满"
}

enum ReaderPaperTheme: String, CaseIterable, Sendable {
    case warmPaper = "暖纸"
    case sageEye = "护眼"
    case oledInk = "黑洞"
}

enum LiveGridLayout: String, CaseIterable, Sendable {
    case single = "1×1 单屏"
    case split = "1+2 主辅"
    case quad = "2×2 四宫格"
}

struct AppSettings: Hashable, Sendable {
    var appearance: AppAppearanceMode = .system
    var oledAmbientGlow: Bool = true
    var shortVideoScale: VideoScaleOption = .fitCenter
    var defaultMode: ModeID = .douyin
    var autoplayNext: Bool = true
    var skipIntroOutro: Bool = true
    var loudnessNorm: Bool = true
    var defaultSpeed: Float = 1.0
    var sleepTimerMinutes: Int? = nil

    var danmakuEnabled: Bool = true
    var danmakuDensity: Float = 0.6
    var danmakuFontScale: Float = 1.0
    var danmakuOpacity: Float = 0.85
    var danmakuArea: Float = 0.35

    var subtitlesEnabled: Bool = true
    var subtitlesBilingual: Bool = true
    var subtitleFontScale: Float = 1.0

    var preferredQuality: String = "智能"
    var biliAudioTier: String = "无损（跳过杜比）"
    var skipLiveInShortFeed: Bool = false
    var tiktokRegion: String = "US"
    var overseasProxyURL: String = "http://127.0.0.1:7890"
    var tvboxUseProxy: Bool = false
    var hiddenModes: Set<ModeID> = []
    var newModesDisabled: Bool = false

    var readerPaperTheme: ReaderPaperTheme = .warmPaper
    var readerFontSize: CGFloat = 18
    var readerPagedMode: Bool = false
    var readerAutoScrollWPM: Int = 0
}

// MARK: - Formatting Helpers

enum MediaFormat {
    static func clock(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func compactCount(_ value: Int) -> String {
        if value >= 10000 {
            return String(format: "%.1f万", Double(value) / 10000.0)
        }
        return "\(value)"
    }
}
