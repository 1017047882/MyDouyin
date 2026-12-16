package dev.margbug.mydouyin.tv.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import dev.margbug.mydouyin.tv.core.Mode
import dev.margbug.mydouyin.tv.core.ReadChapter
import dev.margbug.mydouyin.tv.player.DEFAULT_READER_AUDIO_TONES
import dev.margbug.mydouyin.tv.player.READER_AUDIO_SPEEDS
import dev.margbug.mydouyin.tv.player.formatReaderAudioSpeed
import dev.margbug.mydouyin.tv.player.formatReaderAudioTime
import dev.margbug.mydouyin.tv.remote.KeyInput
import dev.margbug.mydouyin.tv.remote.KeyPhase
import dev.margbug.mydouyin.tv.remote.ReaderOverlay
import dev.margbug.mydouyin.tv.remote.RemoteKey
import dev.margbug.mydouyin.tv.remote.RemoteState
import dev.margbug.mydouyin.tv.remote.UiIntent
import dev.margbug.mydouyin.tv.ui.designsystem.PhoneIcon
import dev.margbug.mydouyin.tv.ui.designsystem.PhoneIcons
import dev.margbug.mydouyin.tv.ui.designsystem.ReaderPaperTheme
import dev.margbug.mydouyin.tv.ui.phone.PhoneReaderHudOverlay
import dev.margbug.mydouyin.tv.ui.theme.LocalTvPalette
import dev.margbug.mydouyin.tv.ui.theme.TvColors
import dev.margbug.mydouyin.tv.ui.theme.accentOf
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged

internal fun readerFooterHint(
    isTv: Boolean,
    mode: ReaderMode = ReaderMode.PAGED,
    antiMistouch: Boolean = true,
    autoScrollActive: Boolean = false,
    autoScrollPaused: Boolean = false,
): String = when {
    isTv -> "← → 翻页 · 长按 OK 或菜单键：字号 · 目录"
    mode == ReaderMode.SCROLL && autoScrollActive -> {
        val menuCue = if (antiMistouch) "长按中央：设置" else "点中央：设置"
        if (autoScrollPaused) "自动滚动已暂停 · 轻触继续 · $menuCue" else "自动滚动中 · 轻触暂停 · $menuCue"
    }
    mode == ReaderMode.SCROLL ->
        if (antiMistouch) "上下滑动阅读 · 长按中央：设置与目录" else "上下滑动阅读 · 点中央：设置与目录"
    antiMistouch -> "点击上左/下右翻页 · 长按中央：设置与目录"
    else -> "点击上左/下右翻页 · 点中央：设置与目录"
}

/**
 * MyFanqie's reader: decoupled discrete paginated mode ([ReaderMode.PAGED]) and continuous scroll
 * mode ([ReaderMode.SCROLL]), with L-shaped touch hotzones, long-press center menu anti-mistouch,
 * and an in-reader vertical TOC drawer (#481).
 */
@Composable
fun ReaderScreen(vm: AppViewModel, state: RemoteState.Reader) {
    val r = vm.reader ?: return
    val isTv = LocalIsTv.current
    val basePalette = LocalTvPalette.current
    val paperTheme = vm.readerPaperTheme ?: ReaderPaperTheme.defaultForAppDark(basePalette.isDark)
    val readerPalette = basePalette.copy(
        readerPaper = paperTheme.background,
        readerInk = paperTheme.ink,
        readerInkDim = paperTheme.inkDim,
        readerNotice = paperTheme.notice,
    )
    CompositionLocalProvider(LocalTvPalette provides readerPalette) {
        Box(Modifier.fillMaxSize().background(paperTheme.background)) {
            when (val load = r.chapter) {
                Load.Loading -> Hint("正在打开 ${r.book.title}…")
                is Load.Failed -> Hint(
                    text = if (isTv) "没打开：${load.error.message}\n按 OK 重试，返回键退出"
                    else "没打开：${load.error.message}\n点击重试，返回退出",
                    onTap = if (isTv) null else ({ vm.turnPage(0) }),
                )
                is Load.Ready -> ChapterReader(
                    vm = vm,
                    r = r,
                    ch = load.value,
                    paperTheme = paperTheme,
                    overlayOpen = state.overlay != ReaderOverlay.NONE,
                )
            }
            when (state.overlay) {
                ReaderOverlay.MENU -> {
                    if (!isTv) {
                        val ch = r.chapter.valueOrNull
                        PhoneReaderHudOverlay(
                            vm = vm,
                            bookTitle = r.book.title.ifEmpty { ch?.bookTitle.orEmpty() },
                            chapterTitle = ch?.title.orEmpty(),
                            pageLabel = if (ch != null) "第 ${ch.index + 1} / ${ch.total} 章" else "",
                            paperTheme = paperTheme,
                            onBack = {
                                vm.intent(UiIntent.CloseReaderMenu)
                                vm.intent(UiIntent.CloseReader)
                            },
                            onOpenToc = { vm.openReaderToc() },
                            onDismissHud = { vm.intent(UiIntent.CloseReaderMenu) },
                        )
                    } else {
                        ReaderMenu(vm, r.chapter.valueOrNull)
                    }
                }
                ReaderOverlay.TOC -> ReaderTocSheet(
                    vm = vm,
                    bookTitle = r.book.title.ifEmpty { r.chapter.valueOrNull?.bookTitle.orEmpty() },
                    ch = r.chapter.valueOrNull,
                )
                ReaderOverlay.NONE -> Unit
            }
        }
    }
}

@Composable
private fun Hint(text: String, onTap: (() -> Unit)? = null) {
    val tapMod = if (onTap != null) {
        Modifier.pointerInput(onTap) { detectTapGestures { onTap() } }
    } else {
        Modifier
    }
    Box(
        Modifier
            .fillMaxSize()
            .then(if (LocalIsTv.current) Modifier else Modifier.safeDrawingPadding())
            .then(tapMod),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = MaterialTheme.typography.bodyLarge, color = TvColors.readerInkDim, textAlign = TextAlign.Center)
    }
}

@Composable
private fun ChapterReader(
    vm: AppViewModel,
    r: ReaderUi,
    ch: ReadChapter,
    paperTheme: ReaderPaperTheme,
    overlayOpen: Boolean,
) {
    val isTv = LocalIsTv.current
    val mode = vm.readerMode
    val width = vm.readerWidth
    val antiMistouch = vm.readerAntiMistouch
    val autoScrollSpeed = vm.readerAutoScrollSpeed
    var pageProgressLabel by remember(r.gen, mode) { mutableStateOf("") }
    var autoScrollPaused by remember(r.gen, autoScrollSpeed) { mutableStateOf(false) }
    var consumedAtEnd by remember(r.gen) { mutableStateOf(false) }

    val pagedGestureMod = if (!isTv && mode == ReaderMode.PAGED && !overlayOpen) {
        Modifier.pagedTouchGestures(
            antiMistouch = antiMistouch,
            onTurnPage = { vm.turnPage(it) },
            onOpenMenu = { vm.intent(UiIntent.OpenReaderMenu) },
        )
    } else {
        Modifier
    }

    Column(
        Modifier
            .fillMaxSize()
            .then(if (isTv) Modifier else Modifier.safeDrawingPadding())
            .padding(
                horizontal = width.outerHorizontalPaddingDp(isTv).dp,
                vertical = if (isTv) 20.dp else 12.dp,
            ),
    ) {
        Text(
            listOf(r.book.title.ifEmpty { ch.bookTitle }, ch.title).filter { it.isNotEmpty() }.joinToString("  ·  "),
            style = MaterialTheme.typography.labelMedium,
            color = TvColors.readerInkDim,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )

        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .then(pagedGestureMod)
                .padding(vertical = 10.dp),
        ) {
            when (mode) {
                ReaderMode.PAGED -> PagedChapterBody(
                    vm = vm,
                    r = r,
                    ch = ch,
                    paperTheme = paperTheme,
                    isTv = isTv,
                    openAtEnd = r.top == READER_AT_END && !consumedAtEnd,
                    onAtEndConsumed = { consumedAtEnd = true },
                    onPageProgress = { current, total ->
                        pageProgressLabel = "第 ${current + 1} / $total 页"
                    },
                )
                ReaderMode.SCROLL -> ScrollChapterBody(
                    vm = vm,
                    r = r,
                    ch = ch,
                    paperTheme = paperTheme,
                    isTv = isTv,
                    openAtEnd = r.top == READER_AT_END && !consumedAtEnd,
                    onAtEndConsumed = { consumedAtEnd = true },
                    overlayOpen = overlayOpen,
                    autoScrollPaused = autoScrollPaused,
                    onToggleAutoScrollPause = { autoScrollPaused = !autoScrollPaused },
                    onPauseAutoScroll = { autoScrollPaused = true },
                )
            }
        }

        if (vm.readerAudio.active) {
            ReaderAudioBar(
                vm = vm,
                paperTheme = paperTheme,
                isTv = isTv,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp),
            )
        }

        val leftMeta = buildString {
            append("第 ${ch.index + 1} / ${ch.total} 章")
            if (mode == ReaderMode.PAGED && pageProgressLabel.isNotEmpty()) {
                append("  ·  ")
                append(pageProgressLabel)
            }
        }
        Row(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                leftMeta,
                style = MaterialTheme.typography.labelMedium,
                color = TvColors.readerInkDim,
                maxLines = 1,
            )
            Text(
                readerFooterHint(
                    isTv = isTv,
                    mode = mode,
                    antiMistouch = antiMistouch,
                    autoScrollActive = autoScrollSpeed != ReaderAutoScrollSpeed.OFF,
                    autoScrollPaused = autoScrollPaused,
                ),
                style = MaterialTheme.typography.labelMedium,
                color = TvColors.readerInkDim,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                textAlign = TextAlign.End,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/**
 * Discrete measured pagination mode (`ReaderMode.PAGED`).
 * Slices paragraphs via Compose [TextMeasurer] against exact viewport width/height so lines never
 * clip or overlap, and the last page is naturally top-aligned.
 */
@Composable
private fun PagedChapterBody(
    vm: AppViewModel,
    r: ReaderUi,
    ch: ReadChapter,
    paperTheme: ReaderPaperTheme,
    isTv: Boolean,
    openAtEnd: Boolean,
    onAtEndConsumed: () -> Unit,
    onPageProgress: (current: Int, total: Int) -> Unit,
) {
    val density = LocalDensity.current
    val textMeasurer = rememberTextMeasurer()
    val fontSp = vm.readerFontSp
    val lineHeight = vm.readerLineHeight
    val width = vm.readerWidth
    val transition = vm.readerPageTransition
    val spokenPara = if (vm.readerAudio.active) vm.readerAudio.spokenParagraph else null
    val accent = accentOf(Mode.FANQIE, vm.modeInfo(Mode.FANQIE), darkTheme = paperTheme.isDarkPaper)
    val highlightColor = accent.copy(alpha = if (paperTheme.isDarkPaper) 0.22f else 0.14f)

    val listPadDp = width.listHorizontalPaddingDp(isTv).dp
    val paraGapDp = (fontSp * 0.5f).dp
    val headerTopDp = 12.dp
    val headerBottomDp = 20.dp
    val noticeTopDp = 10.dp
    val endFooterTopDp = 24.dp

    val readerInk = TvColors.readerInk
    val readerInkDim = TvColors.readerInkDim
    val readerNotice = TvColors.readerNotice
    val bodyStyle = remember(fontSp, lineHeight, readerInk) {
        TextStyle(
            fontSize = fontSp.sp,
            lineHeight = (fontSp * lineHeight.multiplier).sp,
            color = readerInk,
            lineBreak = LineBreak.Simple,
        )
    }
    val titleStyle = remember(fontSp, readerInk) {
        TextStyle(
            fontSize = (fontSp + 6).sp,
            lineHeight = ((fontSp + 6) * 1.45f).sp,
            color = readerInk,
            lineBreak = LineBreak.Simple,
        )
    }
    val noticeBaseStyle = MaterialTheme.typography.bodyMedium
    val noticeStyle = remember(noticeBaseStyle, readerNotice) {
        noticeBaseStyle.copy(color = readerNotice, lineBreak = LineBreak.Simple)
    }
    val endFooterStyle = remember(noticeBaseStyle, readerInkDim) {
        noticeBaseStyle.copy(color = readerInkDim)
    }
    val endFooterText = if (ch.nextId.isEmpty()) "全书完" else "本章完 · 再翻一页进入下一章"

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val listPadPx = with(density) { listPadDp.roundToPx() }
        val contentWidthPx = (constraints.maxWidth - listPadPx * 2).coerceAtLeast(1)
        val viewportHeightPx = constraints.maxHeight.coerceAtLeast(1)

        val pages = remember(
            ch.itemId,
            ch.title,
            ch.notice,
            ch.locked,
            ch.paragraphs,
            contentWidthPx,
            viewportHeightPx,
            fontSp,
            lineHeight,
            density,
        ) {
            val paraGapPx = with(density) { paraGapDp.toPx() }
            val titleHeightPx = textMeasurer.measure(
                text = ch.title,
                style = titleStyle,
                constraints = Constraints(maxWidth = contentWidthPx),
            ).size.height.toFloat()
            val noticeHeightPx = if (ch.notice.isNotEmpty()) {
                with(density) { noticeTopDp.toPx() } + textMeasurer.measure(
                    text = ch.notice,
                    style = noticeStyle,
                    constraints = Constraints(maxWidth = contentWidthPx),
                ).size.height.toFloat()
            } else {
                0f
            }
            val headerHeightPx = with(density) { (headerTopDp + headerBottomDp).toPx() } + titleHeightPx + noticeHeightPx
            val endFooterHeightPx = if (!ch.locked) {
                with(density) { endFooterTopDp.toPx() } + textMeasurer.measure(
                    text = endFooterText,
                    style = endFooterStyle,
                    constraints = Constraints(maxWidth = contentWidthPx),
                ).size.height.toFloat()
            } else {
                0f
            }
            paginateChapter(
                paragraphs = ch.paragraphs,
                viewportHeightPx = viewportHeightPx.toFloat(),
                headerHeightPx = headerHeightPx,
                paraGapPx = paraGapPx,
                endFooterHeightPx = endFooterHeightPx,
            ) { displayText ->
                measureTextLines(textMeasurer, displayText, bodyStyle, contentWidthPx)
            }
        }

        var pageIndex by remember(r.gen) { mutableIntStateOf(0) }
        var lastDirection by remember(r.gen) { mutableIntStateOf(1) }

        // Position on chapter load or re-anchor cleanly across typography, width, mode, or viewport changes.
        LaunchedEffect(r.gen, pages) {
            val target = if (openAtEnd) {
                onAtEndConsumed()
                pages.lastIndex
            } else {
                findPageForAnchor(pages, vm.readerAnchor)
            }
            pageIndex = target.coerceIn(0, pages.lastIndex)
            val anchor = pages[pageIndex].firstAnchor
            vm.onReaderAt(anchor.paragraphIndex, anchor.charOffset)
            onPageProgress(pageIndex, pages.size)
        }

        // Auto-turn page when AI reading advances to a paragraph on another page.
        LaunchedEffect(r.gen, pages, spokenPara) {
            val para = spokenPara ?: return@LaunchedEffect
            val alreadyVisible = pages.getOrNull(pageIndex)?.slices?.any { it.paragraphIndex == para } == true
            if (!alreadyVisible) {
                val target = findPageForAnchor(pages, ReaderAnchor(para, 0)).coerceIn(0, pages.lastIndex)
                if (target != pageIndex) {
                    lastDirection = if (target > pageIndex) +1 else -1
                    pageIndex = target
                    val anchor = pages[pageIndex].firstAnchor
                    vm.onReaderAt(anchor.paragraphIndex, anchor.charOffset)
                    onPageProgress(pageIndex, pages.size)
                }
            }
        }

        // Handle discrete page turns from touch taps/swipes or TV remote keys.
        LaunchedEffect(r.gen, pages) {
            vm.readerPages.collect { delta ->
                when {
                    delta > 0 && pageIndex < pages.lastIndex -> {
                        lastDirection = +1
                        pageIndex += 1
                        val anchor = pages[pageIndex].firstAnchor
                        vm.onReaderAt(anchor.paragraphIndex, anchor.charOffset)
                        onPageProgress(pageIndex, pages.size)
                    }
                    delta < 0 && pageIndex > 0 -> {
                        lastDirection = -1
                        pageIndex -= 1
                        val anchor = pages[pageIndex].firstAnchor
                        vm.onReaderAt(anchor.paragraphIndex, anchor.charOffset)
                        onPageProgress(pageIndex, pages.size)
                    }
                    delta != 0 -> vm.turnChapter(delta, atEnd = delta < 0)
                }
            }
        }

        val safeIndex = pageIndex.coerceIn(0, pages.lastIndex)
        val currentPage = pages[safeIndex]

        if (transition == ReaderPageTransition.SLIDE && !isTv) {
            AnimatedContent(
                targetState = currentPage,
                transitionSpec = {
                    val forward = lastDirection >= 0
                    val enter = slideInHorizontally(animationSpec = tween(180)) { if (forward) it / 3 else -it / 3 } +
                        fadeIn(animationSpec = tween(150))
                    val exit = slideOutHorizontally(animationSpec = tween(180)) { if (forward) -it / 3 else it / 3 } +
                        fadeOut(animationSpec = tween(120))
                    enter togetherWith exit
                },
                label = "readerPage",
                modifier = Modifier.fillMaxSize(),
            ) { page ->
                ReaderPageContent(
                    ch = ch,
                    page = page,
                    spokenParagraph = spokenPara,
                    highlightColor = highlightColor,
                    listPadDp = listPadDp,
                    headerTopDp = headerTopDp,
                    headerBottomDp = headerBottomDp,
                    noticeTopDp = noticeTopDp,
                    paraGapDp = paraGapDp,
                    endFooterTopDp = endFooterTopDp,
                    titleStyle = titleStyle,
                    noticeStyle = noticeStyle,
                    bodyStyle = bodyStyle,
                    endFooterStyle = endFooterStyle,
                    endFooterText = endFooterText,
                )
            }
        } else {
            ReaderPageContent(
                ch = ch,
                page = currentPage,
                spokenParagraph = spokenPara,
                highlightColor = highlightColor,
                listPadDp = listPadDp,
                headerTopDp = headerTopDp,
                headerBottomDp = headerBottomDp,
                noticeTopDp = noticeTopDp,
                paraGapDp = paraGapDp,
                endFooterTopDp = endFooterTopDp,
                titleStyle = titleStyle,
                noticeStyle = noticeStyle,
                bodyStyle = bodyStyle,
                endFooterStyle = endFooterStyle,
                endFooterText = endFooterText,
            )
        }
    }
}

@Composable
private fun ReaderPageContent(
    ch: ReadChapter,
    page: ReaderPage,
    spokenParagraph: Int?,
    highlightColor: Color,
    listPadDp: Dp,
    headerTopDp: Dp,
    headerBottomDp: Dp,
    noticeTopDp: Dp,
    paraGapDp: Dp,
    endFooterTopDp: Dp,
    titleStyle: TextStyle,
    noticeStyle: TextStyle,
    bodyStyle: TextStyle,
    endFooterStyle: TextStyle,
    endFooterText: String,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = listPadDp),
        horizontalAlignment = Alignment.Start,
    ) {
        if (page.showHeader) {
            Column(Modifier.padding(top = headerTopDp, bottom = headerBottomDp)) {
                Text(ch.title, style = titleStyle)
                if (ch.notice.isNotEmpty()) {
                    Text(ch.notice, style = noticeStyle, modifier = Modifier.padding(top = noticeTopDp))
                }
            }
        }
        page.slices.forEachIndexed { idx, slice ->
            val topPad = if (idx > 0 && slice.startChar == 0) paraGapDp else 0.dp
            val isSpoken = spokenParagraph != null && slice.paragraphIndex == spokenParagraph
            val sliceMod = Modifier
                .fillMaxWidth()
                .then(if (topPad > 0.dp) Modifier.padding(top = topPad) else Modifier)
                .then(
                    if (isSpoken) Modifier.clip(RoundedCornerShape(6.dp)).background(highlightColor)
                    else Modifier,
                )
            Text(
                text = slice.text,
                style = bodyStyle,
                modifier = sliceMod,
            )
        }
        if (page.showEndFooter) {
            Text(
                text = endFooterText,
                style = endFooterStyle,
                modifier = Modifier.fillMaxWidth().padding(top = endFooterTopDp),
            )
        }
    }
}

/**
 * Dedicated continuous vertical scroll mode (`ReaderMode.SCROLL`) with optional frame-paced auto-scroll (#481).
 */
@Composable
private fun ScrollChapterBody(
    vm: AppViewModel,
    r: ReaderUi,
    ch: ReadChapter,
    paperTheme: ReaderPaperTheme,
    isTv: Boolean,
    openAtEnd: Boolean,
    onAtEndConsumed: () -> Unit,
    overlayOpen: Boolean,
    autoScrollPaused: Boolean,
    onToggleAutoScrollPause: () -> Unit,
    onPauseAutoScroll: () -> Unit,
) {
    val list = rememberLazyListState()
    val density = LocalDensity.current
    val fontSp = vm.readerFontSp
    val lineHeight = vm.readerLineHeight
    val width = vm.readerWidth
    val autoScrollSpeed = vm.readerAutoScrollSpeed
    val antiMistouch = vm.readerAntiMistouch
    val spokenPara = if (vm.readerAudio.active) vm.readerAudio.spokenParagraph else null
    val accent = accentOf(Mode.FANQIE, vm.modeInfo(Mode.FANQIE), darkTheme = paperTheme.isDarkPaper)
    val highlightColor = accent.copy(alpha = if (paperTheme.isDarkPaper) 0.22f else 0.14f)

    val readerInk = TvColors.readerInk
    val readerInkDim = TvColors.readerInkDim
    val readerNotice = TvColors.readerNotice
    val linePx = with(density) { (fontSp * lineHeight.multiplier).sp.toPx() }
    val bodyStyle = remember(fontSp, lineHeight, readerInk) {
        TextStyle(
            fontSize = fontSp.sp,
            lineHeight = (fontSp * lineHeight.multiplier).sp,
            color = readerInk,
            lineBreak = LineBreak.Simple,
        )
    }
    var touchHolding by remember { mutableStateOf(false) }

    LaunchedEffect(r.gen) {
        val anchorParagraph = vm.readerAnchor.paragraphIndex
        if (openAtEnd) {
            onAtEndConsumed()
            list.scrollToItem(ch.paragraphs.size + 1)
        } else {
            val startP = anchorParagraph.coerceIn(0, ch.paragraphs.lastIndex.coerceAtLeast(0))
            list.scrollToItem(if (startP <= 0) 0 else startP + 1)
        }
        snapshotFlow { list.firstVisibleItemIndex }
            .distinctUntilChanged()
            .collect { firstIdx ->
                val p = (firstIdx - 1).coerceIn(0, ch.paragraphs.lastIndex.coerceAtLeast(0))
                vm.onReaderAt(p, 0)
            }
    }

    // Auto-scroll smoothly when AI reading moves to another paragraph.
    LaunchedEffect(r.gen, spokenPara) {
        val para = spokenPara ?: return@LaunchedEffect
        val targetItem = (para + 1).coerceIn(1, ch.paragraphs.size)
        val layoutInfo = list.layoutInfo
        val isComfortablyVisible = layoutInfo.visibleItemsInfo.any { info ->
            info.index == targetItem && info.offset >= 0 && info.offset + info.size <= layoutInfo.viewportEndOffset
        }
        if (!isComfortablyVisible) {
            list.animateScrollToItem(targetItem)
        }
    }

    // Remote D-pad stepping in scroll mode scrolls by one screen or turns chapter at the ends.
    LaunchedEffect(r.gen, linePx) {
        vm.readerPages.collect { delta ->
            val page = (list.layoutInfo.viewportSize.height - linePx).coerceAtLeast(linePx)
            when {
                delta > 0 && list.canScrollForward -> list.scrollBy(page)
                delta < 0 && list.canScrollBackward -> list.scrollBy(-page)
                delta != 0 -> vm.turnChapter(delta, atEnd = delta < 0)
            }
        }
    }

    // Frame-paced auto-scroll loop when enabled and active.
    LaunchedEffect(r.gen, autoScrollSpeed, autoScrollPaused, overlayOpen, touchHolding) {
        if (autoScrollSpeed == ReaderAutoScrollSpeed.OFF || autoScrollPaused || overlayOpen || touchHolding) return@LaunchedEffect
        val speedPxPerSec = with(density) { autoScrollSpeed.dpPerSec.dp.toPx() }
        var lastNanos = 0L
        while (true) {
            val now = withFrameNanos { it }
            if (lastNanos == 0L) {
                lastNanos = now
                continue
            }
            val dtSec = ((now - lastNanos) / 1_000_000_000f).coerceIn(0f, 0.1f)
            lastNanos = now
            if (list.canScrollForward) {
                list.scrollBy(speedPxPerSec * dtSec)
            } else {
                if (ch.nextId.isNotEmpty()) {
                    delay(1_200)
                    vm.turnChapter(+1, atEnd = false)
                } else {
                    onPauseAutoScroll()
                }
                break
            }
        }
    }

    val scrollGestureMod = if (!isTv && !overlayOpen) {
        Modifier.scrollTouchGestures(
            antiMistouch = antiMistouch,
            autoScrollActive = autoScrollSpeed != ReaderAutoScrollSpeed.OFF,
            onTouchHoldChange = { touchHolding = it },
            onToggleAutoScroll = onToggleAutoScrollPause,
            onOpenMenu = { vm.intent(UiIntent.OpenReaderMenu) },
        )
    } else {
        Modifier
    }

    LazyColumn(
        state = list,
        userScrollEnabled = true,
        modifier = Modifier.fillMaxSize().then(scrollGestureMod),
        contentPadding = PaddingValues(horizontal = width.listHorizontalPaddingDp(isTv).dp),
    ) {
        item("title") {
            Column(Modifier.padding(top = 12.dp, bottom = 20.dp)) {
                Text(
                    ch.title,
                    style = TextStyle(fontSize = (fontSp + 6).sp, lineHeight = ((fontSp + 6) * 1.45f).sp, color = readerInk),
                )
                if (ch.notice.isNotEmpty()) {
                    Text(
                        ch.notice,
                        style = MaterialTheme.typography.bodyMedium,
                        color = readerNotice,
                        modifier = Modifier.padding(top = 10.dp),
                    )
                }
            }
        }
        itemsIndexed(ch.paragraphs, key = { idx, _ -> "p:$idx" }) { idx, raw ->
            val normalized = normalizeReaderParagraph(raw)
            if (normalized.isNotEmpty()) {
                val isSpoken = spokenPara != null && idx == spokenPara
                Text(
                    normalized,
                    style = bodyStyle,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = (fontSp * 0.5f).dp)
                        .then(
                            if (isSpoken) Modifier.clip(RoundedCornerShape(6.dp)).background(highlightColor)
                            else Modifier,
                        ),
                )
            }
        }
        item("end") {
            Text(
                if (ch.nextId.isEmpty()) "全书完" else "本章完 · 继续翻页进入下一章",
                style = MaterialTheme.typography.bodyMedium,
                color = readerInkDim,
                modifier = Modifier.fillMaxWidth().padding(vertical = 40.dp),
            )
        }
    }
}

/**
 * Touch gesture recognizer for [ReaderMode.PAGED]:
 * - L-shaped tap zones (`classifyReaderTapZone`): upper-left L -> prev, lower-right L -> next.
 * - Center 30% x 56% rectangle -> long-press (>= 450ms, cancelled beyond touchSlop) opens menu;
 *   short tap is ignored when [antiMistouch] is enabled, or opens menu when disabled.
 * - Horizontal swipe left/right turns next/prev page; vertical drags are ignored.
 */
@Composable
private fun Modifier.pagedTouchGestures(
    antiMistouch: Boolean,
    onTurnPage: (Int) -> Unit,
    onOpenMenu: () -> Unit,
): Modifier {
    val currentAntiMistouch by rememberUpdatedState(antiMistouch)
    val currentTurnPage by rememberUpdatedState(onTurnPage)
    val currentOpenMenu by rememberUpdatedState(onOpenMenu)
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            val startPos = down.position
            val zone = classifyReaderTapZone(startPos.x, startPos.y, size.width.toFloat(), size.height.toFloat())
            val slop = viewConfiguration.touchSlop
            val swipeThreshold = maxOf(slop * 2.5f, 48.dp.toPx())
            var lastPos = startPos
            var lastUptimeMs = down.uptimeMillis
            var movedBeyondSlop = false
            var longPressFired = false
            val deadlineMs = down.uptimeMillis + READER_LONG_PRESS_MS

            while (true) {
                val event = if (zone == ReaderTapZone.MENU && !movedBeyondSlop && !longPressFired) {
                    val remaining = (deadlineMs - lastUptimeMs).coerceAtLeast(1L)
                    withTimeoutOrNull(remaining) { awaitPointerEvent() }
                } else {
                    awaitPointerEvent()
                }
                if (event == null) {
                    longPressFired = true
                    currentOpenMenu()
                    // Drain pointer events until released so lifting the finger never fires a tap.
                    do {
                        val drain = awaitPointerEvent()
                        drain.changes.forEach { it.consume() }
                    } while (drain.changes.any { it.pressed })
                    return@awaitEachGesture
                }
                val change = event.changes.firstOrNull { it.id == down.id }
                if (change == null || !change.pressed) {
                    if (change != null) lastPos = change.position
                    break
                }
                lastPos = change.position
                lastUptimeMs = change.uptimeMillis
                if ((lastPos - startPos).getDistance() > slop) {
                    movedBeyondSlop = true
                }
                if (zone == ReaderTapZone.MENU && !movedBeyondSlop && lastUptimeMs >= deadlineMs) {
                    longPressFired = true
                    change.consume()
                    currentOpenMenu()
                    do {
                        val drain = awaitPointerEvent()
                        drain.changes.forEach { it.consume() }
                    } while (drain.changes.any { it.pressed })
                    return@awaitEachGesture
                }
            }

            if (longPressFired) return@awaitEachGesture
            val dx = lastPos.x - startPos.x
            val dy = lastPos.y - startPos.y
            if (movedBeyondSlop) {
                if (abs(dx) >= swipeThreshold && abs(dx) > abs(dy) * 1.2f) {
                    currentTurnPage(if (dx < 0f) +1 else -1)
                }
            } else {
                when (zone) {
                    ReaderTapZone.PREV -> currentTurnPage(-1)
                    ReaderTapZone.NEXT -> currentTurnPage(+1)
                    ReaderTapZone.MENU -> if (!currentAntiMistouch) currentOpenMenu()
                }
            }
        }
    }
}

/**
 * Non-interfering touch recognizer for [ReaderMode.SCROLL]:
 * - Never blocks vertical LazyColumn scrolling.
 * - Pauses auto-scroll while finger is down; single tap pauses/resumes auto-scroll.
 * - Long-press (>= 450ms) in the center zone opens [ReaderMenu] (or single tap when anti-mistouch is off).
 */
@Composable
private fun Modifier.scrollTouchGestures(
    antiMistouch: Boolean,
    autoScrollActive: Boolean,
    onTouchHoldChange: (Boolean) -> Unit,
    onToggleAutoScroll: () -> Unit,
    onOpenMenu: () -> Unit,
): Modifier {
    val currentAntiMistouch by rememberUpdatedState(antiMistouch)
    val currentAutoScrollActive by rememberUpdatedState(autoScrollActive)
    val currentHoldChange by rememberUpdatedState(onTouchHoldChange)
    val currentToggleAutoScroll by rememberUpdatedState(onToggleAutoScroll)
    val currentOpenMenu by rememberUpdatedState(onOpenMenu)
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            val startPos = down.position
            val zone = classifyReaderTapZone(startPos.x, startPos.y, size.width.toFloat(), size.height.toFloat())
            val slop = viewConfiguration.touchSlop
            var lastUptimeMs = down.uptimeMillis
            val deadlineMs = down.uptimeMillis + READER_LONG_PRESS_MS
            var movedBeyondSlop = false
            var longPressFired = false
            currentHoldChange(true)
            try {
                while (true) {
                    val event = if (zone == ReaderTapZone.MENU && !movedBeyondSlop && !longPressFired) {
                        val remaining = (deadlineMs - lastUptimeMs).coerceAtLeast(1L)
                        withTimeoutOrNull(remaining) { awaitPointerEvent() }
                    } else {
                        awaitPointerEvent()
                    }
                    if (event == null) {
                        longPressFired = true
                        currentOpenMenu()
                        do {
                            val drain = awaitPointerEvent()
                            drain.changes.forEach { it.consume() }
                        } while (drain.changes.any { it.pressed })
                        return@awaitEachGesture
                    }
                    val change = event.changes.firstOrNull { it.id == down.id }
                    if (change == null || !change.pressed) break
                    lastUptimeMs = change.uptimeMillis
                    if (change.isConsumed || (change.position - startPos).getDistance() > slop) {
                        movedBeyondSlop = true
                    }
                    if (zone == ReaderTapZone.MENU && !movedBeyondSlop && lastUptimeMs >= deadlineMs) {
                        longPressFired = true
                        change.consume()
                        currentOpenMenu()
                        do {
                            val drain = awaitPointerEvent()
                            drain.changes.forEach { it.consume() }
                        } while (drain.changes.any { it.pressed })
                        return@awaitEachGesture
                    }
                }
            } finally {
                currentHoldChange(false)
            }
            if (longPressFired || movedBeyondSlop) return@awaitEachGesture
            when {
                zone == ReaderTapZone.MENU && !currentAntiMistouch -> currentOpenMenu()
                currentAutoScrollActive -> currentToggleAutoScroll()
            }
        }
    }
}

/** Reading settings drawer: mode, font, line height, column width, page transition, anti-mistouch, auto-scroll, TOC, exit. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ReaderMenu(vm: AppViewModel, ch: ReadChapter?) {
    val isTv = LocalIsTv.current
    val first = remember { FocusRequester() }
    val close = { vm.intent(UiIntent.CloseReaderMenu) }
    if (isTv) {
        LaunchedEffect(Unit) {
            withFrameNanos { }
            runCatching { first.requestFocus() }
        }
    }
    OverlayFrame(Color(0x99000000), close, alignment = Alignment.CenterEnd) {
        Column(
            Modifier
                .fillMaxHeight()
                .width(320.dp)
                .background(TvColors.surface)
                .pointerInput(Unit) { detectTapGestures {} }
                .then(if (isTv) Modifier else Modifier.safeDrawingPadding())
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SectionTitle("阅读设置")

            Text("翻页方式", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ReaderMode.entries.forEachIndexed { idx, preset ->
                    PillButton(
                        text = preset.label,
                        onClick = { vm.selectReaderMode(preset) },
                        modifier = if (isTv && idx == 0) Modifier.focusRequester(first) else Modifier,
                        selected = vm.readerMode == preset,
                    )
                }
            }

            Text("字号 ${vm.readerFontSp}", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                PillButton("A−", { vm.setReaderFont(-2) })
                PillButton("A+", { vm.setReaderFont(+2) })
            }

            Text("行距", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ReaderLineHeight.entries.forEach { preset ->
                    PillButton(
                        text = preset.label,
                        onClick = { vm.selectReaderLineHeight(preset) },
                        selected = vm.readerLineHeight == preset,
                    )
                }
            }

            Text("版心宽度", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ReaderWidth.entries.forEach { preset ->
                    PillButton(
                        text = preset.label,
                        onClick = { vm.selectReaderWidth(preset) },
                        selected = vm.readerWidth == preset,
                    )
                }
            }

            if (vm.readerMode == ReaderMode.PAGED && !isTv) {
                Text("翻页动画", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ReaderPageTransition.entries.forEach { preset ->
                        PillButton(
                            text = preset.label,
                            onClick = { vm.selectReaderPageTransition(preset) },
                            selected = vm.readerPageTransition == preset,
                        )
                    }
                }
            }

            if (vm.readerMode == ReaderMode.SCROLL) {
                Text("自动滚动", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ReaderAutoScrollSpeed.entries.forEach { preset ->
                        PillButton(
                            text = preset.label,
                            onClick = { vm.selectReaderAutoScrollSpeed(preset) },
                            selected = vm.readerAutoScrollSpeed == preset,
                        )
                    }
                }
            }

            if (!isTv) {
                Text("中央菜单防误触", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    PillButton(
                        text = "长按呼出",
                        onClick = { vm.selectReaderAntiMistouch(true) },
                        selected = vm.readerAntiMistouch,
                    )
                    PillButton(
                        text = "单击呼出",
                        onClick = { vm.selectReaderAntiMistouch(false) },
                        selected = !vm.readerAntiMistouch,
                    )
                }
            }

            if (ch != null) {
                val audio = vm.readerAudio
                Text("官方智能听书", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (!audio.active) {
                        PillButton("开始听书", { close(); vm.toggleReaderAudio() })
                    } else {
                        PillButton(
                            text = if (audio.paused) "继续听书" else "暂停听书",
                            onClick = { vm.toggleReaderAudioPlayPause() },
                            selected = !audio.paused,
                        )
                        PillButton("停止听书", { vm.stopReaderAudio() })
                    }
                }

                Text("朗读倍速", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    READER_AUDIO_SPEEDS.forEach { sp ->
                        PillButton(
                            text = formatReaderAudioSpeed(sp),
                            onClick = { vm.selectReaderAudioSpeed(sp) },
                            selected = abs(vm.readerAudioSpeed - sp) < 0.01f,
                        )
                    }
                }

                Text("朗读音色", style = MaterialTheme.typography.bodyMedium, color = TvColors.textDim)
                val displayTones = audio.tones.ifEmpty { DEFAULT_READER_AUDIO_TONES }
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    displayTones.forEach { tone ->
                        PillButton(
                            text = tone.label,
                            onClick = { vm.selectReaderAudioTone(tone.id) },
                            selected = vm.readerAudioToneId == tone.id,
                        )
                    }
                }

                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    PillButton(
                        text = "逐句流式（需登录）",
                        onClick = { vm.toggleReaderAudioStreamTts() },
                        selected = vm.readerAudioStreamTts,
                    )
                }

                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (ch.prevId.isNotEmpty()) PillButton("上一章", { close(); vm.turnChapter(-1, atEnd = false) })
                    if (ch.nextId.isNotEmpty()) PillButton("下一章", { close(); vm.turnChapter(+1) })
                }
            }
            PillButton("目录", { vm.openReaderToc() })
            PillButton("切换平台", vm::openModePickerFromContextMenu)
            PillButton("退出阅读", { vm.intent(UiIntent.CloseReader) })
        }
    }
}

/** Compact floating audio controls shown inside [ChapterReader] while Fanqie official AI reading is active. */
@Composable
private fun ReaderAudioBar(
    vm: AppViewModel,
    paperTheme: ReaderPaperTheme,
    isTv: Boolean,
    modifier: Modifier = Modifier,
) {
    val audio = vm.readerAudio
    val isDarkPaper = paperTheme.isDarkPaper
    val surface = if (isDarkPaper) Color(0xEE221F1A) else paperTheme.surface.copy(alpha = 0.96f)
    val controlBg = if (isDarkPaper) Color(0xFF2E2A23) else paperTheme.background.copy(alpha = 0.94f)
    val borderColor = if (isDarkPaper) Color(0x28FFFFFF) else Color(0x2222201B)
    val ink = paperTheme.ink
    val inkDim = paperTheme.inkDim
    val accent = accentOf(Mode.FANQIE, vm.modeInfo(Mode.FANQIE), darkTheme = isDarkPaper)
    val shape = RoundedCornerShape(14.dp)

    val paraLabel = audio.spokenParagraph?.takeIf { audio.totalParagraphs > 0 }?.let {
        "第 ${it + 1}/${audio.totalParagraphs} 段"
    }.orEmpty()
    val timeLabel = "${formatReaderAudioTime(audio.positionMs)} / ${formatReaderAudioTime(audio.durationMs)}"
    val toneLabel = buildString {
        append(audio.toneTitle.ifBlank { "官方朗读" })
        if (audio.loading) append(" · 加载中")
    }

    Column(
        modifier = modifier
            .clip(shape)
            .background(surface, shape)
            .border(1.dp, borderColor, shape)
            .pointerInput(Unit) { detectTapGestures {} }
            .padding(horizontal = if (isTv) 16.dp else 12.dp, vertical = if (isTv) 10.dp else 8.dp),
        verticalArrangement = Arrangement.spacedBy(if (isTv) 8.dp else 6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (audio.streaming) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(accent.copy(alpha = 0.2f))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                ) {
                    Text(
                        text = "流式",
                        style = MaterialTheme.typography.labelSmall.copy(
                            fontSize = 10.5.sp,
                            fontWeight = FontWeight.SemiBold,
                        ),
                        color = accent,
                        maxLines = 1,
                    )
                }
            }
            Text(
                text = toneLabel,
                style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.Medium),
                color = ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (paraLabel.isNotEmpty()) {
                Text(
                    text = paraLabel,
                    style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                    color = inkDim,
                    maxLines = 1,
                )
            }
            Text(
                text = timeLabel,
                style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum"),
                color = inkDim,
                maxLines = 1,
            )
        }

        if (isTv) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                PillButton("上段", { vm.stepReaderAudioParagraph(-1) })
                PillButton(
                    text = if (audio.paused) "继续" else "暂停",
                    onClick = { vm.toggleReaderAudioPlayPause() },
                    selected = !audio.paused,
                )
                PillButton("下段", { vm.stepReaderAudioParagraph(+1) })
                PillButton(formatReaderAudioSpeed(audio.speed), { vm.cycleReaderAudioSpeed() })
                Spacer(Modifier.weight(1f))
                PillButton("停止", { vm.stopReaderAudio() })
            }
        } else {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ReaderAudioIconAction(
                    icon = PhoneIcons.SkipBack,
                    contentDescription = "上一段",
                    containerColor = controlBg,
                    borderColor = borderColor,
                    tint = ink,
                    onClick = { vm.stepReaderAudioParagraph(-1) },
                )
                ReaderAudioIconAction(
                    icon = if (audio.paused) PhoneIcons.Play else PhoneIcons.Pause,
                    contentDescription = if (audio.paused) "继续听书" else "暂停听书",
                    containerColor = accent.copy(alpha = 0.2f),
                    borderColor = accent.copy(alpha = 0.5f),
                    tint = accent,
                    onClick = { vm.toggleReaderAudioPlayPause() },
                )
                ReaderAudioIconAction(
                    icon = PhoneIcons.SkipForward,
                    contentDescription = "下一段",
                    containerColor = controlBg,
                    borderColor = borderColor,
                    tint = ink,
                    onClick = { vm.stepReaderAudioParagraph(+1) },
                )
                Box(
                    modifier = Modifier
                        .height(32.dp)
                        .widthIn(min = 48.dp)
                        .clip(CircleShape)
                        .background(controlBg)
                        .border(1.dp, borderColor, CircleShape)
                        .semantics { contentDescription = "切换朗读倍速" }
                        .clickable(role = Role.Button) { vm.cycleReaderAudioSpeed() }
                        .padding(horizontal = 10.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = formatReaderAudioSpeed(audio.speed),
                        style = MaterialTheme.typography.labelMedium.copy(
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            fontFeatureSettings = "tnum",
                        ),
                        color = ink,
                        maxLines = 1,
                    )
                }
                Spacer(Modifier.weight(1f))
                ReaderAudioIconAction(
                    icon = PhoneIcons.Close,
                    contentDescription = "停止听书",
                    containerColor = controlBg,
                    borderColor = borderColor,
                    tint = inkDim,
                    onClick = { vm.stopReaderAudio() },
                )
            }
        }
    }
}

@Composable
private fun ReaderAudioIconAction(
    icon: ImageVector,
    contentDescription: String,
    containerColor: Color,
    borderColor: Color,
    tint: Color,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(32.dp)
            .clip(CircleShape)
            .background(containerColor)
            .border(1.dp, borderColor, CircleShape)
            .semantics { this.contentDescription = contentDescription }
            .clickable(role = Role.Button, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        PhoneIcon(icon = icon, contentDescription = null, modifier = Modifier.size(16.dp), tint = tint)
    }
}
