package jp.hiroaki.bdbridge

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.Button
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDefaults
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DisplayMode
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimeInput
import androidx.compose.material3.TimePicker
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.time.Instant
import java.time.ZoneOffset
import jp.hiroaki.bdbridge.shown.TimesShown
import kotlinx.coroutines.launch

// The sheet that reserves a station by time with no programme behind it (時刻を指定して予約), and the start and the end
// it picks, which the sheet of a reservation made so has as well (core/.../ByTime.swift). What is offered, held back
// and said, and what each press does, are the model's; the pickers are Material's, in dialogs.

/**
 * A station recorded from one time to another: where it goes, the station, the times, how it records, and 予約する,
 * which asks first. A bottom sheet at every width: no row of a list opens it for a pane to stand beside. The screen
 * that offers it holds it, and it closes itself once the reservation is made or kept.
 */
@Composable
fun ByTimeSheetView(key: Long, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    val handle = rememberOpened(key) { RecBridge.openByTime() }.handle
    val sheet = handle?.let { it.shown.collectAsState().value }
    val act = { work: suspend RecBridge.ByTimeSheetHandle.() -> Unit -> handle?.let { scope.launch { it.work() } }; Unit }
    val words = RecBridge.sheetWords
    HeldSheet(held = sheet?.held ?: false, done = sheet?.done ?: false, close = close) {
        // The title is its window's: blank for the moment before it is read.
        Title(sheet?.title.orEmpty())
        if (sheet == null) return@HeldSheet Working("")
        val free = !sheet.held
        if (sheet.waking.isNotEmpty()) Working(sheet.waking)
        if (sheet.needsTheGuide.isNotEmpty()) {
            Text(sheet.needsTheGuide, style = MaterialTheme.typography.bodyMedium,
                 modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp))
            return@HeldSheet
        }
        if (sheet.destinations.isNotEmpty()) {
            Pick(sheet.destinationLabel, sheet.destinations, sheet.device, free) { act { chooseDevice(it) } }
        } else if (sheet.destinationAlone.isNotEmpty()) {
            Value(sheet.destinationLabel, sheet.destinationAlone)
        }
        if (sheet.broadcastings.isNotEmpty()) {
            Pick(sheet.broadcastingLabel, sheet.broadcastings, sheet.broadcasting, free) { act { chooseBroadcasting(it) } }
        }
        if (sheet.stations.isNotEmpty()) {
            Pick(sheet.stationLabel, sheet.stations, sheet.station, free, Modifier.testTag("by-time-station")) {
                act { chooseStation(it) }
            }
        } else if (sheet.stationsSay.isNotEmpty()) {
            Text(sheet.stationsSay, style = MaterialTheme.typography.bodyMedium,
                 color = MaterialTheme.colorScheme.onSurfaceVariant,
                 modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp))
        }
        if (sheet.subscriptionNote.isNotEmpty()) Footnote(sheet.subscriptionNote, Modifier.padding(horizontal = 24.dp))
        TimesRows(sheet.times, free, chooseStartDay = { act { chooseStartDay(it) } },
                  chooseStartTime = { hour, minute -> act { chooseStartTime(hour, minute) } },
                  chooseEnd = { hour, minute -> act { chooseEnd(hour, minute) } })
        Pick(words.repeating, sheet.repeats, sheet.repeating, free) { act { chooseRepeat(it) } }
        if (sheet.qualities.isNotEmpty()) Pick(words.quality, sheet.qualities, sheet.quality, free) { act { chooseQuality(it) } }
        else if (sheet.qualityAlone.isNotEmpty()) Value(words.quality, sheet.qualityAlone)
        if (sheet.disks.isNotEmpty()) Pick(words.disk, sheet.disks, sheet.disk, free) { act { chooseDisk(it) } }
        else if (sheet.diskAlone.isNotEmpty()) Value(words.disk, sheet.diskAlone)
        if (sheet.requestLine.isNotEmpty()) Working(sheet.requestLine)
        Button(onClick = { act { reserve() } }, enabled = free && !sheet.reserveHeld,
               modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp).testTag("by-time-reserve")) {
            Text(sheet.reserveLabel)
        }
    }
    sheet?.asked?.let { asked -> AskDialog(asked, act = { act { act(asked.key) } }, closeAsked = { act { closeAsked(asked.key) } }) }
}

/** What is being picked of the times, in a dialog over the sheet. */
private enum class Picking { StartDay, StartTime, End }

/**
 * The start, a day and a time, and the end, a time of day alone, each a button that opens Material's picker, with the
 * line under them: how long it is, or why the times cannot be reserved. The days are handed to the date picker and
 * back as they are, midnights in UTC: which day and hour it is in Japan is Swift's to work out.
 */
@Composable
internal fun TimesRows(times: TimesShown, enabled: Boolean, chooseStartDay: (Long) -> Unit,
                       chooseStartTime: (Long, Long) -> Unit, chooseEnd: (Long, Long) -> Unit) {
    var picking by remember { mutableStateOf<Picking?>(null) }
    LabelAndChoice(times.startsLabel) {
        Row {
            TimesButton(times.startDay, enabled, "times-start-day") { picking = Picking.StartDay }
            TimesButton(times.startTime, enabled, "times-start-time") { picking = Picking.StartTime }
        }
    }
    LabelAndChoice(times.endsLabel) {
        Row { TimesButton(times.endTime, enabled, "times-end-time") { picking = Picking.End } }
    }
    if (times.lineIsAWarning) Problem(times.line)
    else Footnote(times.line, Modifier.padding(horizontal = 24.dp, vertical = 4.dp))
    val close = { picking = null }
    when (picking) {
        Picking.StartDay -> DayDialog(times.startDayMillis, times.earliestDayMillis, close, chooseStartDay)
        Picking.StartTime -> TimeDialog(times.startsLabel, times.startHour, times.startMinute, close, chooseStartTime)
        Picking.End -> TimeDialog(times.endsLabel, times.endHour, times.endMinute, close, chooseEnd)
        null -> {}
    }
}

/** A day or a time as it stands, on one line: a row that has no room for it beside its label goes under the label. */
@Composable
private fun TimesButton(says: String, enabled: Boolean, tag: String, press: () -> Unit) {
    TextButton(onClick = press, enabled = enabled, modifier = Modifier.testTag(tag)) {
        Text(says, Modifier.width(IntrinsicSize.Max))
    }
}

/**
 * Material's date picker in its dialog, opened at `day`, with no day before `earliest` to pick. What it is opened at is
 * read once: the times read again under it, as each minute turns, leave what the reader is at.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DayDialog(day: Long, earliest: Long, close: () -> Unit, choose: (Long) -> Unit) {
    val words = RecBridge.sheetWords
    // The month is as tall as the dialog can be, 568 dp: where the window has not that, the day is typed at first and
    // the month can be scrolled, both as Material's own sample of this dialog has it.
    val short = LocalConfiguration.current.screenHeightDp < 568
    // The years offered begin at the earliest day's: the picker names that day by its midnight in UTC, so its year is
    // read there, and is no time of a broadcast worked out here.
    val firstYear = remember { Instant.ofEpochMilli(earliest).atOffset(ZoneOffset.UTC).year }
    val state = rememberDatePickerState(initialSelectedDateMillis = day,
                                        yearRange = firstYear..DatePickerDefaults.YearRange.last,
                                        initialDisplayMode = if (short) DisplayMode.Input else DisplayMode.Picker,
                                        selectableDates = remember {
                                            object : SelectableDates {
                                                override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis >= earliest
                                            }
                                        })
    val picked = state.selectedDateMillis
    DatePickerDialog(onDismissRequest = close,
                     confirmButton = {
                         // None is picked while what is typed is no day, or one before the earliest.
                         TextButton(onClick = {
                             close()
                             picked?.let(choose)
                         }, enabled = picked != null) { Text(words.okLabel) }
                     },
                     dismissButton = { TextButton(onClick = close) { Text(words.cancelLabel) } }) {
        DatePicker(state, Modifier.verticalScroll(rememberScrollState()))
    }
}

/**
 * Material's time picker in a dialog, which this version of Material has none of its own for: laid out as Android's
 * own guide to a dialog for a time picker does it, the dial with a button that turns it to typing and back. Always by
 * 24 hours, as every time the app says is. Where the window is too short or too narrow for the dial, the time is typed,
 * and there is no button to a dial that would push OK out of sight.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TimeDialog(title: String, hour: Long, minute: Long, close: () -> Unit, choose: (Long, Long) -> Unit) {
    val words = RecBridge.sheetWords
    val state = rememberTimePickerState(initialHour = hour.toInt(), initialMinute = minute.toInt(), is24Hour = true)
    var typing by remember { mutableStateOf(false) }
    val dialFits = with(LocalConfiguration.current) {
        // The time beside the dial where the window is wider than it is tall, and above it otherwise, as the picker
        // lays itself out; each with the dialog's title, its buttons and the system's bars.
        if (screenHeightDp < screenWidthDp) screenHeightDp >= 450 && screenWidthDp >= 600 else screenHeightDp >= 600
    }
    val dial = dialFits && !typing
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.width(IntrinsicSize.Min), shape = MaterialTheme.shapes.extraLarge,
                color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Column(Modifier.padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, style = MaterialTheme.typography.labelMedium,
                     modifier = Modifier.fillMaxWidth().padding(bottom = 20.dp))
                if (dial) TimePicker(state) else TimeInput(state)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (dialFits) {
                        IconButton(onClick = { typing = !typing }) {
                            Icon(if (dial) Icons.Outlined.Keyboard else Icons.Outlined.Schedule,
                                 contentDescription = if (dial) TimePickerSays.type else TimePickerSays.dial)
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    TextButton(onClick = close) { Text(words.cancelLabel, Modifier.width(IntrinsicSize.Max)) }
                    TextButton(onClick = {
                        close()
                        choose(state.hour.toLong(), state.minute.toLong())
                    }, modifier = Modifier.testTag("time-dialog-ok")) {
                        Text(words.okLabel, Modifier.width(IntrinsicSize.Max))
                    }
                }
            }
        }
    }
}

/**
 * What a screen reader is told of the button between the dial and typing, Android's own: the iOS app's pickers have
 * no such button.
 */
internal object TimePickerSays {
    const val type = "キーボードで入力"
    const val dial = "ダイヤルで選択"
}
