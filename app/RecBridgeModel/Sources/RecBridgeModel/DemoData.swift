import Foundation
import RecorderKit

/// The demo: its switch, and the seed of its guide.
///
/// Two jobs. It is how the App Store screenshots are taken: on a real recorder the screens say what somebody
/// watches, where they live and what they pay for, which does not belong in a shop window. And it is what
/// the tutorial offers to anyone without a recorder to hand, the App Store's reviewer among them.
///
/// What it shows is invented in RecorderKit: the recorder (`DemoRecorder`), which answers in the XML a
/// BDZ-FBT4100 really sends and remembers what is done to it, the stations and their programmes it is made from
/// (`DemoLineUp`), and the television (`DemoTV`), with their addresses, their pace, the guide written out of the
/// line-up and the devices as the demo's search meets them (`DemoDevices`). Here is the switch. The logo tiles
/// drawn for the guide are the app's (`DemoTiles.swift`), and the guide goes into a database of its own, so that
/// trying the demo leaves nothing in the cache of a real recorder.
///
/// It has a television too, which the reader adds from the demo's search (`DemoLineUp.television()`): the
/// package's invented one, receiving the guide's stations and listing what it records under the guide's titles.
/// It is kept in memory alone, with its registration, and goes with the demo.
public enum DemoData {
    /// Whether the demo is on, in the defaults a model was given (`Surroundings.defaults`) or a run with no screen
    /// was (`NoScreenSurroundings.defaults`).
    static func on(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: DefaultsKey.demoData) }

    /// Whether to say on screen that the data is invented. On, always, for anyone using the demo -- the free
    /// space and the recordings on those screens are not theirs. Off for the App Store screenshots
    /// (`-demoBanner 0`), which are pictures of the app as it looks with a real recorder. Read in the defaults a
    /// model was given (`Surroundings.defaults`), which in the app are the ones a launch argument reaches.
    static func banner(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: DefaultsKey.demoBanner) == nil || defaults.bool(forKey: DefaultsKey.demoBanner)
    }

    /// Turns the demo on. What is kept of the real recorder and television stays where it is: nothing of the demo's
    /// is written there.
    static func turnOn(in defaults: UserDefaults) {
        defaults.set(true, forKey: DefaultsKey.demoData)
    }

    /// Turns the demo off, and puts back what an earlier version set aside as it began
    /// (`putBackWhatAnEarlierVersionSetAside`). What is saved of the real recorder is then as it was before the demo.
    static func turnOff(in defaults: UserDefaults) {
        defaults.set(false, forKey: DefaultsKey.demoData)
        putBackWhatAnEarlierVersionSetAside(in: defaults)
    }

    /// The versions up to 0.6 wrote the demo's address over the real recorder's, and some of them its MAC, and set the
    /// real ones aside as the demo began, empty for none: on a phone updated in the middle of the demo they are still
    /// set aside as it ends. Each goes back where it is saved and is set aside no more. With no MAC set aside, or
    /// something that is not one, the wired MAC saved may be the demo's, and goes with where it was read. Where
    /// nothing was set aside, what is saved is the real recorder's, and is left.
    private static func putBackWhatAnEarlierVersionSetAside(in defaults: UserDefaults) {
        if let host = defaults.string(forKey: DefaultsKey.hostBeforeDemo) {
            if host.isEmpty {
                defaults.removeObject(forKey: DefaultsKey.recorderHost)
            } else {
                defaults.set(host, forKey: DefaultsKey.recorderHost)
            }
            defaults.removeObject(forKey: DefaultsKey.hostBeforeDemo)
        }
        if let mac = defaults.string(forKey: DefaultsKey.macBeforeDemo) {
            if let mac = WakeOnLan.normalise(mac) {
                defaults.set(mac, forKey: DefaultsKey.recorderMac)
            } else {
                defaults.removeObject(forKey: DefaultsKey.recorderMac)
                defaults.removeObject(forKey: DefaultsKey.recorderMacHost)
            }
            defaults.removeObject(forKey: DefaultsKey.macBeforeDemo)
        }
    }
}
