package jp.hiroaki.bdbridge

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.os.Handler
import android.os.Looper
import java.util.concurrent.CompletableFuture
import jp.hiroaki.bdbridge.bridge.AndroidBridge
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
import jp.hiroaki.bdbridge.shown.Asked
import jp.hiroaki.bdbridge.shown.ConditionForm
import jp.hiroaki.bdbridge.shown.ConditionsScreen
import jp.hiroaki.bdbridge.shown.ConditionsWordsText
import jp.hiroaki.bdbridge.shown.DuplicatesScreen
import jp.hiroaki.bdbridge.shown.GroupScreen
import jp.hiroaki.bdbridge.shown.GuideScreen
import jp.hiroaki.bdbridge.shown.GuideWordsText
import jp.hiroaki.bdbridge.shown.JobBar
import jp.hiroaki.bdbridge.shown.Labelled
import jp.hiroaki.bdbridge.shown.ListWordsText
import jp.hiroaki.bdbridge.shown.NoRecorder
import jp.hiroaki.bdbridge.shown.ProgrammeSheetScreen
import jp.hiroaki.bdbridge.shown.RecordingRow
import jp.hiroaki.bdbridge.shown.RecordingsScreen
import jp.hiroaki.bdbridge.shown.RecordingsWordsText
import jp.hiroaki.bdbridge.shown.ReservationRow
import jp.hiroaki.bdbridge.shown.ReservationSheetScreen
import jp.hiroaki.bdbridge.shown.ReservationsScreen
import jp.hiroaki.bdbridge.shown.SearchScreen
import jp.hiroaki.bdbridge.shown.SheetWordsText
import jp.hiroaki.bdbridge.shown.StationLogo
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

    private val _devices = MutableStateFlow<Devices?>(null)
    private val _guide = MutableStateFlow<GuideScreen?>(null)
    private val _reservations = MutableStateFlow<ReservationsScreen?>(null)
    private val _recordings = MutableStateFlow<RecordingsScreen?>(null)
    private val _strip = MutableStateFlow<Strip?>(null)
    private val _sheetStrip = MutableStateFlow<Strip?>(null)
    private val _settings = MutableStateFlow<Settings?>(null)
    private val _search = MutableStateFlow<SearchScreen?>(null)
    private val _job = MutableStateFlow<JobBar?>(null)
    private val _duplicates = MutableStateFlow<DuplicatesScreen?>(null)
    private val _remoteOffer = MutableStateFlow<RemoteOffer?>(null)
    val devices: StateFlow<Devices?> = _devices
    val guide: StateFlow<GuideScreen?> = _guide
    val reservations: StateFlow<ReservationsScreen?> = _reservations
    val recordings: StateFlow<RecordingsScreen?> = _recordings
    val strip: StateFlow<Strip?> = _strip
    val sheetStrip: StateFlow<Strip?> = _sheetStrip
    val settings: StateFlow<Settings?> = _settings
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
    lateinit var settingsWords: SettingsWords
        private set

    /**
     * The television's words that never change, as the model words them, kept the same way: its sheets are put up from
     * the settings, its page there, the tutorial and the strip's 登録, and its capabilities page from its page, each
     * with them from its first frame.
     */
    lateinit var televisionWords: TelevisionWords
        private set

    /**
     * The guide's words and the stations' screen's that never change, as the model words them, kept the same way: the
     * guide's rows, its menus and its empty states, and the stations' page, have them from their first frame.
     */
    lateinit var guideWords: GuideWordsText
        private set

    /** The names of the tabs, as the model words them, kept the same way. */
    lateinit var tabWords: TabWords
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
            settingsWords = SettingsWords(app.settingsWords(arena))
            televisionWords = TelevisionWords(app.televisionWords(arena))
            guideWords = GuideWordsText(app.guideWords(arena), arena)
            tabWords = TabWords(app.tabWords(arena))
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
            watch({ windows.devices.observe(it) }, { Devices(call { windows.devices.read(arena) }) }, _devices)
            watch({ windows.guide.observe(it) }, { GuideScreen(call { windows.guide.read(arena) }, arena) }, _guide)
            watch({ windows.reservations.observe(it) },
                  { ReservationsScreen(call { windows.reservations.read(arena) }, arena) }, _reservations)
            watch({ windows.recordings.observe(it) },
                  { RecordingsScreen(call { windows.recordings.read(arena) }, arena) }, _recordings)
            watch({ windows.strip.observe(it) }, { Strip(call { windows.strip.read(arena) }) }, _strip)
            watch({ windows.sheetStrip.observe(it) }, { Strip(call { windows.sheetStrip.read(arena) }) }, _sheetStrip)
            watch({ windows.settings.observe(it) }, { Settings(call { windows.settings.read(arena) }) }, _settings)
            watch({ windows.search.observe(it) }, { SearchScreen(call { windows.search.read(arena) }, arena) }, _search)
            watch({ windows.job.observe(it) }, { JobBar(call { windows.job.read(arena) }, arena) }, _job)
            watch({ windows.duplicates.observe(it) },
                  { DuplicatesScreen(call { windows.duplicates.read(arena) }, arena) }, _duplicates)
            watch({ windows.remoteOffer.observe(it) }, { RemoteOffer(call { windows.remoteOffer.read(arena) }) }, _remoteOffer)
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
     * was typed over (`Settings.hostSet`), and Swift drops a keystroke typed over a value the model has replaced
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
     * What the reader does on the search screen -- the words typed, the scope picked -- and the screen's coming on and
     * going, sent to Swift one after the other in the order they happened: Swift searches and reads for as long as the
     * screen is on, by what is in the box and the scope then.
     */
    private val searching = Channel<suspend (SearchWindow) -> Unit>(Channel.UNLIMITED).also { operations ->
        scope.launch { for (operation in operations) operation(windows().search) }
    }

    val searchField = Field { text, _ -> searching.trySend { window -> call<Void> { window.type(text) } } }

    fun searchScope(code: String) {
        searching.trySend { window -> call<Void> { window.chooseScope(code) } }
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

    /** The remote, opened from its round button: one opening of it, with a window of its own until it closes. */
    suspend fun openRemote(): RemoteHandle = RemoteHandle(ask { it.app.remote(arena) })

    /** 対応状況を調べる: what the television added says it speaks, as rows to show and the whole as text to copy. */
    suspend fun tvCapabilities(): Capabilities = ask { it.settings.tvCapabilities(arena) }.let {
        val summary = it.getSummary(arena).map { line -> CapabilityLine(line.label, line.value, line.note) }
        Capabilities(facts(it.getAbout(arena)), summary, it.text)
    }

    /** ご利用上の注意, as the model words it. */
    suspend fun disclaimer(): Disclaimer = windows().settings.disclaimer(arena).let { text ->
        Disclaimer(text.title, text.opening, text.getSections(arena).map { Fact(it.label, it.value) }, text.link, text.url)
    }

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
        Sheet<Channels>({ window.observe(it) }, { Channels(call { window.read(arena) }) }) {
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
        Sheet<TVRegisterScreen>({ window.observe(it) }, { TVRegisterScreen(call { window.read(arena) }) }) {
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
        Sheet<HelperRegisterScreen>({ window.observe(it) }, { HelperRegisterScreen(call { window.read(arena) }) }) {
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
        Sheet<Remote>({ window.observe(it) }, { Remote(call { window.read(arena) }) }) {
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
        suspend fun sendTheChange() = call<Void> { window.sendTheChange() }.let {}
        suspend fun delete() = call<Void> { window.delete() }.let {}
        suspend fun confirmDelete(key: String) = call<Void> { window.confirmDelete(key) }.let {}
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

data class Devices(
    val welcomes: Boolean, val closeLabel: String, val searching: Boolean, val searchHeld: Boolean,
    val searched: Long, val toSearch: Long, val searchingLine: String, val permissionNotice: String,
    val outcome: String, val outcomeFailed: Boolean, val outcomeNote: String, val causes: List<String>,
    val busy: String, val problem: String, val recorders: List<FoundRecorder>, val televisions: List<FoundTelevision>,
    val televisionsFooter: String,
    val choosing: Boolean, val canChoose: Boolean, val typing: Boolean, val typedHost: String, val hostSet: Long,
    val addressNote: String, val addressWarning: Boolean, val connectHeld: Boolean, val demoHeld: Boolean,
    val demo: Boolean, val done: Boolean, val tutorial: TutorialText,
)

/** The tutorial's words (the model's `Tutorial`), the device named as この端末. */
data class TutorialText(
    val heading: String, val step1Title: String, val step1Detail: String, val introduction: String,
    val step2Title: String, val step2Detail: String, val step3Title: String, val step4Title: String,
    val step4Detail: String, val addressFooter: String, val typeAddressLabel: String, val demoFooter: String,
)

data class FoundRecorder(val host: String, val name: String, val details: String, val inUse: Boolean)

/** A television a search found: `registers` while no television is added, when a tap registers it. */
data class FoundTelevision(val host: String, val name: String, val inUse: Boolean, val registers: Boolean)

private fun televisions(list: Array<jp.hiroaki.bdbridge.bridge.FoundTelevision>) =
    list.map { FoundTelevision(it.host, it.name, it.isInUse, it.isRegisters) }

private fun Devices(it: jp.hiroaki.bdbridge.bridge.DevicesScreen) = Devices(
    it.isWelcomes, it.closeLabel, it.isSearching, it.isSearchHeld, it.searched, it.toSearch, it.searchingLine,
    it.permissionNotice,
    it.outcome, it.isOutcomeFailed, it.outcomeNote, it.causes.toList(), it.busy, it.problem,
    it.getRecorders(arena).map { found -> FoundRecorder(found.host, found.name, found.details, found.isInUse) },
    televisions(it.getTelevisions(arena)), it.televisionsFooter, it.isChoosing, it.isCanChoose, it.isTyping,
    it.typedHost, it.hostSet, it.addressNote, it.isAddressWarning, it.isConnectHeld, it.isDemoHeld, it.isDemo,
    it.isDone,
    it.getTutorial(arena).let { text ->
        TutorialText(text.heading, text.step1Title, text.step1Detail, text.introduction, text.step2Title,
                     text.step2Detail, text.step3Title, text.step4Title, text.step4Detail, text.addressFooter,
                     text.typeAddressLabel, text.demoFooter)
    },
)

/** The strip at the top of every screen (`StripWindow`): `kind` is empty when it has nothing to say. */
data class Strip(val kind: String, val text: String, val inFull: Boolean, val action: String, val actionLabel: String,
                 val actionEnabled: Boolean)

private fun Strip(it: jp.hiroaki.bdbridge.bridge.StripLine) =
    Strip(it.kind, it.text, it.isInFull, it.action, it.actionLabel, it.isActionEnabled)


/** The remote's round button (`RemoteOfferWindow`): whether there is a device to open it for, and its name. */
data class RemoteOffer(val offered: Boolean, val label: String)

private fun RemoteOffer(it: jp.hiroaki.bdbridge.bridge.RemoteOffer) = RemoteOffer(it.isOffered, it.label)

/**
 * One button of the remote: `glyph` is the model's name for the mark it shows in place of its words, `tint` the colour
 * of a colour button, each empty where it has none; `spoken` is what a screen reader says of it.
 */
data class RemoteKey(val id: String, val label: String, val glyph: String, val tint: String, val spoken: String)

/** A group of the page's buttons: a `row`, the `pad` (up, left, confirm, right, down) or a `grid` of `columns`. */
data class RemoteBlock(val kind: String, val columns: Int, val keys: List<RemoteKey>)

/**
 * The remote (`RemoteWindow`), as the model has it: the devices and the one it is turned to, the pages and the one on
 * screen with its buttons, the power's button where the device has one, the one line's three sources and the longest
 * it says of a device in standby, and the question before the recorder is switched on, while it is up, in the model's
 * words.
 */
data class Remote(
    val devices: List<Labelled>, val device: String, val pages: List<Labelled>, val page: String,
    val blocks: List<RemoteBlock>, val power: RemoteKey?, val progress: String, val failure: String, val note: String,
    val longestStandbyNote: String, val subdued: Boolean, val holdsKeys: Boolean, val asked: Asked?,
)

private fun RemoteKey(it: jp.hiroaki.bdbridge.bridge.RemoteKey) = RemoteKey(it.id, it.label, it.glyph, it.tint, it.spoken)

private fun Remote(it: jp.hiroaki.bdbridge.bridge.RemoteScreen) = Remote(
    labelled(it.getDevices(arena)), it.device, labelled(it.getPages(arena)), it.page,
    it.getBlocks(arena).map { block ->
        RemoteBlock(block.kind, block.columns.toInt(), block.getKeys(arena).map { key -> RemoteKey(key) })
    },
    it.getPower(arena).map { present -> RemoteKey(present) }.orElse(null), it.progress, it.failure, it.note,
    it.longestStandbyNote, it.isSubdued, it.isHoldsKeys,
    // The question before the recorder is switched on, in the model's value, as the sheets' are (`AskDialog`).
    asked(it.getAsked(arena)),
)

private fun labelled(list: Array<jp.hiroaki.bdbridge.bridge.Labelled>) = list.map { Labelled(it, arena) }

private fun asked(it: java.util.Optional<jp.hiroaki.bdbridge.bridge.Asked>) =
    it.map { present -> Asked(present, arena) }.orElse(null)

/** A label and what is said beside it. */
data class Fact(val label: String, val value: String)

/** The names of the five tabs, as the model words them (`TabWordsText`). Kept from the model's start (`RecBridge.tabWords`). */
data class TabWords(val guide: String, val search: String, val reservations: String, val recordings: String,
                    val settings: String)

private fun TabWords(it: jp.hiroaki.bdbridge.bridge.TabWordsText) = TabWords(
    it.guide, it.search, it.reservations, it.recordings, it.settings,
)

/**
 * The settings' words that never change, as the model words them (`SettingsWordsText`): the headings of the devices
 * and of the guide, the recorder's part's with its page's headings, the rest of the screen's with the devices found,
 * 番組表を更新, and ご利用上の注意. Kept from the model's start (`RecBridge.settingsWords`).
 */
data class SettingsWords(
    val title: String, val devicesHeading: String, val guideHeading: String, val recorderHeading: String,
    val factsHeading: String, val linkHeading: String, val reservingHeading: String, val recorderFooter: String,
    val standingLabel: String,
    val hostLabel: String, val hostPlaceholder: String, val macLabel: String, val macPlaceholder: String,
    val wirelessMacLabel: String, val connectLabel: String, val reconnectLabel: String, val defaultQualityLabel: String,
    val defaultQualityFooter: String, val searchLabel: String, val foundRecordersHeading: String,
    val causesHeading: String, val foundTelevisionsHeading: String, val inUseLabel: String,
    val registerFoundLabel: String, val connectFoundLabel: String,
    val channelsLabel: String, val guideSourceLabel: String,
    val refreshGuideLabel: String, val enterDemoLabel: String,
    val leaveDemoLabel: String, val appHeading: String, val disclaimerLabel: String, val versionLabel: String,
)

private fun SettingsWords(it: jp.hiroaki.bdbridge.bridge.SettingsWordsText) = SettingsWords(
    it.title, it.devicesHeading, it.guideHeading, it.recorderHeading, it.factsHeading, it.linkHeading,
    it.reservingHeading, it.recorderFooter, it.standingLabel, it.hostLabel, it.hostPlaceholder, it.macLabel,
    it.macPlaceholder, it.wirelessMacLabel, it.connectLabel, it.reconnectLabel, it.defaultQualityLabel, it.defaultQualityFooter,
    it.searchLabel, it.foundRecordersHeading, it.causesHeading, it.foundTelevisionsHeading, it.inUseLabel,
    it.registerFoundLabel, it.connectFoundLabel,
    it.channelsLabel, it.guideSourceLabel, it.refreshGuideLabel,
    it.enterDemoLabel, it.leaveDemoLabel, it.appHeading, it.disclaimerLabel, it.versionLabel,
)

/**
 * What a device's row on the settings screen says (`Summary`): what comes before how its link stands, how its link
 * stands, and whether that is drawn as a problem, while something is said in red on the device's page.
 */
data class Summary(val lead: String, val standing: String, val troubled: Boolean)

private fun Summary(it: jp.hiroaki.bdbridge.bridge.Summary) = Summary(it.lead, it.standing, it.isTroubled)

/**
 * The settings (`SettingsWindow`), the screen's and the recorder's page's: the fields' `hostSet` and `macSet` move when
 * the model sets them itself. What is said by what the model holds -- what each device's row says, how far a search
 * has got, the footers in the demo or out of it, the guide's footer where there is a source to choose -- comes with
 * each read, in the model's words.
 */
data class Settings(
    val recorderSummary: Summary,
    val facts: List<Fact>, val standing: String, val typedHost: String, val hostSet: Long, val typedMac: String,
    val macSet: Long, val wirelessMac: String, val addressNote: String, val addressWarning: Boolean, val offersConnect: Boolean,
    val connectHeld: Boolean, val offersReconnect: Boolean, val reconnectHeld: Boolean, val qualities: List<Labelled>,
    val quality: String, val television: TelevisionPart, val searchHeld: Boolean, val searched: Long,
    val toSearch: Long, val searchingLine: String, val searchFooter: String, val outcome: String,
    val outcomeFailed: Boolean, val outcomeNote: String,
    val causes: List<String>, val recorders: List<FoundRecorder>, val televisions: List<FoundTelevision>,
    val televisionsFooter: String,
    val canChoose: Boolean, val guideSources: List<Labelled>, val guideSource: String, val guideSourceAlone: String,
    val helperProblem: String, val guideSourceFooter: String, val guide: List<Fact>, val refreshHeld: Boolean,
    /** The report of a refresh that failed, while it is up, as the sheets' are (`AskDialog`). */
    val asked: Asked?,
    val demo: Boolean, val demoFooter: String,
    val version: String, val tutorialRow: String, val busy: String, val problem: String, val phoneProblem: String,
)

/**
 * The television's words that never change, as the model words them (`TelevisionWordsText`): its part of the settings,
 * its two sheets and the page that says what it speaks. Kept from the model's start (`RecBridge.televisionWords`).
 * `hostLabel` is the label of its address on its page as well as of the sheet's field.
 */
data class TelevisionWords(
    val heading: String, val standingLabel: String, val factsHeading: String, val linkHeading: String,
    val capabilitiesLabel: String, val registerLabel: String, val reconnectLabel: String,
    val helperLabel: String, val helperRegistrationLabel: String, val forgetHelperLabel: String,
    val registerHelperLabel: String, val removeLabel: String,
    val removalQuestion: String, val confirmRemovingLabel: String, val cancelRemovingLabel: String,
    val addLabel: String, val hostLabel: String,
    val hostPlaceholder: String, val hostNote: String, val pinPlaceholder: String, val helperSheetTitle: String,
    val codePlaceholder: String, val codeNote: String, val instructionsNote: String, val instructionsLink: String,
    val instructionsURL: String, val helperPressLabel: String, val capabilitiesTitle: String,
    val capabilitiesCheckLabel: String, val capabilitiesFooter: String, val capabilitiesCopyLabel: String,
)

private fun TelevisionWords(it: jp.hiroaki.bdbridge.bridge.TelevisionWordsText) = TelevisionWords(
    it.heading, it.standingLabel, it.factsHeading, it.linkHeading, it.capabilitiesLabel, it.registerLabel,
    it.reconnectLabel, it.helperLabel, it.helperRegistrationLabel, it.forgetHelperLabel,
    it.registerHelperLabel, it.removeLabel, it.removalQuestion, it.confirmRemovingLabel, it.cancelRemovingLabel,
    it.addLabel, it.hostLabel,
    it.hostPlaceholder, it.hostNote, it.pinPlaceholder, it.helperSheetTitle, it.codePlaceholder, it.codeNote,
    it.instructionsNote, it.instructionsLink, it.instructionsURL, it.helperPressLabel, it.capabilitiesTitle,
    it.capabilitiesCheckLabel, it.capabilitiesFooter, it.capabilitiesCopyLabel,
)

/**
 * The television's part of the settings (`TelevisionPart`): its row on the settings screen, and on its page, with one
 * added or the way to add one, what depends on what the model holds; its labels and buttons are
 * `RecBridge.televisionWords`.
 */
data class TelevisionPart(
    val summary: Summary, val added: Boolean, val standing: String, val facts: List<Fact>, val host: String,
    val offersRegistering: Boolean, val offersReconnect: Boolean,
    val reconnectHeld: Boolean, val offersTheHelper: Boolean, val helperShown: String, val helperRegistered: Boolean,
    val removeHeld: Boolean, val asksToRemove: Boolean, val removalMessage: String, val footer: String,
    val noTelevisionFooter: String,
)

private fun TelevisionPart(it: jp.hiroaki.bdbridge.bridge.TelevisionPart) = TelevisionPart(
    Summary(it.getSummary(arena)), it.isAdded, it.standing, facts(it.getFacts(arena)), it.host,
    it.isOffersRegistering, it.isOffersReconnect, it.isReconnectHeld,
    it.isOffersTheHelper, it.helperShown, it.isHelperRegistered, it.isRemoveHeld, it.isAsksToRemove,
    it.removalMessage, it.footer, it.noTelevisionFooter,
)

/**
 * The television's sheet (`TVRegisterWindow`): `pinSet` moves when the model has set the PIN field itself. The
 * fields' words are `RecBridge.televisionWords`.
 */
data class TVRegisterScreen(
    val title: String, val typedHost: String, val addressHeld: Boolean, val askingForPIN: Boolean, val pin: String,
    val pinSet: Long, val pinNote: String, val turnedAway: String, val message: String, val pressLabel: String,
    val pressHeld: Boolean, val working: Boolean, val done: Boolean,
)

private fun TVRegisterScreen(it: jp.hiroaki.bdbridge.bridge.TVRegisterScreen) = TVRegisterScreen(
    it.title, it.typedHost, it.isAddressHeld, it.isAskingForPIN, it.pin, it.pinSet, it.pinNote, it.turnedAway,
    it.message, it.pressLabel, it.isPressHeld, it.isWorking, it.isDone,
)

/** The helper's sheet (`HelperRegisterWindow`); its words are `RecBridge.televisionWords`. */
data class HelperRegisterScreen(val pressHeld: Boolean, val working: Boolean, val message: String, val done: Boolean)

private fun HelperRegisterScreen(it: jp.hiroaki.bdbridge.bridge.HelperRegisterScreen) = HelperRegisterScreen(
    it.isPressHeld, it.isWorking, it.message, it.isDone,
)

private fun facts(list: Array<jp.hiroaki.bdbridge.bridge.Fact>) = list.map { Fact(it.label, it.value) }

private fun Settings(it: jp.hiroaki.bdbridge.bridge.SettingsScreen) = Settings(
    Summary(it.getRecorderSummary(arena)), facts(it.getFacts(arena)), it.standing, it.typedHost, it.hostSet,
    it.typedMac, it.macSet, it.wirelessMac, it.addressNote,
    it.isAddressWarning, it.isOffersConnect, it.isConnectHeld, it.isOffersReconnect, it.isReconnectHeld,
    labelled(it.getQualities(arena)), it.quality, TelevisionPart(it.getTelevision(arena)), it.isSearchHeld,
    it.searched, it.toSearch, it.searchingLine, it.searchFooter, it.outcome, it.isOutcomeFailed, it.outcomeNote,
    it.causes.toList(),
    it.getRecorders(arena).map { found -> FoundRecorder(found.host, found.name, found.details, found.isInUse) },
    televisions(it.getTelevisions(arena)), it.televisionsFooter, it.isCanChoose, labelled(it.getGuideSources(arena)),
    it.guideSource,
    it.guideSourceAlone, it.helperProblem, it.guideSourceFooter, facts(it.getGuide(arena)), it.isRefreshHeld,
    asked(it.getAsked(arena)),
    it.isDemo, it.demoFooter, it.version, it.tutorialRow, it.busy, it.problem, it.phoneProblem,
)

data class Disclaimer(val title: String, val opening: String, val sections: List<Fact>, val link: String, val url: String)

/**
 * What the television says it speaks (`CapabilitiesText`): what it is and what it can do, each a row, and the whole as
 * text, which the copy takes, the detail the rows leave out with it.
 */
data class Capabilities(val about: List<Fact>, val summary: List<CapabilityLine>, val text: String)

/** One thing the app does with the television: what it is, the verdict, and what that goes by, empty where none. */
data class CapabilityLine(val label: String, val value: String, val note: String)

/** Which stations the guide shows and in what order (`ChannelsWindow`). */
data class Channels(
    val types: List<Labelled>, val broadcasting: String, val stations: List<ArrangedStation>, val loaded: Boolean,
    val emptyTitle: String, val emptyDetail: String, val customised: Boolean, val footer: String,
    val resetLabel: String, val resetQuestion: String, val confirmResetLabel: String,
    /** The report of a save that did not go through, while it is up, as the sheets' are (`AskDialog`). */
    val asked: Asked?,
)

/** A station of the list, with the logo the recorder sent for it as an image file (empty when it never had one). */
class ArrangedStation(val id: String, val name: String, val logo: ByteArray, val shown: Boolean)

private fun Channels(it: jp.hiroaki.bdbridge.bridge.ChannelsScreen) = it.getEmpty(arena).let { empty ->
    Channels(
        labelled(it.getTypes(arena)), it.broadcasting,
        it.getStations(arena).map { station -> ArrangedStation(station.id, station.name, station.logo, station.isShown) },
        it.isLoaded, empty.title, empty.detail, it.isCustomised, it.footer, it.resetLabel, it.resetQuestion,
        it.confirmResetLabel, asked(it.getAsked(arena)),
    )
}
