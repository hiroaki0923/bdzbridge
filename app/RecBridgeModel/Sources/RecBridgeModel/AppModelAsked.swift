import Foundation

extension AppModel {
    /// One question or report up on a screen, as each state that puts its own up as this value answers it (`asked`):
    /// its title, what it says under that ("" where nothing), the button that does something with its role and
    /// whether it is held, the word of the button that closes it, and what tells it from the next (`key`). `subject`
    /// is what a press acts on, handed back to the state's `act(on:)` where there is a button that does something:
    /// SwiftUI takes an alert down, and what the state holds of it, before it runs the button pressed. A report alone
    /// has only the button that closes it, which its state's own close answers.
    public struct Asked<Subject> {
        public var subject: Subject
        public var key: String
        public var title: String
        public var message: String
        public var action: Action?
        public var closing: String

        /// The button that does something: its word, whether it is drawn as destructive, and whether it is held.
        public struct Action: Equatable, Sendable {
            public var label: String
            public var destructive: Bool
            public var held: Bool
        }
    }
}

extension AppModel.Asked: Equatable where Subject: Equatable {}
extension AppModel.Asked: Sendable where Subject: Sendable {}

extension AppModel.Asked {
    /// Made from a state's own words: the action as its word and whether it is drawn as destructive, with whether it
    /// is held apart (`held`), or nil for a report alone. The button that closes says キャンセル beside an action and
    /// OK where there is none.
    init(_ subject: Subject, key: String, title: String, message: String,
         action: (label: String, destructive: Bool)?, held: Bool = false) {
        self.init(subject: subject, key: key, title: title, message: message,
                  action: action.map { Action(label: $0.label, destructive: $0.destructive, held: held) },
                  closing: action == nil ? SheetWords.okLabel : SheetWords.cancelLabel)
    }
}
