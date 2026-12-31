package jp.hiroaki.bdbridge

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.os.Handler
import android.os.Looper
import java.util.concurrent.CompletableFuture
import jp.hiroaki.bdbridge.bridge.AndroidBridge
import jp.hiroaki.bdbridge.bridge.ByTimeSheetWindow
import jp.hiroaki.bdbridge.bridge.ChannelsWindow
import jp.hiroaki.bdbridge.bridge.ConditionFormWindow
import jp.hiroaki.bdbridge.bridge.ConditionsWindow
import jp.hiroaki.bdbridge.bridge.DevicesWindow
import jp.hiroaki.bdbridge.bridge.DuplicatesWindow
import jp.hiroaki.bdbridge.bridge.GroupWindow
import jp.hiroaki.bdbridge.bridge.GuideWindow
import jp.hiroaki.bdbridge.bridge.HelperRegisterWindow
import jp.hiroaki.bdbridge.bridge.JobWindow
import jp.hiroaki.bdbridge.bridge.NightRun
import jp.hiroaki.bdbridge.bridge.ProgrammeSheetWindow
import jp.hiroaki.bdbridge.bridge.RecBridgeApp
import jp.hiroaki.bdbridge.bridge.RecordingsWindow
import jp.hiroaki.bdbridge.bridge.RemoteOfferWindow
import jp.hiroaki.bdbridge.bridge.RemoteWindow
import jp.hiroaki.bdbridge.bridge.ReservationSheetWindow
import jp.hiroaki.bdbridge.bridge.ReservationsWindow
import jp.hiroaki.bdbridge.bridge.ScreenListener
import jp.hiroaki.bdbridge.bridge.SearchWindow
import jp.hiroaki.bdbridge.bridge.SettingsWindow
import jp.hiroaki.bdbridge.bridge.StripWindow
import jp.hiroaki.bdbridge.bridge.TVRegisterWindow
import jp.hiroaki.bdbridge.bridge.TitleSheetWindow
import jp.hiroaki.bdbridge.shown.ByTimeSheetScreen
import jp.hiroaki.bdbridge.shown.CapabilitiesText
import jp.hiroaki.bdbridge.shown.ChannelsScreen
import jp.hiroaki.bdbridge.shown.ConditionForm
import jp.hiroaki.bdbridge.shown.ConditionsScreen
import jp.hiroaki.bdbridge.shown.ConditionsWordsText
import jp.hiroaki.bdbridge.shown.DevicesScreen
import jp.hiroaki.bdbridge.shown.DisclaimerText
import jp.hiroaki.bdbridge.shown.DuplicatesScreen
import jp.hiroaki.bdbridge.shown.GroupScreen
import jp.hiroaki.bdbridge.shown.GuideScreen
import jp.hiroaki.bdbridge.shown.GuideWordsText
import jp.hiroaki.bdbridge.shown.HelperRegisterScreen
import jp.hiroaki.bdbridge.shown.JobBar
import jp.hiroaki.bdbridge.shown.ListWordsText
import jp.hiroaki.bdbridge.shown.ProgrammeSheetScreen
import jp.hiroaki.bdbridge.shown.RecordingsScreen
import jp.hiroaki.bdbridge.shown.RecordingsWordsText
import jp.hiroaki.bdbridge.shown.RemoteOffer
import jp.hiroaki.bdbridge.shown.RemoteScreen
import jp.hiroaki.bdbridge.shown.ReservationSheetScreen
import jp.hiroaki.bdbridge.shown.ReservationsScreen
import jp.hiroaki.bdbridge.shown.SearchScreen
import jp.hiroaki.bdbridge.shown.SettingsScreen
import jp.hiroaki.bdbridge.shown.SettingsWordsText
import jp.hiroaki.bdbridge.shown.SheetWordsText
import jp.hiroaki.bdbridge.shown.StripLine
import jp.hiroaki.bdbridge.shown.TVRegisterScreen
import jp.hiroaki.bdbridge.shown.TabWordsText
import jp.hiroaki.bdbridge.shown.TelevisionWordsText
import jp.hiroaki.bdbridge.shown.TitleSheetScreen
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.future.await
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.swift.swiftkit.core.SwiftArena

/** Where what Swift hands over is kept until nothing here holds it. */
private val arena: SwiftArena = SwiftArena.ofAuto()

/**
 * The app's model (core/Sources/AndroidBridge), one for the process as the iOS app has one, and what its screens
 * show. Each window says when what it shows has changed; it is read again then, turned into the values below off the
 * main thread, and put where Compose reads it. What the reader does goes to the window as a suspending call.
 */
object RecBridge {
    private val scope = MainScope()
    private val opened = CompletableDeferred<Windows>()
    private var opening = false

    class Windows(
        val app: RecBridgeApp, val devices: DevicesWindow, val guide: GuideWindow,
        val reservations: ReservationsWindow, val recordings: RecordingsWindow, val strip: StripWindow,
        val sheetStrip: StripWindow,
        val settings: SettingsWindow, val search: SearchWindow, val job: JobWindow, val duplicates: DuplicatesWindow,
        val remoteOffer: RemoteOfferWindow,
    )

    private val _devices = MutableStateFlow<DevicesScreen?>(null)
    private val _guide = MutableStateFlow<GuideScreen?>(null)
    private val _reservations = MutableStateFlow<ReservationsScreen?>(null)
    private val _recordings = MutableStateFlow<RecordingsScreen?>(null)
    private val _strip = MutableStateFlow<StripLine?>(null)
    private val _sheetStrip = MutableStateFlow<StripLine?>(null)
    private val _settings = MutableStateFlow<SettingsScreen?>(null)
    private val _search = MutableStateFlow<SearchScreen?>(null)
    private val _job = MutableStateFlow<JobBar?>(null)
    private val _duplicates = MutableStateFlow<DuplicatesScreen?>(null)
    private val _remoteOffer = MutableStateFlow<RemoteOffer?>(null)
    val devices: StateFlow<DevicesScreen?> = _devices
    val guide: StateFlow<GuideScreen?> = _guide
    val reservations: StateFlow<ReservationsScreen?> = _reservations
    val recordings: StateFlow<RecordingsScreen?> = _recordings
    val strip: StateFlow<StripLine?> = _strip
    val sheetStrip: StateFlow<StripLine?> = _sheetStrip
    val settings: StateFlow<SettingsScreen?> = _settings
    val search: StateFlow<SearchScreen?> = _search
    val job: StateFlow<JobBar?> = _job
    val duplicates: StateFlow<DuplicatesScreen?> = _duplicates
    /** The remote's round button on each tab's screen: whether it is offered, and its name. */
    val remoteOffer: StateFlow<RemoteOffer?> = _remoteOffer

    /**
     * Runs `work` where nothing a screen does cancels it: for what has to finish whatever becomes of the screen that
     * asked, as a sheet's window opened for a sheet already closed is closed in turn.
     */
    fun launch(work: suspend () -> Unit) {
        scope.launch { work() }
    }

    /** Whether the model has been asked to open in this process. */
    val isOpen: Boolean get() = opening

    /**
     * The words the sheets say alike, as the model words them: kept as the model opens and before any window is read,
     * so a sheet -- always opened from a row a window has read -- has them from its first frame.
     */
    lateinit var sheetWords: SheetWordsText
        private set

    /**
     * The settings' words that never change, as the model words them, kept the same way: the tutorial and the guide
     * say some of them too, and the found recorders' card is drawn on both the tutorial and the settings.
     */
    lateinit var settingsWords: SettingsWordsText
        private set

    /**
     * The television's words that never change, as the model words them, kept the same way: its sheets are put up from
     * the settings, its page there, the tutorial and the strip's 登録, and its capabilities page from its page, each
     * with them from its first frame.
     */
    lateinit var televisionWords: TelevisionWordsText
        private set

    /**
     * The guide's words and the stations' screen's that never change, as the model words them, kept the same way: the
     * guide's rows, its menus and its empty states, and the stations' page, have them from their first frame.
     */
    lateinit var guideWords: GuideWordsText
        private set

    /** The names of the tabs, as the model words them, kept the same way. */
    lateinit var tabWords: TabWordsText
        private set

    /**
     * The words of the reservations' list and of the recordings' that never change, as the model words them, kept the
     * same way: the lists' rows, their menus and their swipes have them from their first frame.
     */
    lateinit var listWords: ListWordsText
        private set

    /**
     * The words of the bulk job's bar, of a programme's page and of the duplicates that never change, as the model
     * words them, kept the same way.
     */
    lateinit var recordingsWords: RecordingsWordsText
        private set

    /**
     * The words of the keyword conditions' page and of its form that never change, as the model words them, kept the
     * same way: the page's top bar has its title before the page is first read.
     */
    lateinit var conditionsWords: ConditionsWordsText
        private set

    /**
     * Opens the model the first time it is asked, with the app's folder and the folder of its that never leaves the
     * device -- no backup and no move to another device takes it -- where the television's registration is kept, and
     * starts it.
     */
    fun open(context: Context) {
        if (opening) return
        opening = true
        // Before anything of Swift's reads the television's registration: on the main thread, as the first call to
        // Swift in the process has to be (`night`).
        RecBridgeApp.sealsKeptFiles(KeystoreSealer)
        // At each start of the app, as the iOS app asks at each launch (Night.kt).
        scope.launch { Night.ask(context) }
        val files = context.filesDir.absolutePath
        val kept = context.noBackupFilesDir.absolutePath
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        // Said by the model's rule (`SettingsWords.version`). The Gradle file always names the version.
        val release = info.versionName ?: "?"
        val build = info.longVersionCode.toString()
        scope.launch {
            val app = call { RecBridgeApp.open(files, kept, release, build, arena) }
            sheetWords = SheetWordsText(app.sheetWords(arena), arena)
            settingsWords = SettingsWordsText(app.settingsWords(arena), arena)
            televisionWords = TelevisionWordsText(app.televisionWords(arena), arena)
            guideWords = GuideWordsText(app.guideWords(arena), arena)
            tabWords = TabWordsText(app.tabWords(arena), arena)
            listWords = ListWordsText(app.listWords(arena), arena)
            recordingsWords = RecordingsWordsText(app.recordingsWords(arena), arena)
            conditionsWords = ConditionsWordsText(app.conditionsWords(arena), arena)
            // Before the start, which seeds the demo's guide with its tiles when the demo is on.
            app.drawsTiles(Tiles)
            watchTheNetwork(context.applicationContext, app)
            val windows = Windows(app, call { app.devices(arena) }, app.guide(arena), call { app.reservations(arena) },
                                  call { app.recordings(arena) }, app.strip(arena), app.sheetStrip(arena),
                                  call { app.settings(arena) },
                                  call { app.search(arena) }, app.job(arena), call { app.duplicates(arena) },
                                  app.remoteOffer(arena))
            watch({ windows.devices.observe(it) },
                  { DevicesScreen(call { windows.devices.read(arena) }, arena) }, _devices)
            watch({ windows.guide.observe(it) }, { GuideScreen(call { windows.guide.read(arena) }, arena) }, _guide)
            watch({ windows.reservations.observe(it) },
                  { ReservationsScreen(call { windows.reservations.read(arena) }, arena) }, _reservations)
            watch({ windows.recordings.observe(it) },
                  { RecordingsScreen(call { windows.recordings.read(arena) }, arena) }, _recordings)
            watch({ windows.strip.observe(it) }, { StripLine(call { windows.strip.read(arena) }, arena) }, _strip)
            watch({ windows.sheetStrip.observe(it) },
                  { StripLine(call { windows.sheetStrip.read(arena) }, arena) }, _sheetStrip)
            watch({ windows.settings.observe(it) },
                  { SettingsScreen(call { windows.settings.read(arena) }, arena) }, _settings)
            watch({ windows.search.observe(it) }, { SearchScreen(call { windows.search.read(arena) }, arena) }, _search)
            watch({ windows.job.observe(it) }, { JobBar(call { windows.job.read(arena) }, arena) }, _job)
            watch({ windows.duplicates.observe(it) },
                  { DuplicatesScreen(call { windows.duplicates.read(arena) }, arena) }, _duplicates)
            watch({ windows.remoteOffer.observe(it) },
                  { RemoteOffer(call { windows.remoteOffer.read(arena) }, arena) }, _remoteOffer)
            // The box starts with what the model has in it; nothing but the reader changes it after that.
            launch { searchField.follow(search.filterNotNull().first().query, 0) }
            launch { devices.collect { shown -> shown?.let { devicesHostField.follow(it.typedHost, it.hostSet) } } }
            launch {
                settings.collect { shown ->
                    shown ?: return@collect
                    hostField.follow(shown.typedHost, shown.hostSet)
                    macField.follow(shown.typedMac, shown.macSet)
                }
            }
            opened.complete(windows)
            call<Void> { app.start() }
        }
    }

    /**
     * Tells the model when the network under the device changes, as the iOS app's monitor does: an address coming or
     * going on the default network, or the default network lost. The model looks at the addresses itself. It lives as
     * the process does, as the model does, so it is never unregistered.
     */
    private fun watchTheNetwork(context: Context, app: RecBridgeApp) {
        try {
            val manager = context.getSystemService(ConnectivityManager::class.java)
            manager.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = told()
                override fun onLost(network: Network) = told()

                private fun told() {
                    try {
                        app.networkChanged()
                    } catch (_: Throwable) {
                    }
                }
            })
        } catch (_: Throwable) {
        }
    }

    /** The windows, once the model is open. */
    suspend fun windows(): Windows = opened.await()

    /**
     * The overnight run on the same two folders as the model (`NightRun`), for the worker (Night.kt), whether or not
     * the model is open in the process: the run reads and writes the model's defaults object either way.
     *
     * Made on the main thread. The first call to Swift in a process loads it, and Foundation takes the thread that
     * loads it for the main thread, whose run loop is the one that serves Swift's main queue (`MainQueue`): loaded
     * first on a worker's thread, in a process WorkManager started, nothing on the main actor would ever run.
     */
    internal suspend fun night(context: Context): NightRun = withContext(Dispatchers.Main) {
        // The run reads the television's registration and the helper's token, which are sealed (Kept.kt).
        RecBridgeApp.sealsKeptFiles(KeystoreSealer)
        NightRun.make(context.filesDir.absolutePath, context.noBackupFilesDir.absolutePath, arena)
    }

    /** Does what the reader asked of a window, keeping Swift's main queue running until it is done. */
    suspend fun act(operation: (Windows) -> CompletableFuture<*>) {
        val windows = windows()
        call<Any?> { operation(windows).thenApply { it } }
    }

    /** Asks a window for what it answers, the same way. */
    suspend fun <T> ask(operation: (Windows) -> CompletableFuture<T>): T {
        val windows = windows()
        return call { operation(windows) }
    }

    /**
     * The app has come into sight or gone out of it. The model is told in the order it happened, one change after the
     * other, as the iOS app tells it its scene's: told together, a quick leave and return could reach it the other
     * way round, and leave it thinking the app away while it is on screen.
     */
    fun onScreen(shown: Boolean) {
        MainQueue.onScreen(shown)
        sightings.trySend(shown)
    }

    private val sightings = Channel<Boolean>(Channel.UNLIMITED).also { changes ->
        scope.launch {
            for (shown in changes) {
                val app = windows().app
                call<Void> { app.activeChanged(shown) }
                if (shown) call<Void> { app.returnedToForeground() } else call<Void> { app.wentToBackground() }
            }
        }
    }

    /**
     * What the reader types into the settings' fields, and the presses that go by what was typed, sent to Swift one
     * after the other in the order they were made: sent each on its own, a later keystroke could reach Swift before an
     * earlier one, and a connect before the address it was pressed for. A press answers once begun, so nothing typed
     * after it waits for the connect.
     */
    private val typing = Channel<suspend (SettingsWindow) -> Unit>(Channel.UNLIMITED).also { operations ->
        scope.launch { for (operation in operations) operation(windows().settings) }
    }

    /**
     * One of the settings' fields as the reader sees it, kept here for as long as the model is, as the iOS screen keeps
     * its fields: a screen made again -- the field scrolled away and back, the settings left and come back to -- shows
     * what was typed, whether or not it has reached Swift yet. What is typed goes to Swift with the field's count it
     * was typed over (`SettingsScreen.hostSet`), and Swift drops a keystroke typed over a value the model has replaced
     * since; the field takes the model's value when that count moves.
     */
    class Field(private val send: (String, Long) -> Unit) {
        private val _text = MutableStateFlow("")
        val text: StateFlow<String> = _text
        /**
         * The same text where Compose reads it in the turn it was typed: a field drawn from the flow gets it a moment
         * later, which is enough to lose the letters an input method is still composing, as it composes kana.
         */
        var typed by mutableStateOf("")
            private set
        private var seen = -1L

        fun type(value: String) {
            typed = value
            _text.value = value
            send(value, seen)
        }

        internal fun follow(value: String, set: Long) {
            if (set == seen) return
            seen = set
            typed = value
            _text.value = value
        }
    }

    /**
     * The same for the address field of the place where a recorder is chosen, and the presses that go by what was typed
     * there.
     */
    private val devicesTyping = Channel<suspend (DevicesWindow) -> Unit>(Channel.UNLIMITED).also { operations ->
        scope.launch { for (operation in operations) operation(windows().devices) }
    }

    val devicesHostField = Field { text, seen ->
        devicesTyping.trySend { window -> call<Void> { window.typeHost(text, seen) } }
    }

    fun afterTypingInDevices(operation: (DevicesWindow) -> CompletableFuture<*>) {
        devicesTyping.trySend { window -> call<Any?> { operation(window).thenApply { it } } }
    }

    val hostField = Field { text, seen -> typing.trySend { window -> call<Void> { window.typeHost(text, seen) } } }
    val macField = Field { text, seen -> typing.trySend { window -> call<Void> { window.typeMac(text, seen) } } }

    /** A press of the settings that goes by what was typed: sent after every keystroke made before it. */
    fun afterTyping(operation: (SettingsWindow) -> CompletableFuture<*>) {
        typing.trySend { window -> call<Any?> { operation(window).thenApply { it } } }
    }

    /**
     * The recordings screen has come on or gone, told in the order it happened: while it is on, Swift waits for a
     * television's list that may still be coming, and a quick leave and return told the other way round would leave
     * it waiting for a screen that has gone, or not waiting for one that is there.
     */
    fun recordingsShown(on: Boolean) {
        recordingsSightings.trySend(on)
    }

    private val recordingsSightings = Channel<Boolean>(Channel.UNLIMITED).also { changes ->
        scope.launch {
            for (on in changes) {
                val recordings = windows().recordings
                call<Void> { recordings.shown(on) }
            }
        }
    }

    /**
     * What the reader does on the search screen -- the words typed, the scope and the genre picked -- and the
     * screen's coming on and going, sent to Swift one after the other in the order they happened: Swift searches and
     * reads for as long as the screen is on, by what is in the box and picked then.
     */
    private val searching = Channel<suspend (SearchWindow) -> Unit>(Channel.UNLIMITED).also { operations ->
        scope.launch { for (operation in operations) operation(windows().search) }
    }

    val searchField = Field { text, _ -> searching.trySend { window -> call<Void> { window.type(text) } } }

    fun searchScope(code: String) {
        searching.trySend { window -> call<Void> { window.chooseScope(code) } }
    }

    fun searchGenre(code: String) {
        searching.trySend { window -> call<Void> { window.chooseGenre(code) } }
    }

    fun searchShown(on: Boolean) {
        searching.trySend { window -> call<Void> { window.shown(on) } }
    }

    /**
     * The grid's scale as the reader leaves it -- a pinch ended, a zoom button pressed -- sent to Swift one after the
     * other in the order it was done: a press after a pinch steps from where the pinch left the scale.
     */
    private val scaling = Channel<suspend (GuideWindow) -> Unit>(Channel.UNLIMITED).also { operations ->
        scope.launch { for (operation in operations) operation(windows().guide) }
    }

    fun keepScale(scale: Double) = scaling.trySend { window -> call<Void> { window.keepScale(scale) } }.let {}

    fun zoom(growing: Boolean) = scaling.trySend { window -> call<Void> { window.zoom(growing) } }.let {}

    /**
     * Reads what a window shows each time it says it changed, one read at a time and only the latest: told twice while
     * a read is out, it reads once more after it. The job handed back ends the reading, for a sheet that closes.
     */
    private fun <T> watch(observe: (ScreenListener) -> Unit, read: suspend () -> T, into: MutableStateFlow<T?>): Job {
        val changes = Channel<Unit>(Channel.CONFLATED)
        observe(object : ScreenListener {
            override fun changed() {
                changes.trySend(Unit)
            }
        })
        return scope.launch {
            for (change in changes) into.value = withContext(Dispatchers.Default) { read() }
        }
    }

    /** The sheet of a programme on the day shown, opened: nil when the day no longer has it. */
    suspend fun openProgramme(id: String): ProgrammeSheetHandle? =
        ask { it.guide.open(id, arena) }.orElse(null)?.let { ProgrammeSheetHandle(it) }

    /** The sheet of a recording in the list, opened: nil when the list no longer has it. */
    suspend fun openRecording(id: String): TitleSheetHandle? =
        ask { it.recordings.open(id, arena) }.orElse(null)?.let { TitleSheetHandle(it) }

    /** The recorder's own keyword conditions (おまかせ・まる録), opened. */
    suspend fun openConditions(): ConditionsHandle = ConditionsHandle(ask { it.app.conditions(arena) })

    /** The page of a programme in まとめ, opened: nil when the list no longer has it. */
    suspend fun openGroup(id: String): GroupHandle? =
        ask { it.recordings.openGroup(id, arena) }.orElse(null)?.let { GroupHandle(it) }

    /** The sheet of a copy among the duplicates, opened: nil when no set has it any more. */
    suspend fun openCopy(id: String): TitleSheetHandle? =
        ask { it.duplicates.open(id, arena) }.orElse(null)?.let { TitleSheetHandle(it) }

    /** The sheet of a reservation in the list, opened: nil when the list no longer has it. */
    suspend fun openReservation(id: String): ReservationSheetHandle? =
        ask { it.reservations.open(id, arena) }.orElse(null)?.let { ReservationSheetHandle(it) }

    /** The sheets of what the search found, opened: nil when what was found has gone since. */
    suspend fun openFoundProgramme(id: String): ProgrammeSheetHandle? =
        ask { it.search.openProgramme(id, arena) }.orElse(null)?.let { ProgrammeSheetHandle(it) }

    suspend fun openFoundReservation(id: String): ReservationSheetHandle? =
        ask { it.search.openReservation(id, arena) }.orElse(null)?.let { ReservationSheetHandle(it) }

    suspend fun openFoundRecording(id: String): TitleSheetHandle? =
        ask { it.search.openRecording(id, arena) }.orElse(null)?.let { TitleSheetHandle(it) }

    /** Which stations the guide shows and in what order, opened at the broadcasting type the guide is on. */
    suspend fun openChannels(): ChannelsHandle = ChannelsHandle(ask { it.app.channels(arena) })

    /**
     * The sheet that adds a television at `host` -- a television a search found, going straight on to it, or an
     * address to type -- or registers with the one added again.
     */
    suspend fun openTVRegister(host: String, connectAtOnce: Boolean, again: Boolean): TVRegisterHandle =
        TVRegisterHandle(ask { it.app.registerTV(host, connectAtOnce, again, arena) })

    /** The same sheet, registering with the television added again: the strip's 登録 and its page's 登録する. */
    suspend fun openTVRegisterAgain(): TVRegisterHandle = TVRegisterHandle(ask { it.app.registerTVAgain(arena) })

    /** The sheet that registers with the helper on the television added. */
    suspend fun openHelperRegister(): HelperRegisterHandle = HelperRegisterHandle(ask { it.app.registerHelper(arena) })

    /** The sheet that reserves a station by time, with no programme of the guide behind it. */
    suspend fun openByTime(): ByTimeSheetHandle = ByTimeSheetHandle(ask { it.app.reserveByTime(arena) })

    /** The remote, opened from its round button: one opening of it, with a window of its own until it closes. */
    suspend fun openRemote(): RemoteHandle = RemoteHandle(ask { it.app.remote(arena) })

    /** 対応状況を調べる: what the television added says it speaks, as rows to show and the whole as text to copy. */
    suspend fun tvCapabilities(): CapabilitiesText =
        CapabilitiesText(ask { it.settings.tvCapabilities(arena) }, arena)

    /** ご利用上の注意, as the model words it. */
    suspend fun disclaimer(): DisclaimerText = DisclaimerText(windows().settings.disclaimer(arena), arena)

    /** A sheet's window, read as the screens' are, until the sheet closes. */
    abstract class Sheet<T>(observe: (ScreenListener) -> Unit, read: suspend () -> T) {
        private val _shown = MutableStateFlow<T?>(null)
        val shown: StateFlow<T?> = _shown
        private val reading = watch(observe, read, _shown)

        /** The sheet has closed: nothing more is read, and the window follows nothing more for it. */
        fun close() {
            reading.cancel()
            scope.launch { ended() }
        }

        protected abstract suspend fun ended()
    }

    class ProgrammeSheetHandle(private val window: ProgrammeSheetWindow) :
        Sheet<ProgrammeSheetScreen>({ window.observe(it) },
                                    { ProgrammeSheetScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun chooseDevice(code: String) = call<Void> { window.chooseDevice(code) }.let {}
        suspend fun chooseDisk(code: String) = call<Void> { window.chooseDisk(code) }.let {}
        suspend fun chooseQuality(code: String) = call<Void> { window.chooseQuality(code) }.let {}
        suspend fun chooseRepeat(code: String) = call<Void> { window.chooseRepeat(code) }.let {}
        suspend fun reserve() = call<Void> { window.reserve() }.let {}
        suspend fun delete(device: String) = call<Void> { window.delete(device) }.let {}
        /** もう一度送る and 送信待ちの予約を削除: `recorder` or `tv` for a recording waiting, `viewing` for a viewing one. */
        suspend fun sendAgain(device: String) = call<Void> { window.sendAgain(device) }.let {}
        suspend fun deleteWaiting(device: String) = call<Void> { window.deleteWaiting(device) }.let {}
        /** テレビで見る: the television switched to the programme's station, or asked about first where in standby. */
        suspend fun watch() = call<Void> { window.watch() }.let {}
        /** 視聴予約する and 視聴予約を削除: each asks first, the sheet's one question. */
        suspend fun reserveToWatch() = call<Void> { window.reserveToWatch() }.let {}
        suspend fun deleteViewing() = call<Void> { window.deleteViewing() }.let {}
        /** The question's button that does something: 予約する, 削除する, それでも予約, or 電源を入れる before watching. */
        suspend fun act(key: String) = call<Void> { window.act(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
        /** 予約を変更する: the reservation's own sheet, over this one. */
        suspend fun change(device: String): ReservationSheetHandle? =
            call { window.change(device, arena) }.orElse(null)?.let { ReservationSheetHandle(it) }
        suspend fun changeClosed() = call<Void> { window.changeClosed() }.let {}
    }

    class TitleSheetHandle(private val window: TitleSheetWindow) :
        Sheet<TitleSheetScreen>({ window.observe(it) }, { TitleSheetScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun play(operation: String) = call<Void> { window.play(operation) }.let {}
        suspend fun powerOn() = call<Void> { window.powerOn() }.let {}
        suspend fun setProtected(on: Boolean) = call<Void> { window.setProtected(on) }.let {}
        suspend fun delete() = call<Void> { window.delete() }.let {}
        /** The question's button that does something: 削除する, or 電源を入れる before a television in standby plays. */
        suspend fun act(key: String) = call<Void> { window.act(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
    }

    /** The conditions' page: the list, a row's delete and its question, and the form for a new one. */
    class ConditionsHandle(private val window: ConditionsWindow) :
        Sheet<ConditionsScreen>({ window.observe(it) }, { ConditionsScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun load() = call<Void> { window.load() }.let {}
        suspend fun pullDown() = call<Void> { window.pullDown() }.let {}
        suspend fun delete(id: String) = call<Void> { window.delete(id) }.let {}
        suspend fun act(key: String) = call<Void> { window.act(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
        suspend fun newCondition(): ConditionFormHandle = ConditionFormHandle(call { window.newCondition(arena) })
    }

    /**
     * The form for a new condition. What is typed and picked goes to Swift one after the other in the order it was
     * done, and レコーダーに登録 after all of it, so that the condition sent is the one on screen.
     */
    class ConditionFormHandle(private val window: ConditionFormWindow) :
        Sheet<ConditionForm>({ window.observe(it) }, { ConditionForm(call { window.read(arena) }, arena) }) {
        private val inTurn = Channel<suspend () -> Unit>(Channel.UNLIMITED).also { operations ->
            scope.launch { for (operation in operations) operation() }
        }
        private fun later(operation: suspend () -> Unit) = inTurn.trySend(operation).let {}

        override suspend fun ended() {
            inTurn.send { call<Void> { window.closed() } }
            inTurn.close()
        }
        fun typeKeyword(id: String, text: String) = later { call<Void> { window.typeKeyword(id, text) } }
        fun typeExclusion(id: String, text: String) = later { call<Void> { window.typeExclusion(id, text) } }
        fun addKeyword() = later { call<Void> { window.addKeyword() } }
        fun addExclusion() = later { call<Void> { window.addExclusion() } }
        fun removeKeyword(id: String) = later { call<Void> { window.removeKeyword(id) } }
        fun removeExclusion(id: String) = later { call<Void> { window.removeExclusion(id) } }
        fun chooseLogic(code: String) = later { call<Void> { window.chooseLogic(code) } }
        fun chooseGenre(code: String) = later { call<Void> { window.chooseGenre(code) } }
        fun chooseSubGenre(code: String) = later { call<Void> { window.chooseSubGenre(code) } }
        fun chooseScope(code: String) = later { call<Void> { window.chooseScope(code) } }
        fun chooseTime(code: String) = later { call<Void> { window.chooseTime(code) } }
        fun chooseQuality(code: String) = later { call<Void> { window.chooseQuality(code) } }
        fun chooseDisk(code: String) = later { call<Void> { window.chooseDisk(code) } }
        fun register() = later { call<Void> { window.register() } }
        fun failureClosed() = later { call<Void> { window.failureClosed() } }
    }

    /** A programme's page: its recordings, the selection, and what is asked of them. */
    class GroupHandle(private val window: GroupWindow) :
        Sheet<GroupScreen>({ window.observe(it) }, { GroupScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun toggleSelecting() = call<Void> { window.toggleSelecting() }.let {}
        suspend fun toggle(id: String) = call<Void> { window.toggle(id) }.let {}
        suspend fun selectWhatCanBeDeleted() = call<Void> { window.selectWhatCanBeDeleted() }.let {}
        suspend fun selectNothing() = call<Void> { window.selectNothing() }.let {}
        suspend fun deleteChosen() = call<Void> { window.deleteChosen() }.let {}
        suspend fun protect(on: Boolean) = call<Void> { window.protect(on) }.let {}
        suspend fun protectAll(on: Boolean) = call<Void> { window.protectAll(on) }.let {}
        suspend fun delete(id: String) = call<Void> { window.delete(id) }.let {}
        suspend fun unprotect(id: String) = call<Void> { window.unprotect(id) }.let {}
        suspend fun act(key: String) = call<Void> { window.act(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
        /** The sheet of one of the programme's recordings, over the page. */
        suspend fun open(id: String): TitleSheetHandle? =
            call { window.open(id, arena) }.orElse(null)?.let { TitleSheetHandle(it) }
    }

    class ChannelsHandle(private val window: ChannelsWindow) :
        Sheet<ChannelsScreen>({ window.observe(it) }, { ChannelsScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun choose(broadcasting: String) = call<Void> { window.choose(broadcasting) }.let {}
        suspend fun show(id: String, on: Boolean) = call<Void> { window.show(id, on) }.let {}
        /** Whether it was moved: refused for a list read again since the drag began. */
        suspend fun move(id: String, from: Int, to: Int): Boolean = call { window.move(id, from.toLong(), to.toLong()) }
        suspend fun reset() = call<Void> { window.reset() }.let {}
        suspend fun failureClosed() = call<Void> { window.failureClosed() }.let {}
    }

    /**
     * The television's sheet. What is typed and pressed goes to Swift one after the other in the order it was done, as
     * the settings' fields do: a press after the keystrokes it was pressed over, and the sheet's closing after them
     * all, so that no press reaches Swift after the sheet has gone -- a step begun then would go on to the
     * registration, and put a number on the television's panel for nobody. The PIN field takes the model's value when
     * the model has emptied it -- a PIN turned down -- and Swift drops what was typed over the value before.
     */
    class TVRegisterHandle(private val window: TVRegisterWindow) :
        Sheet<TVRegisterScreen>({ window.observe(it) }, { TVRegisterScreen(call { window.read(arena) }, arena) }) {
        private val inTurn = Channel<suspend () -> Unit>(Channel.UNLIMITED).also { operations ->
            scope.launch { for (operation in operations) operation() }
        }
        val pinField = Field { text, seen -> inTurn.trySend { call<Void> { window.typePIN(text, seen) } } }
        private val following = scope.launch {
            shown.collect { it?.let { screen -> pinField.follow(screen.pin, screen.pinSet) } }
        }

        override suspend fun ended() {
            following.cancel()
            inTurn.send { call<Void> { window.closed() } }
            inTurn.close()
        }
        fun appeared() = inTurn.trySend { call<Void> { window.appeared() } }.let {}
        fun typeHost(text: String) = inTurn.trySend { call<Void> { window.typeHost(text) } }.let {}
        fun press() = inTurn.trySend { call<Void> { window.press() } }.let {}
    }

    /** The helper's sheet, its keystrokes, its press and its closing in the order they were made. */
    class HelperRegisterHandle(private val window: HelperRegisterWindow) :
        Sheet<HelperRegisterScreen>({ window.observe(it) },
                                    { HelperRegisterScreen(call { window.read(arena) }, arena) }) {
        private val inTurn = Channel<suspend () -> Unit>(Channel.UNLIMITED).also { operations ->
            scope.launch { for (operation in operations) operation() }
        }

        override suspend fun ended() {
            inTurn.send { call<Void> { window.closed() } }
            inTurn.close()
        }
        fun typeCode(text: String) = inTurn.trySend { call<Void> { window.typeCode(text) } }.let {}
        fun press() = inTurn.trySend { call<Void> { window.press() } }.let {}
    }

    /**
     * The remote. What is chosen and pressed goes to Swift one after the other in the order it was done, and its closing
     * after them all: the presses are sent to the device in the order they were made, and 電源を入れる and the
     * question's closing, either way round, reach the state as the reader answered.
     */
    class RemoteHandle(private val window: RemoteWindow) :
        Sheet<RemoteScreen>({ window.observe(it) }, { RemoteScreen(call { window.read(arena) }, arena) }) {
        private val inTurn = Channel<suspend () -> Unit>(Channel.UNLIMITED).also { operations ->
            scope.launch { for (operation in operations) operation() }
        }
        private fun later(operation: suspend () -> Unit) = inTurn.trySend(operation).let {}

        override suspend fun ended() {
            inTurn.send { call<Void> { window.closed() } }
            inTurn.close()
        }
        fun choose(device: String) = later { call<Void> { window.choose(device) } }
        fun turnTo(page: String) = later { call<Void> { window.turnTo(page) } }
        fun press(id: String) = later { call<Void> { window.press(id) } }
        fun confirmSwitchOn() = later { call<Void> { window.confirmSwitchOn() } }
        fun askClosed() = later { call<Void> { window.askClosed() } }
    }

    class ReservationSheetHandle(private val window: ReservationSheetWindow) :
        Sheet<ReservationSheetScreen>({ window.observe(it) },
                                      { ReservationSheetScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun chooseQuality(code: String) = call<Void> { window.chooseQuality(code) }.let {}
        suspend fun chooseRepeat(code: String) = call<Void> { window.chooseRepeat(code) }.let {}
        suspend fun chooseDisk(code: String) = call<Void> { window.chooseDisk(code) }.let {}
        /** The start and the end of one made by its times: a day as the date picker names it, and times of day. */
        suspend fun chooseStartDay(dayMillis: Long) = call<Void> { window.chooseStartDay(dayMillis) }.let {}
        suspend fun chooseStartTime(hour: Long, minute: Long) = call<Void> { window.chooseStartTime(hour, minute) }.let {}
        suspend fun chooseEnd(hour: Long, minute: Long) = call<Void> { window.chooseEnd(hour, minute) }.let {}
        suspend fun sendTheChange() = call<Void> { window.sendTheChange() }.let {}
        suspend fun delete() = call<Void> { window.delete() }.let {}
        suspend fun confirmDelete(key: String) = call<Void> { window.confirmDelete(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
    }

    /** The sheet that reserves by time. Its times are picked as on a reservation's sheet. */
    class ByTimeSheetHandle(private val window: ByTimeSheetWindow) :
        Sheet<ByTimeSheetScreen>({ window.observe(it) }, { ByTimeSheetScreen(call { window.read(arena) }, arena) }) {
        override suspend fun ended() = call<Void> { window.closed() }.let {}
        suspend fun chooseDevice(code: String) = call<Void> { window.chooseDevice(code) }.let {}
        suspend fun chooseBroadcasting(code: String) = call<Void> { window.chooseBroadcasting(code) }.let {}
        suspend fun chooseStation(code: String) = call<Void> { window.chooseStation(code) }.let {}
        suspend fun chooseStartDay(dayMillis: Long) = call<Void> { window.chooseStartDay(dayMillis) }.let {}
        suspend fun chooseStartTime(hour: Long, minute: Long) = call<Void> { window.chooseStartTime(hour, minute) }.let {}
        suspend fun chooseEnd(hour: Long, minute: Long) = call<Void> { window.chooseEnd(hour, minute) }.let {}
        suspend fun chooseRepeat(code: String) = call<Void> { window.chooseRepeat(code) }.let {}
        suspend fun chooseQuality(code: String) = call<Void> { window.chooseQuality(code) }.let {}
        suspend fun chooseDisk(code: String) = call<Void> { window.chooseDisk(code) }.let {}
        suspend fun reserve() = call<Void> { window.reserve() }.let {}
        /** The question's button that does something: 予約する, or それでも予約 over what it overlaps. */
        suspend fun act(key: String) = call<Void> { window.act(key) }.let {}
        suspend fun closeAsked(key: String) = call<Void> { window.closeAsked(key) }.let {}
    }

    /**
     * A call to Swift, counted for as long as Swift is at it: a screen that stops waiting, closed or keyed anew, does
     * not stop the operation, which goes on in the model as it does on iOS, and the main queue is run until it is done.
     */
    internal suspend fun <T> call(start: () -> CompletableFuture<T>): T {
        MainQueue.calling(true)
        try {
            val answer = start()
            return withContext(NonCancellable) { answer.await() }
        } finally {
            MainQueue.calling(false)
        }
    }
}

/**
 * Swift's main queue, which nothing else runs on Android, run from the main thread: much of RecorderKit, and the
 * app's model, are on Swift's main actor (core/Sources/AndroidBridge/MainQueue.swift). It runs while the app is on
 * screen, while a call to Swift is out, so that one made as the app goes out of sight -- the model told that it
 * has -- is answered, and while a step of a bulk job is held, which is finished though the app has gone. Each run
 * takes what has come since the last and returns at once; one comes every frame or so.
 */
private object MainQueue {
    private val mainThread = Handler(Looper.getMainLooper())
    private var shown = false
    private var calls = 0
    private var running = false
    private val runner = object : Runnable {
        override fun run() {
            // What it answers: a step of a bulk job is in hand, to be finished though the app has left the screen.
            val held = AndroidBridge.runWhatWaitsOnTheMainQueue()
            if (shown || calls > 0 || held) mainThread.postDelayed(this, 16) else running = false
        }
    }

    fun onScreen(on: Boolean) = mainThread.post {
        shown = on
        keepRunning()
    }

    fun calling(started: Boolean) = mainThread.post {
        calls += if (started) 1 else -1
        keepRunning()
    }

    private fun keepRunning() {
        if (running || !(shown || calls > 0)) return
        running = true
        mainThread.post(runner)
    }
}
