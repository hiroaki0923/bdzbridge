import Foundation
import RecorderKit

/// The demo's things for as long as one demo lasts (`AppModel.theDemo`): its recorder and its television, which hold
/// what the reader has done to them, the registration with that television, and what is kept of the two. Made as the
/// demo begins, or as the app is launched in it, and dropped as it ends. All of it is in memory, so that nothing of
/// the demo's is written where a real device's is kept, and nothing of it is there at the next launch.
@MainActor
final class DemoInPlay {
    /// With a USB disk, so that the screens of a home with one can be seen in the demo.
    private(set) lazy var recorder = DemoRecorder(delay: answerDelay, usbDisk: true)
    /// Made the first time it is reached; the reader adds it from the demo's search.
    private(set) lazy var television = DemoLineUp.television()
    let credentials = MemoryTVCredentials()
    let helperTokens = MemoryTVHelperToken()
    let memory: DemoMemory
    private let answerDelay: Duration

    /// A demo whose recorder takes `answerDelay` over each answer (`Surroundings.demoAnswerDelay`), in the slot of the
    /// recorder's link (`DemoMemory`).
    init(answerDelay: Duration, recorder slot: DeviceSlot) {
        memory = DemoMemory(recorder: slot)
        self.answerDelay = answerDelay
    }
}

extension Surroundings {
    /// The demo's surroundings, made from the app's. What is the app's own stays: the folder, the screens' choices,
    /// which network this is, the log, the announcements, the pauses. Every way to a device is `demo`'s: its recorder
    /// at whatever address is asked, its television at its own and nobody anywhere else, and a search of those two
    /// alone. The television's registration, the helper's token and what is kept of the devices are in memory. Nothing
    /// is put on the LAN, the local network permission is not looked at and is in nobody's way, and the system is
    /// asked nothing about notifications, the invented devices being nobody's to be told of.
    @MainActor
    func inTheDemo(_ demo: DemoInPlay) -> Surroundings {
        var demos = self
        demos.transport = { _ in demo.recorder }
        demos.tvTransport = { host in
            guard RecorderAddress.same(host, DemoTV.host) else { return NoTelevision() }
            return demo.television
        }
        demos.tvCredentials = demo.credentials
        demos.tvHelperTokens = demo.helperTokens
        demos.demosMemory = demo.memory
        demos.searchedAddresses = [DemoRecorder.host, DemoTV.host]
        demos.scanTransport = { DemoDevices(recorder: demo.recorder, television: demo.television) }
        demos.reachesTheLAN = false
        demos.lanInterfaces = { [] }
        demos.localNetworkAccess = { _ in .allowed }
        demos.waitForLocalNetwork = { _ in .allowed }
        demos.linkIsBlocked = { _ in false }
        demos.waitForTheLinksPermission = { _ in .allowed }
        demos.asksAboutNotifications = false
        demos.notifications = Notifications()
        return demos
    }

    /// The app's surroundings as a model has them out of the demo: the demo's television's address is nobody's, and
    /// nothing goes on the LAN for it, whatever still asks for it once the demo has ended.
    var withNobodyAtTheDemosTelevision: Surroundings {
        var apps = self
        apps.tvTransport = { [tvTransport] in
            RecorderAddress.same($0, DemoTV.host) ? NoTelevision() : tvTransport($0)
        }
        return apps
    }
}
