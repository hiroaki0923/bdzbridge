import Foundation

/// One key of a recorder's remote, by the name `X_InputRemoteKey` is sent with (`RecorderClient.sendKey`). The
/// names are the ones Sony's own app (Video & TV SideView) was seen to send to a BDZ-FBT4100 on 2026-12-06, every
/// button of its recorder remote pressed once with the recorder on, and each was answered as taken. They are not
/// a published list: the recorder's description gives the argument no vocabulary, and a name not among these has
/// not been sent to a recorder, so only these are offered (`all`).
public struct RecorderRemoteKey: Sendable, Hashable {
    /// The name as the recorder is sent it, such as `HOME` or `10KEY_1`.
    public let name: String

    init(_ name: String) {
        self.name = name
    }

    public static let home = RecorderRemoteKey("HOME")
    /// The programme guide (番組表).
    public static let guide = RecorderRemoteKey("PROGRAM_LIST")
    /// The description of the programme on screen (番組説明).
    public static let programmeDescription = RecorderRemoteKey("TITLE_INFO")
    /// What the recorder shows of what is on screen (画面表示).
    public static let display = RecorderRemoteKey("DISPLAY")
    public static let up = RecorderRemoteKey("UP")
    public static let down = RecorderRemoteKey("DOWN")
    public static let left = RecorderRemoteKey("LEFT")
    public static let right = RecorderRemoteKey("RIGHT")
    /// The key in the middle of the arrows (決定).
    public static let confirm = RecorderRemoteKey("EXEC")
    public static let back = RecorderRemoteKey("BACK")
    /// The options for what is on screen (オプション).
    public static let options = RecorderRemoteKey("TOOL")
    public static let channelUp = RecorderRemoteKey("CH_UP")
    public static let channelDown = RecorderRemoteKey("CH_DOWN")
    /// The d button, for a broadcast's data.
    public static let data = RecorderRemoteKey("D")
    /// The key Sony's app labels 削除.
    public static let delete = RecorderRemoteKey("CLEAR")
    /// Terrestrial broadcasts (地デジ).
    public static let terrestrial = RecorderRemoteKey("DTRR")
    public static let bs = RecorderRemoteKey("BS")
    public static let cs = RecorderRemoteKey("CS")
    /// BS and CS in 4K.
    public static let fourK = RecorderRemoteKey("BSCS4K")
    /// A channel typed as three digits.
    public static let threeDigitChannel = RecorderRemoteKey("BS_10KEY")
    public static let blue = RecorderRemoteKey("BLUE")
    public static let red = RecorderRemoteKey("RED")
    public static let green = RecorderRemoteKey("GREEN")
    public static let yellow = RecorderRemoteKey("YELLOW")
    public static let previous = RecorderRemoteKey("PREV")
    public static let next = RecorderRemoteKey("NEXT")
    /// A few seconds back (少し戻る).
    public static let replay = RecorderRemoteKey("REPLAY")
    /// A few seconds on (少し送る).
    public static let skip = RecorderRemoteKey("SKIP")
    public static let rewind = RecorderRemoteKey("FR")
    public static let play = RecorderRemoteKey("PLAY")
    public static let fastForward = RecorderRemoteKey("FF")
    public static let record = RecorderRemoteKey("REC")
    public static let pause = RecorderRemoteKey("PAUSE")
    public static let stop = RecorderRemoteKey("PLAY_STOP")
    /// Writes a chapter mark into the recording playing (チャプター書込み).
    public static let markChapter = RecorderRemoteKey("MARK")
    public static let audio = RecorderRemoteKey("AUDIO_SELECT")
    public static let subtitles = RecorderRemoteKey("CAPTION_SELECT")
    /// A disc's pop-up menu, or its menu (ポップアップ/メニュー).
    public static let popUpMenu = RecorderRemoteKey("DVD_MENU")
    /// Opens or closes the disc tray.
    public static let tray = RecorderRemoteKey("OPEN_CLOSE")
    /// The recorder's input (入力切換).
    public static let input = RecorderRemoteKey("INPUT_SELECT")
    /// The power key. Sony's app sends it to switch a recorder that is on off, and switches one in standby on
    /// with `X_PowerControl` instead, as the driver does (`RecorderDriver.press`).
    public static let power = RecorderRemoteKey("POWER")

    /// The number keys, 1 to 12, as their buttons are numbered: `10KEY_1` to `10KEY_9`, then `10KEY_0` for the
    /// tenth, which is the name the recorder was sent for it, and `10KEY_11` and `10KEY_12`.
    public static let numbers = (1...12).map { RecorderRemoteKey("10KEY_\($0 == 10 ? 0 : $0)") }

    /// The number key `button`, from 1 to 12 as the buttons are numbered (`numbers`); nil for any other.
    public static func number(_ button: Int) -> RecorderRemoteKey? {
        (1...12).contains(button) ? numbers[button - 1] : nil
    }

    /// Every key, in the order the buttons of Sony's app were pressed: the 53 names it was seen to send.
    public static let all: [RecorderRemoteKey] = [
        home, guide, programmeDescription, display, up, down, left, right, confirm, back, options,
        channelUp, channelDown, data, delete, terrestrial, bs, cs, fourK, threeDigitChannel,
    ] + numbers + [
        blue, red, green, yellow, previous, next, replay, skip, rewind, play, fastForward, record, pause, stop,
        markChapter, audio, subtitles, popUpMenu, tray, input, power,
    ]
}

/// The keys of the recorder's remote, pressed as Sony's own app presses them: the power is known before a key
/// goes, and a recorder that is not on is sent no key and is not switched on by one. Switching a recorder on can
/// light the television wired to it, so that is done for the power key alone, or once the reader has said yes
/// (`switchOnAndPress`). The power is also read quietly, for the remote's screen to say before anything is
/// pressed (`power`).
///
/// A recorder the driver has switched on is left alone for its first seconds on (`settle`): it answers a key then
/// and does nothing with it. The remote's own switching on ends only once that time is over, under the power's
/// line; and a key pressed a moment after a play or the recording's sheet switched the recorder on waits for what
/// is left of `settlesOnceOn` before it goes. One switched on by its own remote is not known to have been, and is
/// not waited for.
extension RecorderDriver {
    /// Presses `key` on the recorder. What it came to, for the screen to say.
    ///
    /// Turned away at the door as a play is (`play`), the result saying that the app is not connected, nothing
    /// sent and no line put up. Then the power, read as the driver reads it (`X_GetPlayStatus`), unless the
    /// recorder was heard to be on within `powerKnownFor` (`heardOn`), so that keys pressed in a row are not each
    /// preceded by a read. That read is a step of something that acts on the recorder (`asked`), and its silence
    /// is a read's, nothing having been sent yet.
    ///
    /// A recorder that is not on is sent nothing and switched on by nothing, and the result says it is in standby
    /// (`Pressed.inStandby`), for the screen to ask the reader as Sony's app asks, and to call `switchOnAndPress`
    /// on a yes. So too a key answered 880, which is how a recorder says it is in standby. A key taken says the
    /// recorder is on.
    ///
    /// The power key is the exception. A recorder that is on is sent it, which switches it off, after which it is
    /// not known to be on. One that is not on -- by the read, or by an 880 to the key -- is switched on as a play
    /// switches it on (`turnOn`: `X_PowerControl`, then the wait, under the power's line) and sent no key, and the
    /// result says it was switched on (`Pressed.switchedOn`), or that it is in standby still where it had not
    /// said it was on by the end of the wait; the offer to switch it on goes, as `powerOn` takes it.
    ///
    /// `wanting` is what the reader wants of the power, pressing the power key: on where the screen showed the
    /// recorder in standby, standby where it showed it on, nil where it showed neither; for any other key it is
    /// nothing. With something wanted the power is read first however lately the recorder was heard to be on,
    /// and a recorder that is as wanted already is sent nothing, the result saying so (`Pressed.switchedOn`,
    /// `Pressed.inStandby`): a screen that showed the power wrong switches it neither way. So too a recorder that
    /// answers the power key 880 where it was wanted in standby: it is in standby, and is not switched on.
    ///
    /// Whatever is sent goes as `DeviceLink.run` makes an operation (`asked`): to the recorder in play as it was
    /// asked for, not after a check that heard something else than the recorder saying which it is, and silence
    /// on the key or the power said in the playback's sentence (`instructionMayHaveArrived`), since where to look
    /// is the television's screen, and not sent again. Anything else is said in the recorder's words, on the line
    /// and in the result.
    public func press(_ key: RecorderRemoteKey, wanting: DevicePower? = nil) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        let began = link.generation
        let wanted = key == .power ? wanting : nil
        if wanted != nil || !isHeardOn(link) {
            let power = await asked(nil, .aWrite(sending: nil), on: link, since: began) { _, client in
                try await client.playStatus()["powerstatus"]
            }
            guard case .went(let status) = power else { return notPressed(power, on: link) }
            guard status == Self.powerOnStatus else {
                heardOnAt = nil
                guard key == .power, wanted != .standby else { return .inStandby }
                return await switchOn(then: nil, on: link, since: began)
            }
            heardOn(link, since: began)
            if wanted == .on { return .switchedOn }
        }
        let sent = await asked(nil, .aWrite(sending: Self.instructionMayHaveArrived), on: link,
                               since: began) { _, client -> Bool in
            try await self.settle(link)
            try self.mayGoOn(link, since: began)
            // Whatever comes of the power key, the recorder is not known to be on after it.
            if key == .power { self.heardOnAt = nil }
            do {
                try await client.sendKey(key)
            } catch let error as any DeviceError where error.failure == .needsPower {
                self.heardOnAt = nil
                return false
            }
            if key != .power { self.heardOn(link, since: began) }
            return true
        }
        guard case .went(let took) = sent else { return notPressed(sent, on: link) }
        if took { return .pressed }
        guard key == .power, wanted != .standby else { return .inStandby }
        return await switchOn(then: nil, on: link, since: began)
    }

    /// Switches the recorder on and then presses `key`, for the screen to call once the reader has said yes to
    /// switching it on, as Sony's own app sends a key it asked about: `X_PowerControl` with `on` and the wait for
    /// the recorder to say it is on, as a play waits (`turnOn`), under the power's line, which says the seconds
    /// waited; then the key, once the recorder has said it is on and been left alone for `settlesOnceOn`, the line
    /// counting on meanwhile, and only then. The offer to switch it on goes, as `powerOn` takes it.
    ///
    /// What it came to: the key taken; the power key, which is not sent once the recorder has come on, since it
    /// would switch it off again, answered as the recorder switched on (`Pressed.switchedOn`); and, for the power
    /// key as for any other, a recorder that has not said it is on by the end of the wait, or answers the key 880,
    /// in standby still, with no key sent.
    /// Turned away at the door, and sent, as `press` is.
    public func switchOnAndPress(_ key: RecorderRemoteKey) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        return await switchOn(then: key, on: link, since: link.generation)
    }

    /// The recorder's power, read quietly, for a screen to show before anything is pressed: on where
    /// `X_GetPlayStatus` says `PowerOn` in `powerstatus`, in standby where it says anything else there.
    ///
    /// Quiet, since the reader asked for nothing: no line goes up, the line of what went wrong is neither written
    /// nor cleared, and nothing is said of a failure, which leaves the link as it was, silence included. So it is
    /// no operation as `DeviceLink.run` makes one: the recorder is not made sure of first, which could wake it and
    /// write the line, and is asked on the client in hand. Nil for anything but a clear answer: no link; a
    /// recorder that nothing may be sent to now, by a key's door (`press`) and, with no check made here, by what
    /// the last check heard (`DeviceLink.mayBeSent`); silence; a refusal; an answer that says nothing of the
    /// power; and an answer that came once the recorder it was asked of had been let go of.
    ///
    /// What it says is what a key pressed after it goes by: on, the recorder is heard to be on (`heardOn`), and a
    /// key within `powerKnownFor` goes with no read of its own first; in standby, it is not known to be on.
    public func power() async -> DevicePower? {
        guard let link, let client = link.client as? RecorderClient, !link.offline, link.mayBeSent else {
            return nil
        }
        let began = link.generation
        guard let status = try? await client.playStatus()["powerstatus"], !status.isEmpty,
              !link.letGo(since: began) else { return nil }
        guard status == Self.powerOnStatus else {
            heardOnAt = nil
            return .standby
        }
        heardOn(link, since: began)
        return .on
    }

    /// Switches the recorder on (`turnOn`) under the power's line, leaves it alone until it takes a key (`settle`),
    /// the line counting on, and then sends `key`, if there is one and it is not the power key: what `press` does
    /// for a recorder that is not on, with no key, and what `switchOnAndPress` does. So the recorder is said to be
    /// switched on only once a key pressed next will be taken. A recorder that has not said it is on by the end of
    /// the wait is in standby still (`Pressed.inStandby`), with or without a key, so that the screen can say it did
    /// not come on.
    private func switchOn(then key: RecorderRemoteKey?, on link: DeviceLink, since began: Int) async -> Pressed {
        let came = await asked(Self.turningOnLine, .aWrite(sending: Self.instructionMayHaveArrived), on: link,
                               since: began) { line, client -> Pressed in
            let started = Date()
            let on = try await self.turnOn(client, link, since: began, line: line)
            if !link.letGo(since: began) { facts.powerNeeded(false) }
            guard on else { return .inStandby }
            let counting: Activities.Token? = line
            try await self.settle(link) {
                guard let counting else { return }
                link.owner?.updateActivity(counting, to: Self.poweringOnLine(Int(Date().timeIntervalSince(started))))
            }
            guard let key, key != .power else { return .switchedOn }
            try self.mayGoOn(link, since: began)
            do {
                try await client.sendKey(key)
            } catch let error as any DeviceError where error.failure == .needsPower {
                self.heardOnAt = nil
                return .inStandby
            }
            self.heardOn(link, since: began)
            return .pressed
        }
        guard case .went(let pressed) = came else { return notPressed(came, on: link) }
        return pressed
    }

    /// What a step asked through `asked` that did not go through comes to: not done, saying why, as a write's
    /// result says it (`altered`). Only ever handed a step that did not go through.
    private func notPressed<T>(_ came: Asked<T>, on link: DeviceLink) -> Pressed {
        switch altered(came, on: link) {
        case .notDone(let why): .notDone(why)
        case .done: .pressed
        }
    }

    /// The recorder is heard to be on now: a status that said so, or a key or a playback request it took. Not for
    /// an answer that came once the recorder it was asked of was let go of since `began`.
    func heardOn(_ link: DeviceLink, since began: Int) {
        guard !link.letGo(since: began) else { return }
        heardOnAt = (Date(), began)
    }

    /// Whether the recorder in play was heard to be on within `powerKnownFor`.
    private func isHeardOn(_ link: DeviceLink) -> Bool {
        guard let heard = heardOnAt, heard.generation == link.generation else { return false }
        return Date().timeIntervalSince(heard.at) < powerKnownFor
    }

    /// The recorder has come on just now, switched on by the driver: heard to say so (`turnOn`), or told to come on
    /// with nothing waited for (`powerOn`), which is a little before it says so. Not for an answer that came once
    /// the recorder it was asked of was let go of since `began`.
    func cameOn(_ link: DeviceLink, since began: Int) {
        guard !link.letGo(since: began) else { return }
        cameOnAt = (Date(), began)
    }

    /// Leaves the recorder in play alone until `settlesOnceOn` has gone by since it came on, switched on by the
    /// driver (`cameOn`): at once where the driver did not, or did longer ago. The time left is waited a
    /// second at a time by the link's pause (`pauseBetweenLooks`), `eachSecond` called before each, and is counted
    /// out as it begins, so that it ends however that pause tells the time. Once through, the recorder has settled,
    /// and nothing waits for it again. A pause cut short is thrown as it came, the wait not over.
    func settle(_ link: DeviceLink, eachSecond: () -> Void = {}) async throws {
        guard let came = cameOnAt, came.generation == link.generation else { return }
        var left = settlesOnceOn - Date().timeIntervalSince(came.at)
        while left > 0 {
            eachSecond()
            let step = min(left, 1)
            try await link.environment.pauseBetweenLooks(.milliseconds(Int((step * 1000).rounded(.up))))
            left -= step
        }
        cameOnAt = nil
    }
}

/// The way to the recorder's recordings list, which no key opens: the recorder answered every name tried for one
/// with 803, so the list is reached through the home screen, with HOME, DOWN and EXEC (docs/xsrs-api.md, 録画リストを
/// 開く道). HOME both opens and closes the home screen, and where the cursor is cannot be read; what can be read is
/// whether the recorder shows a broadcast (`RecorderClient.watching`), and the home screen HOME has just opened over
/// one has its cursor on 視聴する, with 録画タイトルを視聴 the first item of the row under it. So the keys go only as
/// that count says: DOWN and EXEC only once HOME has been seen to take it from 1 to 0, and HOME first, to bring the
/// broadcast back, where the recorder starts off it. Begun as a key is (`press`), and kept to its rules.
extension RecorderDriver {
    /// The line while the way is taken.
    public nonisolated static let openingTheRecordingsLine = "録画リストを開いています…"
    /// Said when the recorder's screen never said what the way waited for, and nothing more was sent: what it
    /// shows is then not known, and is for the reader to look at.
    public nonisolated static let recordingsNotOpened = "録画リストを開けませんでした。レコーダーの画面を確かめてください。"

    /// How long the way waits before each read of what the recorder shows, and how many reads it waits through:
    /// for the home screen to open after HOME, about three seconds with the reads' own time, where a BDZ-FBT4100
    /// took under one; for the broadcast to come back after HOME, about two, where it took 0.6 seconds. And the
    /// pause before DOWN and before EXEC, which 0.2 seconds was seen to be enough for. Counted in reads, as the
    /// waits for a connect are (`waitForAConnectOrACheck`), the pause being the link's (`pauseBetweenLooks`).
    static let screenLookEvery = Duration.milliseconds(250)
    static let looksForTheHome = 8
    static let looksForTheBroadcast = 5
    static let keyGap = Duration.milliseconds(200)
    /// How many HOMEs the way sends to bring the broadcast back before it gives up: one from the home screen, two
    /// from the recordings list or a recording played, which the first takes to the home screen.
    static let mostHomesToTheBroadcast = 2

    /// Whether the way fits the recorder that said it is `product` (`RecorderDescription.product`): one whose name
    /// begins BDZ-Z or BDZ-F. Those are the models of 2016 on, whose home screen has two rows, 視聴する above and
    /// 録画タイトルを視聴 the first under it, in every manual from 2016 to 2024; the earlier BDZ-E and BDZ-A models
    /// have a home of another layout, where the same keys would choose something else. No recorder heard, or one
    /// that says only its make, is not taken: the way is not tried on a home it may not fit.
    public nonisolated static func opensTheRecordingsFromItsHome(_ product: String?) -> Bool {
        guard let product = product?.uppercased() else { return false }
        return product.hasPrefix("BDZ-Z") || product.hasPrefix("BDZ-F")
    }

    /// Opens the recordings list on the recorder, for the remote's 録画リスト. What it came to, for the screen to
    /// say: opened (`Pressed.pressed`, its EXEC taken), in standby, or not, and why.
    ///
    /// Begun as a key is (`press`): turned away at the same door, then the power, read unless the recorder was
    /// heard to be on within `powerKnownFor`, and a recorder that is not on sent nothing and not switched on, for the
    /// screen to ask and to call `switchOnAndOpenTheRecordings` on a yes; so too a key of the way answered 880. A
    /// recorder the way does not fit, by what it said it is (`opensTheRecordingsFromItsHome`), is sent nothing, and
    /// it is said that the list was not opened. Everything goes under the way's line.
    ///
    /// A recorder the driver switched on a moment ago, by a play or from the recording's sheet, is first left alone
    /// for what is left of `settlesOnceOn` (`settle`), nothing read and nothing sent: for its first seconds on it
    /// takes a key and does nothing with it, and what it says it shows is not to be gone by. One the way itself
    /// switched on has been left alone by then (`switchOn`). Then what the recorder shows is read
    /// (`RecorderClient.watching`).
    ///
    /// Off the broadcast, HOME is sent and the count read until it says the broadcast is back, twice at most. On
    /// it, HOME is sent and the count read until it goes to 0, the home screen open with its cursor where the way
    /// needs it; then DOWN and EXEC, a moment apart.
    /// A count that never says what is waited for, or is neither 1 nor 0, ends the way with nothing more sent, and
    /// that is said (`recordingsNotOpened`): never an EXEC on a screen the way has not seen open. HOME stops a
    /// recording played, which is the way's to do.
    ///
    /// Each request goes as a key's does: to the recorder in play as it was asked for, and silence on anything
    /// once a key has gone said in the playback's sentence (`instructionMayHaveArrived`), ending the way with
    /// nothing sent again. Silence before any key is a read's.
    ///
    /// The fit is asked after the door, of what the recorder in play has said it is: a screen offers the way by what
    /// the recorder said when it was last taken up, before a connect and through silence too, and a press while
    /// none is described -- not connected yet, lost to silence, being woken -- is turned away as a key is then,
    /// and not said to be a way given up on.
    public func openTheRecordings() async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        guard Self.opensTheRecordingsFromItsHome(link.session.info?.product) else {
            return .notDone(Self.recordingsNotOpened)
        }
        return await openingTheRecordings(on: link, since: link.generation)
    }

    /// Switches the recorder on and then opens the recordings list, for the screen to call once the reader has said
    /// yes to switching it on: as `switchOnAndPress` switches it on, and then the way, from its first read, once the
    /// recorder has said it is on, and only then. A recorder that has not by the end of the wait is in standby still,
    /// with nothing more sent. Turned away at the door as `openTheRecordings` is.
    public func switchOnAndOpenTheRecordings() async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        guard Self.opensTheRecordingsFromItsHome(link.session.info?.product) else {
            return .notDone(Self.recordingsNotOpened)
        }
        let began = link.generation
        let switched = await switchOn(then: nil, on: link, since: began)
        guard switched == .switchedOn else { return switched }
        return await openingTheRecordings(on: link, since: began)
    }

    /// The way, past its door, under its line: the power, the wait for a recorder just switched on and the first
    /// count, which send nothing, and then the keys.
    private func openingTheRecordings(on link: DeviceLink, since began: Int) async -> Pressed {
        await link.underALine(Self.openingTheRecordingsLine) { _ in
            let knowsItIsOn = isHeardOn(link)
            let first = await asked(nil, .aWrite(sending: nil), on: link, since: began) { _, client -> String?? in
                if !knowsItIsOn {
                    guard try await client.playStatus()["powerstatus"] == Self.powerOnStatus else {
                        self.heardOnAt = nil
                        return .none
                    }
                    self.heardOn(link, since: began)
                }
                do {
                    try await self.settle(link)
                } catch {
                    throw TurnedAway(why: Self.recordingsNotOpened)
                }
                return .some(try await client.watching())
            }
            guard case .went(let read) = first else { return notPressed(first, on: link) }
            guard case .some(let count) = read else { return .inStandby }
            let came = await asked(nil, .aWrite(sending: Self.instructionMayHaveArrived), on: link,
                                   since: began) { _, client -> Pressed in
                try await self.homeDownAndExec(from: count, on: client, link, since: began)
            }
            guard case .went(let opened) = came else { return notPressed(came, on: link) }
            return opened
        }
    }

    /// The keys of the way, from a recorder that said it shows `count` stations of the broadcast.
    private func homeDownAndExec(from first: String?, on client: RecorderClient, _ link: DeviceLink,
                                 since began: Int) async throws -> Pressed {
        var count = first
        var homes = 0
        while count != "1" {
            guard count == "0", homes < Self.mostHomesToTheBroadcast else { return .notDone(Self.recordingsNotOpened) }
            guard try await send(.home, on: client, link, since: began) else { return .inStandby }
            homes += 1
            count = try await look(until: "1", Self.looksForTheBroadcast, on: client, link)
        }
        guard try await send(.home, on: client, link, since: began) else { return .inStandby }
        guard try await look(until: "0", Self.looksForTheHome, on: client, link) == "0" else {
            return .notDone(Self.recordingsNotOpened)
        }
        for key in [RecorderRemoteKey.down, .confirm] {
            try await pause(Self.keyGap, link)
            guard try await send(key, on: client, link, since: began) else { return .inStandby }
        }
        return .pressed
    }

    /// Sends one key of the way, to the recorder the way began with and only while it may be written to
    /// (`mayGoOn`): whether it took it, false for an 880, after which it is not known to be on.
    private func send(_ key: RecorderRemoteKey, on client: RecorderClient, _ link: DeviceLink,
                      since began: Int) async throws -> Bool {
        try mayGoOn(link, since: began)
        do {
            try await client.sendKey(key)
        } catch let error as any DeviceError where error.failure == .needsPower {
            heardOnAt = nil
            return false
        }
        heardOn(link, since: began)
        return true
    }

    /// Reads what the recorder shows, a pause before each read, until it says `wanted` or `looks` reads have gone
    /// by: the count last read.
    private func look(until wanted: String, _ looks: Int, on client: RecorderClient,
                      _ link: DeviceLink) async throws -> String? {
        var count: String?
        for _ in 0..<looks {
            try await pause(Self.screenLookEvery, link)
            count = try await client.watching()
            if count == wanted { break }
        }
        return count
    }

    /// The link's pause between two looks. One cut short ends the way, with nothing more sent.
    private func pause(_ time: Duration, _ link: DeviceLink) async throws {
        do {
            try await link.environment.pauseBetweenLooks(time)
        } catch {
            throw TurnedAway(why: Self.recordingsNotOpened)
        }
    }
}
