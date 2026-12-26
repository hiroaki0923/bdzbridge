package jp.hiroaki.bdbridge

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActionScope
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import jp.hiroaki.bdbridge.shown.CapabilitiesText
import jp.hiroaki.bdbridge.shown.Fact
import jp.hiroaki.bdbridge.shown.FoundTelevision
import kotlinx.coroutines.launch

// The television's sheets, its page in the settings and the televisions a search found, as the iOS app has them
// (core/.../Television.swift): what each offers, holds back and says, and what each press does, are the model's.

/**
 * What the television's sheet is put up for: the address it opens on, whether it goes straight on to テレビに接続 -- a
 * television a search found, tapped -- and whether it registers with the one added again. `id` tells one request from
 * the next, so that the same address asked for twice opens the sheet afresh.
 */
data class TVSheetRequest(val host: String, val connectAtOnce: Boolean, val again: Boolean, val id: Long = nextRequest++)

private var nextRequest = 0L

/**
 * Adding a television, or registering with it again: its address, and then the PIN it shows on its screen. Put away
 * at any time: the step under way ends with the sheet, and nothing more is asked of the television.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TVRegisterSheetView(request: TVSheetRequest, close: () -> Unit) {
    val handle = rememberOpened(request.id) {
        if (request.again && request.host.isEmpty()) RecBridge.openTVRegisterAgain()
        else RecBridge.openTVRegister(request.host, request.connectAtOnce, request.again)
    }.handle
    val sheet = handle?.let { it.shown.collectAsState().value }
    val words = RecBridge.televisionWords
    var host by remember(request.id) { mutableStateOf<String?>(null) }
    if (host == null && sheet != null) host = sheet.typedHost
    LaunchedEffect(handle) { handle?.appeared() }
    HeldSheet(held = false, done = sheet?.done ?: false, close = close) {
        // The fields' words are the model's, kept from its start; the title and the button's are its window's alone:
        // blank for the moment before it is read, the field and the button held meanwhile. What the iOS PIN field
        // shows while empty is its label here.
        Title(sheet?.title.orEmpty())
        // The keyboard's action key presses the sheet's button when it may be pressed, so that a PIN typed can be sent
        // from the keyboard; otherwise it puts the keyboard away, as it did.
        val pressFromKeyboard: KeyboardActionScope.() -> Unit = {
            if (sheet != null && !sheet.pressHeld) handle.press() else defaultKeyboardAction(ImeAction.Done)
        }
        Column(Modifier.padding(horizontal = 24.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedTextField(value = host ?: request.host, onValueChange = {
                host = it
                handle?.typeHost(it)
            }, label = { Text(words.hostLabel) }, placeholder = { Text(words.hostPlaceholder) },
                singleLine = true, enabled = sheet != null && !sheet.addressHeld,
                supportingText = { Text(words.hostNote) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false,
                                                  imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = pressFromKeyboard),
                modifier = Modifier.fillMaxWidth())
            if (sheet?.askingForPIN == true) {
                val pin by handle.pinField.text.collectAsState()
                OutlinedTextField(value = pin, onValueChange = { handle.pinField.type(it) },
                                  label = { Text(words.pinPlaceholder) }, singleLine = true,
                                  supportingText = { Text(sheet.pinNote) },
                                  keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword,
                                                                    imeAction = ImeAction.Done),
                                  keyboardActions = KeyboardActions(onDone = pressFromKeyboard),
                                  modifier = Modifier.fillMaxWidth())
            }
            if (sheet != null && sheet.turnedAway.isNotEmpty()) {
                // In place of the address not answering: the sheet goes on by itself once it is allowed.
                Text(sheet.turnedAway, style = MaterialTheme.typography.bodyMedium)
            } else if (sheet != null && sheet.message.isNotEmpty()) {
                Text(sheet.message, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = { handle?.press() }, enabled = sheet != null && !sheet.pressHeld) {
                    Text(sheet?.pressLabel.orEmpty())
                }
                if (sheet?.working == true) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            }
        }
    }
}

/** Registering with the helper on the television, by the six-digit code its screen shows for five minutes. */
@Composable
fun HelperRegisterSheetView(key: Long, close: () -> Unit) {
    val handle = rememberOpened(key) { RecBridge.openHelperRegister() }.handle
    val sheet = handle?.let { it.shown.collectAsState().value }
    var code by remember(key) { mutableStateOf("") }
    val words = RecBridge.televisionWords
    val uri = LocalUriHandler.current
    HeldSheet(held = false, done = sheet?.done ?: false, close = close) {
        // The sheet's words are the model's, kept from its start. What the iOS field shows while empty is its label
        // here.
        Title(words.helperSheetTitle)
        Column(Modifier.padding(horizontal = 24.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedTextField(value = code, onValueChange = {
                code = it
                handle?.typeCode(it)
            }, label = { Text(words.codePlaceholder) }, singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = {
                    // As on the television's sheet: the button's press when it may be pressed, else the keyboard away.
                    if (sheet != null && !sheet.pressHeld) handle.press() else defaultKeyboardAction(ImeAction.Done)
                }),
                modifier = Modifier.fillMaxWidth())
            Footnote(words.codeNote)
            Footnote(words.instructionsNote)
            TextButton(onClick = { uri.openUri(words.instructionsURL) }) {
                Text(words.instructionsLink)
            }
            if (sheet != null && sheet.message.isNotEmpty()) {
                Text(sheet.message, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = { handle?.press() }, enabled = sheet != null && !sheet.pressHeld) {
                    Text(words.helperPressLabel)
                }
                if (sheet?.working == true) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            }
        }
    }
}

/**
 * The televisions a search found, under the recorders, in the tutorial and the settings alike. A row registers its
 * television while none is added -- the tap puts a number on the television's panel, and nothing but the tap does --
 * and with one added the rows are only listed, the one added in use, and the foot says why: `footer`, as the screen's
 * read has it.
 */
@Composable
fun FoundTelevisionsCard(televisions: List<FoundTelevision>, footer: String, enabled: Boolean,
                         register: (String) -> Unit) {
    val words = RecBridge.settingsWords
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Card(Modifier.fillMaxWidth()) {
            Text(words.foundTelevisionsHeading, style = MaterialTheme.typography.titleSmall,
                 color = MaterialTheme.colorScheme.primary, modifier = Modifier.padding(start = 16.dp, top = 12.dp))
            televisions.forEachIndexed { index, found ->
                if (index > 0) HorizontalDivider()
                ListItem(
                    leadingContent = { Icon(Icons.Outlined.Tv, contentDescription = null) },
                    headlineContent = { Text(found.name) },
                    supportingContent = { Text(found.host) },
                    trailingContent = {
                        if (found.inUse) Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Check, contentDescription = null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
                            Text(words.inUseLabel, color = MaterialTheme.colorScheme.primary,
                                 style = MaterialTheme.typography.labelLarge)
                        } else if (found.registers) {
                            Text(words.registerFoundLabel, color = MaterialTheme.colorScheme.primary,
                                 style = MaterialTheme.typography.labelLarge)
                        }
                    },
                    // As on iOS, the row in use is selected to the screen reader.
                    modifier = Modifier.semantics { selected = found.inUse }.let {
                        if (found.registers) it.clickable(enabled = enabled) { register(found.host) } else it
                    },
                )
            }
        }
        Footnote(footer)
    }
}

/**
 * The television's page, over the screens from its row in the settings, with the way back (`TVSettingsScreen` on iOS):
 * once one is added, how its link stands and what brings it back -- 登録する or 再接続 --, with what went wrong under
 * them; what it says of itself and 対応状況を調べる (機器の情報); its address (アドレス); the helper's registration
 * and version, where there is a helper to register with (番組表（ヘルパー）); and テレビを外す, which asks first. With none,
 * the way to add one by its address: a television is found by the search on the settings screen, and this is the way
 * in for one the search did not find. The sheet that adds a television or registers with it again, the helper's sheet and
 * テレビを外す's question are this page's. In the part's words, kept from the model's start
 * (`RecBridge.televisionWords`), over the settings' window, which the settings screen reads too.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TelevisionPage(check: () -> Unit, close: () -> Unit) {
    BackHandler(onBack = close)
    val part = RecBridge.settings.collectAsState().value?.television
    val words = RecBridge.televisionWords
    val scope = rememberCoroutineScope()
    // Once as the page is shown, at any width: 対応状況 goes over it and leaves it where it is (`RecorderScreen`).
    LaunchedEffect(Unit) { RecBridge.act { it.settings.openedTV() } }
    var sheet by remember { mutableStateOf<TVSheetRequest?>(null) }
    var helperSheet by remember { mutableStateOf<Long?>(null) }
    sheet?.let { request -> TVRegisterSheetView(request) { sheet = null } }
    helperSheet?.let { key -> HelperRegisterSheetView(key) { helperSheet = null } }
    if (part?.asksToRemove == true) {
        val closeQuestion = { scope.launch { RecBridge.act { it.settings.removalClosed() } } }
        AlertDialog(onDismissRequest = { closeQuestion() },
                    title = { Text(words.removalQuestion) }, text = { Text(part.removalMessage) },
                    confirmButton = {
                        TextButton(onClick = { scope.launch { RecBridge.act { it.settings.confirmRemovingTV() } } }) {
                            Text(words.confirmRemovingLabel, color = MaterialTheme.colorScheme.error)
                        }
                    },
                    dismissButton = { TextButton(onClick = { closeQuestion() }) { Text(words.cancelRemovingLabel) } })
    }
    Scaffold(modifier = Modifier.testTag("settings-tv-page"), topBar = {
        TopAppBar(title = { Text(words.heading) },
                  navigationIcon = { IconButton(onClick = close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "戻る") } })
    }) { padding ->
        val shown = part ?: return@Scaffold
        LazyColumn(Modifier.padding(padding).fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            if (!shown.added) {
                item {
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { sheet = TVSheetRequest("", connectAtOnce = false, again = false) }) {
                            Text(words.addLabel)
                        }
                        Footnote(shown.noTelevisionFooter)
                    }
                }
            } else {
                if (shown.standing.isNotEmpty()) item { FactItem(Fact(words.standingLabel, shown.standing)) }
                if (shown.offersRegistering || shown.offersReconnect) item {
                    val inset = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                    if (shown.offersRegistering) {
                        FilledTonalButton(onClick = { sheet = TVSheetRequest("", connectAtOnce = false, again = true) },
                                          modifier = inset) { Text(words.registerLabel) }
                    } else {
                        FilledTonalButton(onClick = { scope.launch { RecBridge.act { it.settings.reconnectTV() } } },
                                          enabled = !shown.reconnectHeld, modifier = inset) { Text(words.reconnectLabel) }
                    }
                }
                // Why 外す left the television in place, above what went wrong with the television: both when both stand.
                if (shown.footer.isNotEmpty()) item { ErrorLine(shown.footer) }

                item { SettingsHeading(words.factsHeading) }
                items(shown.facts) { FactItem(it) }
                item {
                    ListItem(headlineContent = { Text(words.capabilitiesLabel) },
                             trailingContent = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null) },
                             modifier = Modifier.clickable(onClick = check))
                }

                item { SettingsHeading(words.linkHeading) }
                item { FactItem(Fact(words.hostLabel, shown.host)) }

                if (shown.offersTheHelper) {
                    item { SettingsHeading(words.helperLabel) }
                    item { FactItem(Fact(words.helperRegistrationLabel, shown.helperShown)) }
                    if (shown.helperVersion.isNotEmpty()) {
                        item { FactItem(Fact(words.helperVersionLabel, shown.helperVersion)) }
                    }
                    item {
                        val inset = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)
                        if (shown.helperRegistered) {
                            OutlinedButton(onClick = { scope.launch { RecBridge.act { it.settings.forgetHelper() } } },
                                           colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
                                           modifier = inset) {
                                Text(words.forgetHelperLabel)
                            }
                        } else {
                            OutlinedButton(onClick = { helperSheet = System.nanoTime() }, modifier = inset) {
                                Text(words.registerHelperLabel)
                            }
                        }
                    }
                }

                item { HorizontalDivider(Modifier.padding(vertical = 8.dp)) }
                item {
                    OutlinedButton(onClick = { scope.launch { RecBridge.act { it.settings.removeTV() } } }, enabled = !shown.removeHeld,
                                   colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error),
                                   modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                        Text(words.removeLabel)
                    }
                }
            }
        }
    }
}

/**
 * What the television says it speaks, for the reader to copy and send on when the app does not work with it. Nothing
 * on the television changes. What it is and what it can do are rows, as the device words them, what it can do with
 * what that goes by under it; the copy takes the whole text, the detail the rows leave out with it. In the page's words as the model words them, kept from its start. Opened
 * from the television's page, which is gone back to.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CapabilitiesPage(close: () -> Unit) {
    BackHandler(onBack = close)
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val words = RecBridge.televisionWords
    var reading by remember { mutableStateOf(false) }
    var report by remember { mutableStateOf<CapabilitiesText?>(null) }
    Scaffold(topBar = {
        TopAppBar(title = { Text(words.capabilitiesTitle) },
                  navigationIcon = { IconButton(onClick = close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "戻る") } })
    }) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            item {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Button(onClick = {
                        reading = true
                        scope.launch {
                            report = RecBridge.tvCapabilities()
                            reading = false
                        }
                    }, enabled = !reading) { Text(words.capabilitiesCheckLabel) }
                    Footnote(words.capabilitiesFooter)
                }
            }
            if (reading) {
                item {
                    Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
            } else report?.let { said ->
                item {
                    OutlinedButton(onClick = { clipboard.setText(AnnotatedString(said.text)) },
                                   modifier = Modifier.padding(horizontal = 16.dp)) {
                        Icon(Icons.Outlined.ContentCopy, contentDescription = null, Modifier.size(18.dp))
                        Text("  " + words.capabilitiesCopyLabel)
                    }
                }
                items(said.about) { FactItem(it) }
                item { HorizontalDivider(Modifier.padding(vertical = 8.dp)) }
                items(said.summary) { line ->
                    ListItem(headlineContent = { Text(line.label) },
                             supportingContent = if (line.note.isNotEmpty()) ({ Text(line.note) }) else null,
                             trailingContent = { Text(line.value) })
                }
            }
        }
    }
}
