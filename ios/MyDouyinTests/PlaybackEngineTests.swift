import XCTest
@testable import MyDouyin

/// The pure parts of the playback engines: subtitle parsing and lookup, danmaku filtering and
/// lane scheduling, and the start / outro / progress rules the players follow.
@MainActor
final class PlaybackEngineTests: XCTestCase {

    // MARK: - Subtitles

    func testWebVTTParsesIdsTagsAndBilingualCues() {
        let vtt = """
        WEBVTT
        Kind: captions

        intro-1
        00:01.000 --> 00:03.500
        <i>你好</i>，{\\an8}世界
        Hello, <b>world</b> &amp; more

        00:00:04.250 --> 00:00:06.000 align:start
        只有一行
        """
        let track = SubtitleParser.parse(vtt, bilingual: true)

        XCTAssertEqual(track.cues.count, 2)
        XCTAssertEqual(track.cues[0].startSec, 1.0, accuracy: 0.0001)
        XCTAssertEqual(track.cues[0].endSec, 3.5, accuracy: 0.0001)
        XCTAssertEqual(track.cues[0].primaryText, "你好，世界", "HTML and ASS tags are stripped")
        XCTAssertEqual(track.cues[0].secondaryText, "Hello, world & more", "the second line of a bilingual cue goes below")
        XCTAssertEqual(track.cues[1].startSec, 4.25, accuracy: 0.0001)
        XCTAssertEqual(track.cues[1].primaryText, "只有一行")
        XCTAssertNil(track.cues[1].secondaryText)
    }

    func testSRTParsesCommaDecimalsAndKeepsMultiLineCuesTogether() {
        let srt = "\u{FEFF}1\r\n00:00:01,500 --> 00:00:02,000\r\nFirst line\r\nsecond line\r\n\r\n2\r\n01:00:00,000 --> 01:00:01,250\r\nLater\r\n"
        let track = SubtitleParser.parse(srt, bilingual: false)

        XCTAssertEqual(track.cues.count, 2)
        XCTAssertEqual(track.cues[0].startSec, 1.5, accuracy: 0.0001)
        XCTAssertEqual(track.cues[0].primaryText, "First line\nsecond line", "a mono track keeps every line as primary")
        XCTAssertNil(track.cues[0].secondaryText)
        XCTAssertEqual(track.cues[1].startSec, 3600, accuracy: 0.0001)
        XCTAssertEqual(track.cues[1].endSec, 3601.25, accuracy: 0.0001)
    }

    func testCueLookupAtBoundaries() {
        let track = SubtitleParser.parse("""
        WEBVTT

        00:01.000 --> 00:02.000
        A

        00:02.000 --> 00:03.000
        B

        00:05.000 --> 00:20.000
        Long

        00:06.000 --> 00:07.000
        Short inside
        """, bilingual: false)

        XCTAssertNil(track.cue(at: 0.999), "nothing before the first cue")
        XCTAssertEqual(track.cue(at: 1.0)?.primaryText, "A", "a cue shows from its start")
        XCTAssertEqual(track.cue(at: 2.0)?.primaryText, "B", "a cue's end is exclusive, so the next one takes over")
        XCTAssertNil(track.cue(at: 3.0))
        XCTAssertNil(track.cue(at: 4.5), "nothing in a gap")
        XCTAssertEqual(track.cue(at: 6.5)?.primaryText, "Short inside", "the latest started cue wins")
        XCTAssertEqual(track.cue(at: 7.5)?.primaryText, "Long", "a long cue shows again after a short one inside it ends")
        XCTAssertNil(track.cue(at: 20))
    }

    func testPreferredSubtitleTrackFollowsTheBilingualSetting() {
        let mono = SubtitleTrackItem(id: "zh", label: "中文", language: "zh", url: nil, isSRT: false, bilingual: false)
        let dual = SubtitleTrackItem(id: "zh-en", label: "中英", language: "zh", url: nil, isSRT: false, bilingual: true)
        XCTAssertEqual(SubtitleLoader.preferredTrack(in: [mono, dual], bilingual: true), dual)
        XCTAssertEqual(SubtitleLoader.preferredTrack(in: [mono, dual], bilingual: false), mono)
        XCTAssertEqual(SubtitleLoader.preferredTrack(in: [dual], bilingual: false), dual, "falls back to the first track")
        XCTAssertNil(SubtitleLoader.preferredTrack(in: [], bilingual: true))
    }

    // MARK: - Danmaku

    func testDanmakuFilterDropsBlockedWordsAndEmptyLines() {
        let items = [
            item(1, "前方高能"), item(2, "SPOILER: he dies"), item(3, ""), item(4, "好看"),
        ]
        let kept = DanmakuFilter.apply(items, blocklist: ["spoiler", "  ", "高能"])
        XCTAssertEqual(kept.map(\.text), ["好看"], "matching is case-insensitive and blank words block nothing")
    }

    func testDanmakuColorsParseDecimalHexAndFallBackToWhite() {
        XCTAssertEqual(DanmakuFilter.rgb("16711680"), 0xFF0000)
        XCTAssertEqual(DanmakuFilter.rgb("#00ff00"), 0x00FF00)
        XCTAssertEqual(DanmakuFilter.rgb("0000ff"), 0x0000FF)
        XCTAssertEqual(DanmakuFilter.rgb("not a color"), 0xFFFFFF)
        XCTAssertEqual(DanmakuFilter.rgb(""), 0xFFFFFF)
    }

    func testScrollingDanmakuNeverShareALaneWhileOnScreen() {
        var scheduler = DanmakuScheduler(laneCount: 4)
        scheduler.density = 1
        scheduler.add((0..<12).map { item(Double($0) * 0.1, "弹幕\($0)") })

        let hold = scheduler.laneHoldSec("弹幕0".count)
        let early = scheduler.tick(0.35)
        XCTAssertEqual(early.map(\.lane), [0, 1, 2, 3], "lines entering together take one lane each")

        let bullets = scheduler.tick(1.2)
        XCTAssertGreaterThan(bullets.count, 4, "a lane is reused once its line has fully entered")
        for lane in 0..<4 {
            let starts = bullets.filter { $0.lane == lane }.map(\.startSec).sorted()
            for (earlier, later) in zip(starts, starts.dropFirst()) {
                XCTAssertGreaterThanOrEqual(later - earlier, hold - 0.0001, "lane \(lane) lines would overlap")
            }
        }
    }

    func testDensityCapsHowManyDanmakuAreOnScreen() {
        let many = (0..<200).map { item(Double($0) * 0.05, "\($0)") }
        var sparse = DanmakuScheduler(laneCount: 8)
        sparse.density = 0.1
        sparse.add(many)
        var dense = DanmakuScheduler(laneCount: 8)
        dense.density = 1
        dense.add(many)

        var sparseMax = 0
        var denseMax = 0
        for step in 0..<200 {
            sparseMax = max(sparseMax, sparse.tick(Double(step) * 0.05).count)
            denseMax = max(denseMax, dense.tick(Double(step) * 0.05).count)
        }
        XCTAssertLessThanOrEqual(sparseMax, 3, "0.1 × 8 lanes × 4 caps the screen at 3")
        XCTAssertGreaterThan(denseMax, sparseMax)
    }

    func testFixedDanmakuStackFromTheirEdgeAndSeekingReschedules() {
        var scheduler = DanmakuScheduler(laneCount: 3)
        scheduler.density = 1
        scheduler.add([
            CoreDanmakuItem(timeSec: 1, text: "顶部", color: "", mode: 5, size: 25),
            CoreDanmakuItem(timeSec: 1, text: "底部", color: "", mode: 4, size: 25),
            item(30, "很久以后"),
        ])
        let fixed = scheduler.tick(1.1)
        XCTAssertEqual(fixed.first { $0.text == "顶部" }?.lane, 0)
        XCTAssertEqual(fixed.first { $0.text == "底部" }?.lane, 2)

        XCTAssertTrue(scheduler.tick(40).isEmpty, "a forward seek skips lines older than the catch-up window")
        XCTAssertEqual(scheduler.tick(30.5).map(\.text), ["很久以后"], "seeking back reschedules from there")
    }

    func testDanmakuSegmentsAreTheCoresZeroBasedSixMinuteSlices() {
        XCTAssertEqual(DanmakuEngine.segment(for: 0), 0)
        XCTAssertEqual(DanmakuEngine.segment(for: 359.9), 0)
        XCTAssertEqual(DanmakuEngine.segment(for: 360), 1)
        XCTAssertEqual(DanmakuEngine.segment(for: -5), 0)
    }

    func testLiveDanmakuFramesAreOneItemOrABatch() {
        XCTAssertEqual(DanmakuEngine.liveFrame(Data(#"{"timeSec":0,"text":"hi","mode":1}"#.utf8)).map(\.text), ["hi"])
        XCTAssertEqual(DanmakuEngine.liveFrame(Data(#"{"items":[{"text":"a"},{"text":"b"}]}"#.utf8)).map(\.text), ["a", "b"])
        XCTAssertTrue(DanmakuEngine.liveFrame(Data("not json".utf8)).isEmpty)
    }

    // MARK: - Skip intro / outro and progress

    func testStartPositionSkipsTheIntroOnlyBeforeIt() {
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: 0, skipIntroSec: 90, skipIntro: true, isLive: false), 90)
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: 30, skipIntroSec: 90, skipIntro: true, isLive: false), 90)
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: 600, skipIntroSec: 90, skipIntro: true, isLive: false), 600, "a resume point past the intro wins")
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: 30, skipIntroSec: 90, skipIntro: false, isLive: false), 30, "the setting is off")
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: -4, skipIntroSec: 0, skipIntro: true, isLive: false), 0)
        XCTAssertEqual(PlaybackMath.startPosition(resumeSec: 300, skipIntroSec: 90, skipIntro: true, isLive: true), 0, "live starts at the edge")
    }

    func testOutroCountsAsTheEnd() {
        XCTAssertFalse(PlaybackMath.reachedOutro(positionSec: 2459, durationSec: 2520, skipOutroSec: 60, skipOutro: true, isLive: false))
        XCTAssertTrue(PlaybackMath.reachedOutro(positionSec: 2460, durationSec: 2520, skipOutroSec: 60, skipOutro: true, isLive: false))
        XCTAssertFalse(PlaybackMath.reachedOutro(positionSec: 2500, durationSec: 2520, skipOutroSec: 60, skipOutro: false, isLive: false))
        XCTAssertFalse(PlaybackMath.reachedOutro(positionSec: 10, durationSec: 0, skipOutroSec: 60, skipOutro: true, isLive: false), "an unknown duration never ends early")
        XCTAssertFalse(PlaybackMath.reachedOutro(positionSec: 50, durationSec: 40, skipOutroSec: 60, skipOutro: true, isLive: false), "an outro longer than the video is ignored")
        XCTAssertFalse(PlaybackMath.reachedOutro(positionSec: 9999, durationSec: 100, skipOutroSec: 10, skipOutro: true, isLive: true))
    }

    func testProgressSecondsAreClamped() {
        XCTAssertEqual(PlaybackMath.clampedSeconds(.nan, durationSec: 100), 0)
        XCTAssertEqual(PlaybackMath.clampedSeconds(-3, durationSec: 100), 0)
        XCTAssertEqual(PlaybackMath.clampedSeconds(42.9, durationSec: 100), 42)
        XCTAssertEqual(PlaybackMath.clampedSeconds(130, durationSec: 100), 100)
        XCTAssertEqual(PlaybackMath.clampedSeconds(130, durationSec: .nan), 130, "an unknown duration does not cap")
        XCTAssertEqual(PlaybackMath.clampedRate(3), 2)
        XCTAssertEqual(PlaybackMath.clampedRate(0.1), 0.5)
    }

    func testLoudnessGainNeverExceedsFullVolume() {
        XCTAssertEqual(PlaybackMath.playerVolume(gain: 0.6, loudnessNorm: true, isLive: false), 0.6)
        XCTAssertEqual(PlaybackMath.playerVolume(gain: 1.8, loudnessNorm: true, isLive: false), 1)
        XCTAssertEqual(PlaybackMath.playerVolume(gain: 0.6, loudnessNorm: false, isLive: false), 1)
        XCTAssertEqual(PlaybackMath.playerVolume(gain: 0.6, loudnessNorm: true, isLive: true), 1)
    }

    func testProgressReportCarriesTheSessionsEpisodeOnTheOpenedCard() {
        let origin = CoreMediaCard(source: "bili", id: "BV1", title: "原标题", ref: 7, extra: ["siteKey": .string("x")])
        let session = playSession(currentEpisode: 2, episodeCount: 5)
        let report = PlaybackEngine.progressReport(
            session: session, origin: origin, requestedEpisode: 0,
            positionSec: 61, durationSec: 1200, finished: false, flush: true
        )
        XCTAssertEqual(report.sessionId, "s-1")
        XCTAssertEqual(report.source.rawValue, "bili")
        XCTAssertEqual(report.episodeIndex, 2, "the session's episode wins over the requested one")
        XCTAssertEqual(report.ref, 7)
        XCTAssertTrue(report.flush)
        XCTAssertEqual(report.card.title, "会话标题")
        XCTAssertEqual(report.card.progressSec, 61)
        XCTAssertEqual(report.card.durationSec, 1200)
        XCTAssertEqual(report.card.episode, 3)
        XCTAssertEqual(report.card.totalEpisodes, 5)
        XCTAssertEqual(report.card.extra["siteKey"], .string("x"), "the opened card's extras go back to the core")
    }

    // MARK: - Helpers

    private func item(_ time: Double, _ text: String) -> CoreDanmakuItem {
        CoreDanmakuItem(timeSec: time, text: text, color: "", mode: 1, size: 25)
    }

    private func playSession(currentEpisode: Int, episodeCount: Int) -> PlaySessionData {
        let card = MediaCard(
            id: "BV1", source: .bili, title: "会话标题", subtitle: "", author: "", authorId: "", aspect: .landscape,
            badge: "", categoryTag: "", score: "", durationSec: 1200, progressSec: 0, episode: currentEpisode + 1,
            totalEpisodes: episodeCount, isLive: false, isVertical: false, viewerCountText: "", likeCountText: "",
            commentCountText: "", publishedText: "", artworkMood: .inkPorcelain, artworkMonogram: "会", coverURL: nil,
            rawSourceID: "bili"
        )
        return PlaySessionData(
            sessionId: "s-1", card: card, authorAvatarURL: nil, streamURL: nil, streamKind: .hls, headers: [:],
            audioURL: nil, volumeGain: 1, aspectRatio: 16.0 / 9.0, durationSec: 1200, resumePositionSec: 0,
            skipIntroSec: 0, skipOutroSec: 0, qualities: [], audioQualities: [], routes: [],
            episodes: (0..<episodeCount).map {
                EpisodeItem(index: $0, id: "ep\($0)", title: "P\($0 + 1)", durationSec: 1200, isCurrent: $0 == currentEpisode, badge: "")
            },
            currentEpisodeIndex: currentEpisode, chapters: [], subtitles: [],
            danmaku: DanmakuSourceInfo(supported: false, isLive: false, endpoint: "", wsEndpoint: ""),
            actions: PlayActionState(canLike: false, liked: false, canCollect: false, collected: false, canFollow: false, followed: false, likeCount: 0, commentCount: 0),
            nextCard: nil
        )
    }
}
