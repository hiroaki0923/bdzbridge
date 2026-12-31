package jp.hiroaki.bdbridge

import android.graphics.BitmapFactory
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Image
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Router
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.TheaterComedy
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material.icons.outlined.WifiOff
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxState
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import jp.hiroaki.bdbridge.shown.FoundRecorder
import jp.hiroaki.bdbridge.shown.NoRecorder
import jp.hiroaki.bdbridge.shown.NoRecorderKind
import jp.hiroaki.bdbridge.shown.StationLogo
import jp.hiroaki.bdbridge.shown.StripAction
import jp.hiroaki.bdbridge.shown.StripKind
import jp.hiroaki.bdbridge.shown.StripLine
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * A title and what is said under it, in the middle of the screen, with what is offered: Material's empty state. It
 * scrolls where the screen is too short for it, as on a phone on its side, so that the last button can be reached.
 */
@Composable
fun Unavailable(icon: ImageVector, title: String, detail: String, actions: @Composable () -> Unit = {}) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(32.dp),
           verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
           horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, contentDescription = null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (detail.isNotEmpty()) {
            Text(detail, style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center,
                 color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        actions()
    }
}

/**
 * What a screen says in place of its list with no recorder to talk to, in the iOS app's four cases (`NoRecorderView`).
 * `extra` is what the screen offers under that: the guide's way to reserve by time.
 */
@Composable
fun NoRecorderView(icon: ImageVector, shown: NoRecorder, search: () -> Unit, extra: @Composable () -> Unit = {}) {
    val scope = rememberCoroutineScope()
    // As on iOS, the phone's own cache gone wrong takes a warning in place of the screen's icon. The buttons' words and
    // when they are held are the model's.
    Unavailable(if (shown.phones) Icons.Outlined.Warning else icon, shown.said.title, shown.said.detail) {
        when (shown.kind) {
            NoRecorderKind.NotAdded ->
                Button(onClick = search, enabled = !shown.search.held) { Text(shown.search.label) }
            NoRecorderKind.Working -> CircularProgressIndicator()
            NoRecorderKind.Blocked -> {}
            NoRecorderKind.NotReached -> {
                Button(onClick = { scope.launch { RecBridge.act { it.app.connect() } } },
                       enabled = !shown.reconnect.held) { Text(shown.reconnect.label) }
                TextButton(onClick = search, enabled = !shown.search.held) { Text(shown.search.label) }
            }
        }
        extra()
    }
}

/** A short word marking a row -- 放送中, 予約, 録画中 -- on a tinted ground. */
@Composable
fun Mark(text: String, container: Color, content: Color, modifier: Modifier = Modifier) {
    Surface(modifier, shape = MaterialTheme.shapes.extraSmall, color = container, contentColor = content) {
        Text(text, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(horizontal = 6.dp, vertical = 1.dp))
    }
}

/** A title with a smaller line under it, for a top app bar that says how many. */
@Composable
fun TitleWithSubtitle(title: String, subtitle: String) {
    Column {
        Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (subtitle.isNotEmpty()) {
            Text(subtitle, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                 maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * What a search came to, with the likely causes under it when it found nothing, in the tutorial and the settings. The
 * sentence is a live region: the model announces it on iOS (`Surroundings.announce`), and TalkBack says it as it
 * appears, politely, here.
 */
@Composable
fun SearchOutcome(outcome: String, failed: Boolean, note: String, causes: List<String>) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(outcome, style = MaterialTheme.typography.bodyMedium,
             color = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
             modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        if (note.isNotEmpty()) Footnote(note)
        if (causes.isNotEmpty()) {
            Text(RecBridge.settingsWords.causesHeading, style = MaterialTheme.typography.labelMedium)
            for (cause in causes) Footnote("・$cause")
        }
    }
}

/** The recorders a search found, in the tutorial and the settings: the one in use says so, any other connects. */
@Composable
fun FoundRecordersCard(recorders: List<FoundRecorder>, canChoose: Boolean, choose: (String) -> Unit) {
    Card(Modifier.fillMaxWidth()) {
        Text(RecBridge.settingsWords.foundRecordersHeading, style = MaterialTheme.typography.titleSmall,
             color = MaterialTheme.colorScheme.primary,
             modifier = Modifier.padding(start = 16.dp, top = 12.dp))
        recorders.forEachIndexed { index, found ->
            if (index > 0) HorizontalDivider()
            ListItem(
                leadingContent = { Icon(Icons.Outlined.Router, contentDescription = null) },
                headlineContent = { Text(found.name) },
                supportingContent = { Text(found.details) },
                trailingContent = {
                    if (found.inUse) Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.Check, contentDescription = null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
                        Text(RecBridge.settingsWords.inUseLabel, color = MaterialTheme.colorScheme.primary,
                             style = MaterialTheme.typography.labelLarge)
                    } else {
                        Text(RecBridge.settingsWords.connectFoundLabel, color = MaterialTheme.colorScheme.primary,
                             style = MaterialTheme.typography.labelLarge)
                    }
                },
                // As on iOS, the row in use is selected to the screen reader.
                modifier = Modifier.semantics { selected = found.inUse }.clickable(enabled = canChoose) { choose(found.host) },
            )
        }
    }
}

/**
 * The sheet a strip's 登録 puts up, which registers with the television added again: one for the app, put up at one
 * place (`RecorderScreen`) whichever strip it was pressed on. A recording's sheet has a strip of its own, which a turn
 * across 840 dp takes away as the recording goes into the pane, and the registration under way would go with it. It
 * lasts as long as the screen that shows it: a turn keeps it, and an activity made again starts without it.
 */
internal object StripRegister {
    var request by mutableStateOf<TVSheetRequest?>(null)
}

/**
 * The strip under every screen's top app bar (`RecorderActivityBar` on iOS): what the app is doing with a device, or
 * what the reader is to know of now, one thing at a time, as the model chooses it. `inSheet` is a sheet's or a form's
 * own, which leaves out the demo's line.
 */
@Composable
fun StripBar(inSheet: Boolean = false) {
    val strip = (if (inSheet) RecBridge.sheetStrip else RecBridge.strip).collectAsState().value
    val scope = rememberCoroutineScope()
    // The last line shown, kept while the strip slides away, so that it does not empty itself as it goes.
    var last by remember { mutableStateOf<StripLine?>(null) }
    if (strip != null && strip.kind != null) last = strip
    AnimatedVisibility(visible = strip != null && strip.kind != null) {
        val line = last ?: return@AnimatedVisibility
        val kind = line.kind ?: return@AnimatedVisibility
        Column {
            Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (kind == StripKind.Busy) {
                        CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    } else {
                        Icon(stripIcon(kind), contentDescription = null, Modifier.size(18.dp),
                             tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Text(line.text, style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f).padding(vertical = 8.dp),
                         maxLines = if (line.inFull) Int.MAX_VALUE else 3, overflow = TextOverflow.Ellipsis)
                    // The button's word, when it is held and what it does are the model's; the line's own window,
                    // the screens' or the sheet's, answers it.
                    when (val action = line.action) {
                        null -> {}
                        StripAction.Close -> IconButton(onClick = {
                            scope.launch { RecBridge.act { (if (inSheet) it.sheetStrip else it.strip).close() } }
                        }) {
                            Icon(Icons.Default.Close, contentDescription = line.actionLabel, Modifier.size(18.dp))
                        }
                        StripAction.RegisterTV -> TextButton(onClick = {
                            StripRegister.request = TVSheetRequest("", connectAtOnce = false, again = true)
                        }, enabled = line.actionEnabled) { Text(line.actionLabel) }
                        StripAction.LeaveDemo, StripAction.Reconnect, StripAction.ReconnectTV -> TextButton(onClick = {
                            scope.launch {
                                RecBridge.act { (if (inSheet) it.sheetStrip else it.strip).press(action.raw) }
                            }
                        }, enabled = line.actionEnabled) { Text(line.actionLabel) }
                    }
                }
            }
            HorizontalDivider()
        }
    }
}

private fun stripIcon(kind: StripKind): ImageVector = when (kind) {
    StripKind.AnotherTookOver -> Icons.Outlined.SwapHoriz
    StripKind.Report -> Icons.Outlined.History
    StripKind.Demo -> Icons.Outlined.TheaterComedy
    StripKind.Blocked -> Icons.Outlined.Shield
    StripKind.RecorderGaveUp -> Icons.Outlined.WifiOff
    StripKind.TvDiskAway -> Icons.Outlined.Storage
    // A line under way is drawn with a wait in place of its icon.
    StripKind.Busy, StripKind.TvNeedsPairing, StripKind.TvGaveUp -> Icons.Outlined.Tv
}

/** The minute it is now, in seconds since 1970, turning over each minute so that what is on air is marked as it starts. */
@Composable
fun minuteNow(): Long {
    var now by remember { mutableLongStateOf(System.currentTimeMillis() / 1000) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000 - System.currentTimeMillis() % 60_000)
            now = System.currentTimeMillis() / 1000
        }
    }
    return now
}

/** What a row's swipe does: its word, on its ground, and whether it does anything now. */
class SwipeAction(val label: String, val container: Color, val content: Color, val enabled: Boolean, val act: () -> Unit)

/**
 * A row with what a swipe either way asks for, as an iOS row's swipe actions: `toTheRight` under a swipe to the
 * right, `toTheLeft` under one to the left. The row never goes with the swipe -- it comes back, and what was asked
 * for is asked first or answered by the device, the row going when the list is read again -- and a swipe does nothing
 * while its action is held. The same actions are offered by name to a screen reader.
 *
 * A swipe counts once the row has been drawn two fifths of its width aside: a flick that barely moves it does
 * nothing, where an iOS swipe that short only shows the button to tap. And it counts once for a touch, however the
 * row comes to rest: drawn its whole width, the box would otherwise settle on it twice.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SwipeActions(toTheRight: SwipeAction?, toTheLeft: SwipeAction?, content: @Composable () -> Unit) {
    // The state keeps the first lambda it was made with: what the row offers now is read through these.
    val right by rememberUpdatedState(toTheRight)
    val left by rememberUpdatedState(toTheLeft)
    val box = remember { arrayOfNulls<SwipeToDismissBoxState>(1) }
    val acted = remember { booleanArrayOf(false) }
    var width by remember { mutableIntStateOf(0) }
    val farEnough = { fraction: Float -> width * fraction }
    val state = rememberSwipeToDismissBoxState(positionalThreshold = { farEnough(0.4f) }, confirmValueChange = { value ->
        val drawn = runCatching { kotlin.math.abs(box[0]?.requireOffset() ?: 0f) }.getOrDefault(0f)
        val action = when (value) {
            SwipeToDismissBoxValue.StartToEnd -> right
            SwipeToDismissBoxValue.EndToStart -> left
            SwipeToDismissBoxValue.Settled -> null
        }
        if (action != null && action.enabled && !acted[0] && width > 0 && drawn >= farEnough(0.4f)) {
            acted[0] = true
            action.act()
        }
        false
    })
    box[0] = state
    val named = listOfNotNull(toTheRight, toTheLeft).filter { it.enabled }.map { action ->
        CustomAccessibilityAction(action.label) {
            action.act()
            true
        }
    }
    SwipeToDismissBox(
        state = state, enableDismissFromStartToEnd = toTheRight != null, enableDismissFromEndToStart = toTheLeft != null,
        modifier = Modifier.semantics { customActions = named }.onSizeChanged { width = it.width }
            // A new touch is a new swipe, whether or not the row had come back to rest from the last.
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    acted[0] = false
                }
            },
        backgroundContent = {
            val toRight = state.dismissDirection == SwipeToDismissBoxValue.StartToEnd
            val action = (if (toRight) toTheRight else toTheLeft) ?: return@SwipeToDismissBox
            val (container, onContainer) = if (action.enabled) action.container to action.content
                                           else MaterialTheme.colorScheme.surfaceContainerHighest to MaterialTheme.colorScheme.onSurfaceVariant
            Box(Modifier.fillMaxSize().background(container).padding(horizontal = 20.dp),
                contentAlignment = if (toRight) Alignment.CenterStart else Alignment.CenterEnd) {
                Text(action.label, color = onContainer, style = MaterialTheme.typography.labelLarge)
            }
        },
    ) { Column { content() } }
}

@Composable
fun Footnote(text: String, modifier: Modifier = Modifier) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = modifier)
}

/** Each station's logo made once from what the model sent, keyed as it sent them, and again only for other logos. */
@Composable
internal fun rememberLogos(logos: List<StationLogo>): Map<String, ImageBitmap?> =
    remember(logos.map { it.key to it.image.size }) {
        logos.associate { it.key to BitmapFactory.decodeByteArray(it.image, 0, it.image.size)?.asImageBitmap() }
    }

/**
 * A line of details with a station's logo set inside it, as the iOS rows set theirs, so that the logo and the words
 * wrap as one line: `before`, the logo, then `after`. Where the station has no logo the line is as it is said, or with
 * the space of a logo held first when `holdSpace`, so that what follows lines up down a list.
 */
@Composable
internal fun LogoLine(before: String, logo: ImageBitmap?, after: String, holdSpace: Boolean) {
    if (logo == null && !holdSpace) return Text(before + after)
    val height = with(LocalDensity.current) { 14.dp.toSp() }
    // The recorder sends its logos at 64 by 36; that is the shape of the space held.
    val width = height * (logo?.let { it.width.toFloat() / it.height } ?: (64f / 36f))
    val content = mapOf("logo" to InlineTextContent(Placeholder(width, height, PlaceholderVerticalAlign.Center)) {
        if (logo != null) Image(logo, contentDescription = null, Modifier.fillMaxSize())
    })
    Text(buildAnnotatedString {
        append(before)
        if (before.isNotEmpty() && !before.endsWith(" ")) append(" ")
        appendInlineContent("logo", " ")
        append(" ")
        append(after)
    }, inlineContent = content)
}
