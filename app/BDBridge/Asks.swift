import RecBridgeModel
import SwiftUI

extension View {
    /// The model's one question or report (`AppModel.Asked`) as an alert: the button that does something, with its
    /// role and held as the model holds it, then the one that closes. Both are handed the subject the alert went up
    /// for, since SwiftUI clears what is up (`closed`) before it runs the button pressed. `closingRole` is `.cancel`
    /// but for the one report whose OK has never had a role (the stations' failure to save).
    func asks<Subject>(_ asked: AppModel.Asked<Subject>?, closingRole: ButtonRole? = .cancel,
                       act: @escaping @MainActor (Subject) -> Void = { _ in },
                       close: @escaping @MainActor (Subject) -> Void = { _ in },
                       closed: @escaping @MainActor () -> Void) -> some View {
        modifier(AlertOfAsked(asked: asked, closingRole: closingRole, act: act, close: close, closed: closed))
    }
}

private struct AlertOfAsked<Subject>: ViewModifier {
    let asked: AppModel.Asked<Subject>?
    let closingRole: ButtonRole?
    let act: @MainActor (Subject) -> Void
    let close: @MainActor (Subject) -> Void
    let closed: @MainActor () -> Void
    /// The title last up, kept for the alert as it goes, when what is up is already nil.
    @State private var title = ""

    func body(content: Content) -> some View {
        content
            .alert(asked?.title ?? title,
                   isPresented: Binding(get: { asked != nil }, set: { if !$0 { closed() } }),
                   presenting: asked) { asked in
                if let action = asked.action {
                    Button(action.label, role: action.destructive ? .destructive : nil) { act(asked.subject) }
                        .disabled(action.held)
                }
                Button(asked.closing, role: closingRole) { close(asked.subject) }
            } message: { asked in
                Text(asked.message)
            }
            .onChange(of: asked?.title, initial: true) { _, new in if let new { title = new } }
    }
}
