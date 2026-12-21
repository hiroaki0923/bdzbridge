package jp.hiroaki.bdbridge

import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.filled.FastForward
import androidx.compose.material.icons.filled.FastRewind
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import jp.hiroaki.bdbridge.shown.KeyGlyph
import jp.hiroaki.bdbridge.shown.KeyTint
import jp.hiroaki.bdbridge.shown.RemoteKey
import jp.hiroaki.bdbridge.shown.RemoteKeysKind
import jp.hiroaki.bdbridge.shown.RemoteScreen

// The remote's round button on each tab's screen, and the remote it opens, laid out from the model's state of one
// opening of it (core/.../Remote.swift, `RemoteState`) as the iOS app lays it out (`RemoteView`): what each press comes
// to and what is said of it are the model's, and so is every word on it.

/** The round button's diameter, a floating action button's, and how far it stands in from the content's edges. */
internal val RemoteButtonSize = 56.dp
internal val RemoteButtonMargin = 16.dp

/** How much room a list leaves at its end for the button: the button, its margin and a gap above it. */
private val RemoteButtonClearance = RemoteButtonSize + RemoteButtonMargin + 8.dp

/** What the bars at the foot of a screen's content tell its remote's button: each one's height, in pixels. */
@Stable
private class RemoteCorner {
    val bars = mutableStateMapOf<Any, Int>()

    /** How high the tallest bar stands, which the button stands above. */
    val lift: Int get() = bars.values.maxOrNull() ?: 0
}

private val LocalRemoteCorner = staticCompositionLocalOf<RemoteCorner?> { null }

/** Whether the remote's button is on the screen this is drawn in: never outside a tab's own screen. */
private val LocalRemoteOffered = compositionLocalOf { false }

/**
 * The room a list leaves at its end, so that its last row can be scrolled clear of the remote's button: the button's
 * while it is on the screen, and nothing elsewhere -- on a page opened over the screens, on what is open in the pane.
 * Given either way, rather than a list put in one form or the other, so that the button coming does not make the list
 * again, which would lose where it was scrolled.
 */
@Composable
internal fun remoteRoom(): Dp = if (LocalRemoteOffered.current) RemoteButtonClearance else 0.dp

/** Whether the remote's button is on the screen, for what shares its corner: the grid's zoom buttons. */
@Composable
internal fun remoteButtonShown(): Boolean = LocalRemoteOffered.current

/** How far bars at the foot of the content lift the remote's button (`liftsTheRemoteButton`). */
@Composable
internal fun remoteLift(): Dp = with(LocalDensity.current) { (LocalRemoteCorner.current?.lift ?: 0).toDp() }

/**
 * A bar at the foot of a screen's content and inside it -- the duplicates' delete -- which the remote's button stands
 * above rather than over. A Scaffold's bottom bar, round the content from outside, lifts it by itself, the content the
 * button is put in ending above it.
 */
@Composable
internal fun Modifier.liftsTheRemoteButton(): Modifier {
    val corner = LocalRemoteCorner.current ?: return this
    val bar = remember { Any() }
    DisposableEffect(corner, bar) { onDispose { corner.bars.remove(bar) } }
    return onSizeChanged { corner.bars[bar] = it.height }
}

/**
 * A tab's own screen's content, under its top app bar and its strip, with the remote's round button at its lower end
 * corner while there is a device to open the remote for (`RemoteOffer`), as on iOS (`remoteButton`). The pages opened
 * over the screens -- a programme's page, the stations, the keyword conditions, what the television speaks -- go over
 * it, the button with them. Beside a list's pane (`besideAPane`, `ListAndDetail`) the button stands on the list's side,
 * never over the pane, and is refused with the list while what is open in the pane is held (`Refused`). A bar at the
 * foot of the content lifts it (`liftsTheRemoteButton`).
 *
 * The button is outside what the content puts above the keyboard (`imePadding`), and so is left down behind the
 * keyboard rather than riding up on it: what is typed for is above the keyboard, and the button would cover the end
 * of it.
 */
@Composable
internal fun RemoteButtonPlace(modifier: Modifier, besideAPane: Boolean = true, content: @Composable () -> Unit) {
    val offer = RecBridge.remoteOffer.collectAsState().value
    val offered = offer?.offered == true
    val corner = remember { RemoteCorner() }
    Box(modifier.fillMaxSize()) {
        CompositionLocalProvider(LocalRemoteCorner provides corner, LocalRemoteOffered provides offered) { content() }
        if (offer != null && offered) {
            val lift by animateDpAsState(with(LocalDensity.current) { corner.lift.toDp() }, label = "lift")
            Box(Modifier.align(Alignment.BottomEnd)
                    .padding(end = RemoteButtonMargin + paneBeside(besideAPane), bottom = RemoteButtonMargin + lift)) {
                Refused { RemoteButton(offer.label) }
            }
        }
    }
}

/**
 * The round button that opens the remote, and the remote it opened: each opening a remote of its own, with a window
 * made as the button is pressed and ended as the remote closes, as the iOS button makes a state each time. On a window
 * narrower than 840 dp the remote is a bottom sheet. On one as wide as a list's pane needs (`twoPanes`) it is a panel
 * standing from the button to its start side, over the list, as the iPad's popover stands: the pane, and what is
 * open in it, stay as they are beside it. A turn or a resize across 840 dp while it is open changes which, not what is
 * shown: the one window to the model goes with it, as what is open in a pane goes onto a sheet.
 */
@Composable
private fun RemoteButton(label: String) {
    var opening by remember { mutableIntStateOf(0) }
    var open by remember { mutableStateOf(false) }
    // Where the button is in the window, for how much room the panel has beside it.
    var anchor by remember { mutableStateOf(Rect.Zero) }
    Box(Modifier.onGloballyPositioned { anchor = it.boundsInWindow() }) {
        FloatingActionButton(onClick = {
            opening++
            open = true
        }, shape = CircleShape, modifier = Modifier.testTag("remote-button")) {
            Icon(Icons.Outlined.SettingsRemote, contentDescription = label)
        }
        if (open) {
            val opened = rememberOpened(opening) { RecBridge.openRemote() }
            val close = { open = false }
            if (twoPanes()) RemotePanel(opened.handle, anchor, close) else RemoteSheet(opened.handle, close)
        }
    }
}

/** The remote on a bottom sheet, at its full height, as an iPhone's sheet is: its pages do not change its height. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RemoteSheet(handle: RecBridge.RemoteHandle?, close: () -> Unit) {
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        RemoteContent(handle, Modifier.fillMaxHeight(), padsTheNavigationBar = true)
    }
}

/** The panel's measures: about a phone's, as the iPad's popover's are, and how far it stands from the button. */
private val PanelWidth = 380.dp
private val PanelHeight = 720.dp
private val PanelGap = 12.dp

/** The room round the panel in its window for its shadow, which the window's edge would otherwise cut off. */
private val ShadowRoom = 12.dp

/**
 * How far the panel keeps from the window's edges where it is narrowed or shortened to fit: more than the room for its
 * shadow, so that its window is inside the screen, which would otherwise push it in, towards the button.
 */
private val PanelMargin = 16.dp

/**
 * The remote on a panel standing from the button to its start side, its end edge clear of the button and its foot
 * level with the button's, over the list and never over the pane beyond the button. As wide as a phone, narrowed where
 * the window has less room to the button's start; as tall as a phone, shortened where the window has less room above
 * the button's foot, the keys scrolling inside with the pages at its foot. One height whatever the page, as the iPad's
 * popover has: the panel grows upward from the button, and a page that changed its height would move the device's
 * choice and the power's button under the finger.
 *
 * Modal, as a popover is: it takes the focus, so that the back key closes it, and a press outside it closes it and goes
 * no further, to what is under it.
 */
@Composable
private fun RemotePanel(handle: RecBridge.RemoteHandle?, anchor: Rect, close: () -> Unit) {
    val density = LocalDensity.current
    val ltr = LocalLayoutDirection.current == LayoutDirection.Ltr
    val windowWidth = LocalView.current.rootView.width
    val top = WindowInsets.safeDrawing.getTop(density)
    val (width, height) = with(density) {
        val room = (if (ltr) anchor.left else windowWidth - anchor.right) - (PanelGap + PanelMargin).toPx()
        val above = anchor.bottom - top - PanelMargin.toPx()
        min(PanelWidth, room.coerceAtLeast(0f).toDp()) to min(PanelHeight, above.coerceAtLeast(0f).toDp())
    }
    val placing = with(density) { BesideTheButton(gap = PanelGap.roundToPx(), shadow = ShadowRoom.roundToPx()) }
    Popup(popupPositionProvider = placing, onDismissRequest = close, properties = PopupProperties(focusable = true)) {
        Box(Modifier.padding(ShadowRoom)) {
            Surface(Modifier.size(width, height).testTag("remote-panel"), shape = RoundedCornerShape(16.dp),
                    color = MaterialTheme.colorScheme.surface, shadowElevation = 8.dp) {
                RemoteContent(handle, Modifier.fillMaxSize(), padsTheNavigationBar = false)
            }
        }
    }
}

/**
 * Puts the panel's window beside the button it is anchored to (`anchorBounds`): to its start side, the panel's end
 * edge `gap` short of the button and its foot level with the button's, each less the room left round the panel for its
 * shadow.
 */
private class BesideTheButton(private val gap: Int, private val shadow: Int) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection,
                                   popupContentSize: IntSize): IntOffset {
        val x = if (layoutDirection == LayoutDirection.Ltr) anchorBounds.left - gap - popupContentSize.width + shadow
                else anchorBounds.right + gap - shadow
        return IntOffset(x, anchorBounds.bottom - popupContentSize.height + shadow)
    }
}

/**
 * The remote, laid out from its state alone, top to bottom: the device it is turned to, in a row of its own where there
 * are two; one row with the remote's one line at its start and the power's button at its end; the page's buttons, which
 * scroll; and the pages at the foot, always in sight. The same on the sheet and on the panel.
 *
 * No strip, which a recording's sheet has: the strip says whatever the app is doing -- the guide being read, what the
 * queue came to -- and came and went above the keys, moving them under the finger. The remote speaks in its one line
 * alone, which says the recorder's line while the remote waits on the recorder (`RemoteState.progress`).
 */
@Composable
private fun RemoteContent(handle: RecBridge.RemoteHandle?, modifier: Modifier, padsTheNavigationBar: Boolean) {
    val remote = handle?.let { it.shown.collectAsState().value }
    val view = LocalView.current
    Column(modifier) {
        if (handle == null || remote == null) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            return@Column
        }
        // A light tap to the hand at each press, as on iOS. The press is handed to the state and nothing else: what it
        // comes to is the state's.
        val press = { key: RemoteKey ->
            view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            handle.press(key.id)
        }
        DeviceChoice(remote, handle)
        PowerRow(remote, press)
        // By the device and the page, so that another opens at its top.
        key(remote.device, remote.page) {
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())
                       .padding(horizontal = 16.dp, vertical = 12.dp)) {
                Keys(remote, press)
            }
        }
        PageChoice(remote, handle, padsTheNavigationBar)
    }
    // The question in the model's words, as the sheets put theirs up. Each of its buttons answers it and does nothing
    // more: pressed, a button does not also put the dialog away (`onDismissRequest`), so 電源を入れる is not followed by
    // a close, where the iOS alert closes first and then runs the button with what the question was for. What the
    // reader does goes to the state in turn, and a close made after 電源を入れる finds nothing up.
    if (handle != null) remote?.asked?.let { asked ->
        AskDialog(asked, act = { handle.confirmSwitchOn() }, closeAsked = { handle.askClosed() })
    }
}

/** The device the remote is turned to, across the remote, where there are two. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DeviceChoice(remote: RemoteScreen, handle: RecBridge.RemoteHandle) {
    if (remote.devices.size < 2) return
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)
                                       .testTag("remote-device")) {
        remote.devices.forEachIndexed { index, device ->
            SegmentedButton(selected = remote.device == device.code, onClick = { handle.choose(device.code) },
                            shape = SegmentedButtonDefaults.itemShape(index, remote.devices.size)) { Text(device.label) }
        }
    }
}

/** The power's button's diameter. */
private val PowerSize = 52.dp

/**
 * What the remote says, beside the power's button, which is set apart from the keys by its place at the end of the
 * row, as on iOS. The row is as tall as the button or as the longest thing said of a device in standby, whichever is
 * more, at this width and font scale: that sentence is laid out unseen under the line, so that the keys under the row
 * stay where they are as the line comes and goes. What went wrong with a press can be longer, and moves the keys. At
 * the largest font scales the words beside the button would be a few characters wide: the line goes under the row
 * there, across the remote, and the keys move with it.
 */
@Composable
private fun PowerRow(remote: RemoteScreen, press: (RemoteKey) -> Unit) {
    val beside = LocalDensity.current.fontScale < 1.5f
    Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 4.dp),
           verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = PowerSize),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                if (beside) {
                    Text(remote.longestStandbyNote, style = lineStyle(),
                         modifier = Modifier.alpha(0f).clearAndSetSemantics {})
                    Line(remote)
                }
            }
            remote.power?.let { power -> PowerKey(power, enabled = !remote.holdsKeys) { press(power) } }
        }
        if (!beside) Line(remote)
    }
}

/** What the line is said in. */
@Composable
private fun lineStyle() = MaterialTheme.typography.bodyMedium

/**
 * The one line: the recorder's line while the remote waits on it, with a wait; what went wrong with the last press, in
 * red, as what went wrong is said on the screens; or what is said of the device -- in standby, or a television with no
 * buttons. Nothing while there is nothing to say.
 */
@Composable
private fun Line(remote: RemoteScreen) {
    val style = lineStyle()
    val tagged = Modifier.testTag("remote-line")
    when {
        remote.progress.isNotEmpty() -> Row(verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            Text(remote.progress, style = style, modifier = tagged)
        }
        remote.failure.isNotEmpty() -> Text(remote.failure, style = style, color = MaterialTheme.colorScheme.error,
                                            modifier = tagged)
        remote.note.isNotEmpty() -> Text(remote.note, style = style, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                         modifier = tagged)
    }
}

/** How faint a button is drawn while it is held back, which is the only time it is drawn faint. */
private const val HeldAlpha = 0.4f

/** The power's button: round, in red, held back, and faint, only while the keys are held (`holdsKeys`). */
@Composable
private fun PowerKey(power: RemoteKey, enabled: Boolean, press: () -> Unit) {
    val red = MaterialTheme.colorScheme.error
    Surface(onClick = press, enabled = enabled, shape = CircleShape, color = red.copy(alpha = 0.14f), contentColor = red,
            modifier = Modifier.size(PowerSize).alpha(if (enabled) 1f else HeldAlpha).testTag("remote-power")
                .semantics { contentDescription = power.spoken }) {
        Box(contentAlignment = Alignment.Center) {
            Icon(glyph(power.glyph) ?: Icons.Filled.PowerSettingsNew, contentDescription = null, Modifier.size(26.dp))
        }
    }
}

/**
 * The page's buttons: rows of buttons of equal width, the pad's arrows round the button that confirms, and the numbers
 * by their grid's columns. Laid out left to right whatever way the reader's language runs: the arrows and the transport
 * buttons are where they are on the device's own remote.
 */
@Composable
private fun Keys(remote: RemoteScreen, press: (RemoteKey) -> Unit) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            for (block in remote.blocks) {
                when (block.kind) {
                    RemoteKeysKind.Pad -> Column(Modifier.padding(vertical = 4.dp),
                                                 verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val (up, left, confirm, right, down) = block.keys
                        KeyRow(listOf(null, up, null), remote, press)
                        KeyRow(listOf(left, confirm, right), remote, press)
                        KeyRow(listOf(null, down, null), remote, press)
                    }
                    RemoteKeysKind.Grid -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val columns = block.columns.toInt().coerceAtLeast(1)
                        for (line in block.keys.chunked(columns)) {
                            KeyRow(line + List(columns - line.size) { null }, remote, press)
                        }
                    }
                    RemoteKeysKind.Row -> KeyRow(block.keys, remote, press)
                }
            }
        }
    }
}

/**
 * Buttons of equal width side by side, each as tall as the tallest, whose words took more lines; a null keeps a
 * button's place empty.
 */
@Composable
private fun KeyRow(keys: List<RemoteKey?>, remote: RemoteScreen, press: (RemoteKey) -> Unit) {
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (key in keys) {
            if (key == null) {
                Spacer(Modifier.weight(1f))
            } else {
                Key(key, enabled = !remote.subdued, modifier = Modifier.weight(1f).fillMaxHeight()) { press(key) }
            }
        }
    }
}

/**
 * A button of the remote: its share of the row, at least 48 dp high, rounded, on the theme's highest container or in
 * its colour, with its glyph where it has one and its words otherwise, and said as the model says it. Held back while
 * the model says the keys cannot be pressed (`subdued`), and faint then alone, so that a faint key is never one that
 * can be pressed; a screen reader is told it is not enabled by the button itself.
 */
@Composable
private fun Key(key: RemoteKey, enabled: Boolean, modifier: Modifier, press: () -> Unit) {
    val colours = tinted(key.tint)
    Surface(onClick = press, enabled = enabled, shape = RoundedCornerShape(12.dp),
            color = colours?.first ?: MaterialTheme.colorScheme.surfaceContainerHighest,
            contentColor = colours?.second ?: MaterialTheme.colorScheme.onSurface,
            modifier = modifier.heightIn(min = 48.dp)
                .alpha(if (enabled) 1f else HeldAlpha)
                .testTag("remote-key-" + key.id).semantics { contentDescription = key.spoken }) {
        Box(Modifier.padding(horizontal = 4.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
            val icon = glyph(key.glyph)
            if (icon != null) {
                // 少し送る is 少し戻る's arrow turned the other way, as the iOS symbols are.
                Icon(icon, contentDescription = null,
                     Modifier.size(24.dp).then(
                         if (key.glyph == KeyGlyph.Skip) Modifier.graphicsLayer(scaleX = -1f) else Modifier))
            } else {
                // A colour button keeps its words on its colour, so that the colour is never the only sign of which it
                // is. The words break where a phrase does, where Android can tell, rather than after any character.
                Text(key.label, style = MaterialTheme.typography.labelLarge.copy(lineBreak = LineBreak.Heading),
                     fontWeight = if (key.tint == null) FontWeight.Medium else FontWeight.SemiBold,
                     textAlign = TextAlign.Center, modifier = Modifier.clearAndSetSemantics {})
            }
        }
    }
}

/**
 * A colour button's ground and the words on it: white on the darker two and black on the lighter two, the one that
 * reads on each. The same in light and in dark, being the colours of the device's own remote; each pair reads at 4.5:1
 * or more. Nothing for a button with no colour.
 */
private fun tinted(tint: KeyTint?): Pair<Color, Color>? = when (tint) {
    KeyTint.Blue -> Color(0xFF1565C0) to Color.White
    KeyTint.Red -> Color(0xFFC62828) to Color.White
    KeyTint.Green -> Color(0xFF43A047) to Color.Black
    KeyTint.Yellow -> Color(0xFFFDD835) to Color.Black
    null -> null
}

/** Material's icon for the mark the model names (`RemoteGlyph`); nothing without one, and the words are drawn. */
private fun glyph(name: KeyGlyph?): ImageVector? = when (name) {
    KeyGlyph.Power -> Icons.Filled.PowerSettingsNew
    KeyGlyph.Up -> Icons.Filled.KeyboardArrowUp
    KeyGlyph.Down -> Icons.Filled.KeyboardArrowDown
    // Mirrored for nothing: the keys are laid out left to right whatever the reader's language (`Keys`).
    KeyGlyph.Left -> Icons.AutoMirrored.Filled.KeyboardArrowLeft
    KeyGlyph.Right -> Icons.AutoMirrored.Filled.KeyboardArrowRight
    KeyGlyph.Previous -> Icons.Filled.SkipPrevious
    KeyGlyph.Rewind -> Icons.Filled.FastRewind
    KeyGlyph.Play -> Icons.Filled.PlayArrow
    KeyGlyph.FastForward -> Icons.Filled.FastForward
    KeyGlyph.Next -> Icons.Filled.SkipNext
    KeyGlyph.Replay, KeyGlyph.Skip -> Icons.Filled.Replay
    KeyGlyph.Pause -> Icons.Filled.Pause
    KeyGlyph.Stop -> Icons.Filled.Stop
    KeyGlyph.Mute -> Icons.AutoMirrored.Filled.VolumeOff
    null -> null
}

/** The pages, at the foot as a bar the keys scroll under, within the thumb's reach. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PageChoice(remote: RemoteScreen, handle: RecBridge.RemoteHandle, padsTheNavigationBar: Boolean) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
        Column(if (padsTheNavigationBar) Modifier.navigationBarsPadding() else Modifier) {
            HorizontalDivider()
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)
                                               .testTag("remote-page")) {
                remote.pages.forEachIndexed { index, page ->
                    SegmentedButton(selected = remote.page == page.code, onClick = { handle.turnTo(page.code) },
                                    shape = SegmentedButtonDefaults.itemShape(index, remote.pages.size)) { Text(page.label) }
                }
            }
        }
    }
}
