import Foundation
import RecorderKit

/// The remote: which devices one can be opened for, the keys of each pressed, their power read, and the device the
/// reader last turned it to. What a key does to a device, and what is sent for it, are the drivers'
/// (`RecorderRemote.swift`, `TVRemote.swift`); each press is handed to the host of the device it is for, as
/// playback is. One opening of the remote, as the reader works it, is `RemoteState`.
extension AppModel {
    /// The devices a remote can be opened for, the recorder first: the recorder once one is set up -- an address
    /// saved, or the demo's -- by the rule the tutorial and the empty screens go by (`welcomes`, `noRecorderSays`),
    /// and the television once one is added. Whether either answers now is not asked: a remote opened for one that
    /// does not answer says so when a key is pressed.
    public var remoteDevices: [DeviceSlot] {
        var devices: [DeviceSlot] = []
        if !host.isEmpty { devices.append(.recorder) }
        if tv != nil { devices.append(.tv) }
        return devices
    }

    /// Whether the screens offer the remote's button: there is a device to open it for.
    public var offersRemote: Bool { !remoteDevices.isEmpty }

    /// A key of the recorder's remote (`RecorderHost.press`), with what the reader wants of the power where it is
    /// the power key: on where the screen showed the recorder in standby, standby where it showed it on, nil where
    /// it showed neither (`RecorderDriver.press(_:wanting:)`).
    public func press(_ key: RecorderRemoteKey, wanting: DevicePower? = nil) async -> Pressed {
        await recorderHost.press(key, wanting: wanting)
    }

    /// The recorder switched on and then `key` pressed, once the reader has said yes to switching it on
    /// (`RecorderHost.switchOnAndPress`).
    public func switchOnAndPress(_ key: RecorderRemoteKey) async -> Pressed {
        await recorderHost.switchOnAndPress(key)
    }

    /// Whether the recorder's remote offers 録画リスト, the way to the recorder's recordings list through its home
    /// screen (`RecorderDriver.opensTheRecordingsFromItsHome`): by what the recorder in play said it is, and while
    /// none is described -- before a connect, and through silence -- by what the real one said when it was last
    /// taken up (`savedRecorderProduct`), so that the button, and the width of its row, does not come and go with
    /// the connection. In the demo by the invented recorder's description alone, which says only its make.
    public var remoteOpensTheRecordings: Bool {
        RecorderDriver.opensTheRecordingsFromItsHome(info?.product ?? (demo ? nil : savedRecorderProduct))
    }

    /// The recorder's recordings list opened on it, for the remote's 録画リスト (`RecorderHost.openTheRecordings`).
    public func openTheRecordingsOnTheRecorder() async -> Pressed {
        await recorderHost.openTheRecordings()
    }

    /// The recorder switched on and then its recordings list opened, once the reader has said yes to switching it on
    /// (`RecorderHost.switchOnAndOpenTheRecordings`).
    public func switchOnAndOpenTheRecordingsOnTheRecorder() async -> Pressed {
        await recorderHost.switchOnAndOpenTheRecordings()
    }

    /// A key of the television's remote (`TVHost.press`), with what the reader wants of the power where it is the
    /// power key, as for the recorder (`TVDriver.press(_:wanting:)`), handed to the host of the television in play:
    /// with none, nothing is sent, and the result says that the app is not connected.
    public func press(_ key: TVRemoteKey, wanting: DevicePower? = nil) async -> Pressed {
        await tvHost?.press(key, wanting: wanting) ?? .notDone(DeviceSlot.tv.notConnected)
    }

    /// The keys of the television's remote, as its last attach read them (`TVFacts.remoteKeys`): what a remote can
    /// offer of it. None with no television, and none for one that would not list them.
    public var tvRemoteKeys: [TVRemoteKey] { tvDriver?.facts.remoteKeys ?? [] }

    /// A device's power, read quietly (`RecorderDriver.power`, `TVDriver.power`): nil where there was no clear
    /// answer, and for a device that is not there.
    public func power(of device: DeviceSlot) async -> DevicePower? {
        device == .tv ? await tvHost?.power() : await recorderHost.power()
    }

    /// The device the reader last turned the remote to, which a remote opens on while it is still among
    /// `remoteDevices`; nil for none. Kept on the phone (`DefaultsKey.remoteDevice`), and in the demo in memory
    /// alone (`demoRemoteDevice`), the saved one neither read nor written there, as the demo's television's address
    /// stands in for the real one's (`savedTelevision`).
    var lastRemoteDevice: DeviceSlot? {
        get {
            guard !demo else { return demoRemoteDevice }
            return defaults.string(forKey: DefaultsKey.remoteDevice).map(DeviceSlot.init(rawValue:))
        }
        set {
            if demo {
                demoRemoteDevice = newValue
            } else {
                defaults.set(newValue?.rawValue, forKey: DefaultsKey.remoteDevice)
            }
        }
    }
}
