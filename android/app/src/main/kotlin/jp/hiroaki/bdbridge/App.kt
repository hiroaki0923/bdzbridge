package jp.hiroaki.bdbridge

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.clearAndSetSemantics
import jp.hiroaki.bdbridge.shown.GroupRow
import jp.hiroaki.bdbridge.shown.TabWordsText
import kotlinx.coroutines.launch

/**
 * The app: where a recorder is chosen, over the guide, the reservations and the recordings. The place to choose opens
 * by itself while nothing is set up, as the app starts, as the iOS app's tutorial does, and closes once a recorder
 * chosen there answers.
 */
@Composable
fun App() {
    val devices by RecBridge.devices.collectAsState()
    val shown = devices ?: return Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator()
    }
    // Decided once, as the iOS app decides it, so that leaving the demo started with does not open it.
    var choosing by rememberSaveable { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(Unit) { if (choosing == null) choosing = shown.welcomes }
    val scope = rememberCoroutineScope()
    val close = {
        choosing = false
        scope.launch { RecBridge.act { it.devices.closed() } }
        Unit
    }
    if (choosing ?: shown.welcomes) DevicesView(shown, close) else RecorderScreen { choosing = true }
}

/** The screens the navigation goes between, as the iOS app's tabs, named as the model names them (`RecBridge.tabWords`). */
enum class Destination(
    private val named: (TabWordsText) -> String, val icon: ImageVector, val selectedIcon: ImageVector,
) {
    Guide({ it.guide }, Icons.Outlined.GridView, Icons.Filled.GridView),
    Search({ it.search }, Icons.Outlined.Search, Icons.Filled.Search),
    Reservations({ it.reservations }, Icons.Outlined.Schedule, Icons.Filled.Schedule),
    Recordings({ it.recordings }, Icons.Outlined.VideoLibrary, Icons.Filled.VideoLibrary),
    Settings({ it.settings }, Icons.Outlined.Settings, Icons.Filled.Settings);

    val label: String get() = named(RecBridge.tabWords)
}

/**
 * A page over the destinations, with the way back: the stations' settings, ご利用上の注意, the recorder's page and the
 * television's in the settings, the television's 対応状況 from its page, the recorder's own keyword conditions, and the
 * tutorial's steps again.
 */
enum class Page { Channels, Disclaimer, Recorder, Television, Capabilities, Conditions, Setup }

/**
 * The destinations, with Material's navigation for the width: a bar along the foot of a phone, a rail down the side
 * of anything wider (600 dp, Material's medium width). Each screen has its own top app bar, and all but the settings
 * the strip under it, as on iOS. A page opened from one of them goes over the whole, the navigation and all. From
 * 840 dp the guide, the search, the reservations and the recordings show what is opened from their lists beside them
 * (`ListAndDetail`).
 */
@Composable
fun RecorderScreen(search: () -> Unit) {
    var page by rememberSaveable { mutableStateOf<Page?>(null) }
    // A programme of the recordings' まとめ, whose page goes over the whole as the others do: under it, the navigation
    // would take the reader away from a page whose request is still out.
    var group by remember { mutableStateOf<GroupRow?>(null) }
    Box(Modifier.fillMaxSize()) {
        Box(if (page != null || group != null) Modifier.clearAndSetSemantics {} else Modifier) {
            Destinations(search, { page = it }) { group = it }
        }
        when (page) {
            Page.Channels -> ChannelsPage { page = null }
            Page.Disclaimer -> DisclaimerPage { page = null }
            Page.Recorder -> RecorderPage { page = null }
            // 対応状況 goes over the television's page, which stays as the reader left it, out of reach until it is
            // gone back to.
            Page.Television, Page.Capabilities -> {
                Box(if (page == Page.Capabilities) Modifier.clearAndSetSemantics {} else Modifier) {
                    TelevisionPage(check = { page = Page.Capabilities }) { page = null }
                }
                if (page == Page.Capabilities) CapabilitiesPage { page = Page.Television }
            }
            Page.Conditions -> ConditionsPage { page = null }
            Page.Setup -> SetupPage { page = null }
            null -> {}
        }
        group?.let { programme -> GroupPage(programme) { group = null } }
        // A strip's 登録 sheet, here whichever strip put it up (`StripRegister`), and gone with this screen.
        StripRegister.request?.let { request -> TVRegisterSheetView(request) { StripRegister.request = null } }
        DisposableEffect(Unit) { onDispose { StripRegister.request = null } }
    }
}

@Composable
private fun Destinations(search: () -> Unit, open: (Page) -> Unit, openGroup: (GroupRow) -> Unit) {
    val scope = rememberCoroutineScope()
    var destination by rememberSaveable { mutableStateOf(Destination.Guide) }
    val select = { chosen: Destination ->
        // Not while what is open beside a list is held: the screen going would take it, and the answer to its
        // request, with it (`PaneHold`).
        if (!PaneHold.held) {
            // The guide, chosen while it is showing, goes back to what is on now, as on iOS.
            if (chosen == destination && chosen == Destination.Guide) {
                scope.launch { RecBridge.act { it.guide.goToNow() } }
            }
            destination = chosen
        }
    }
    val latestOpen by rememberUpdatedState(open)
    val latestSearch by rememberUpdatedState(search)
    val latestOpenGroup by rememberUpdatedState(openGroup)
    // Moved, not made again, when the width crosses 600 dp and the navigation changes from a bar to a rail, as it does
    // when most phones are turned: what the screen holds -- what is open, where its lists are scrolled -- is kept in
    // its composition.
    val screen = remember { movableContentOf {
        when (destination) {
            Destination.Guide -> GuideView(latestSearch) { latestOpen(Page.Channels) }
            Destination.Search -> SearchView()
            Destination.Reservations -> ReservationsView(latestSearch) { latestOpen(Page.Conditions) }
            Destination.Recordings -> RecordingsView(latestSearch, latestOpenGroup)
            Destination.Settings -> SettingsView(
                { latestOpen(Page.Recorder) }, { latestOpen(Page.Television) }, { latestOpen(Page.Channels) },
                { latestOpen(Page.Disclaimer) }, { latestOpen(Page.Setup) },
            )
        }
    } }
    if (LocalConfiguration.current.screenWidthDp >= 600) {
        Row(Modifier.fillMaxSize()) {
            Refused {
                NavigationRail {
                    for (each in Destination.entries) {
                        NavigationRailItem(selected = destination == each, onClick = { select(each) }, icon = {
                            Icon(if (destination == each) each.selectedIcon else each.icon, contentDescription = null)
                        }, label = { Text(each.label) })
                    }
                }
            }
            Box(Modifier.weight(1f)) { screen() }
        }
    } else {
        Scaffold(contentWindowInsets = WindowInsets(0), bottomBar = {
            NavigationBar {
                for (each in Destination.entries) {
                    NavigationBarItem(selected = destination == each, onClick = { select(each) },
                                      icon = { Icon(if (destination == each) each.selectedIcon else each.icon, contentDescription = null) },
                                      label = { Text(each.label) })
                }
            }
        }) { padding ->
            Box(Modifier.padding(padding).consumeWindowInsets(padding)) { screen() }
        }
    }
}

/**
 * The place where a recorder is chosen, with its steps, opened again from the settings: over the whole as the other
 * pages are, so that the settings are where the reader left them when it closes.
 */
@Composable
private fun SetupPage(back: () -> Unit) {
    val shown = RecBridge.devices.collectAsState().value ?: return
    val scope = rememberCoroutineScope()
    DevicesView(shown) {
        back()
        scope.launch { RecBridge.act { it.devices.closed() } }
    }
}
