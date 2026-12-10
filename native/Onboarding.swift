import AppKit
import SwiftUI

/// The sign-in screen (`.signIn`) and the setup screen (`.setup`) as one card: the words on the
/// cream left 40%, a looping clip on the right 60% (Onboarding*.swift, namespace `OB`).
/// Which screen shows, and when either closes, is AppFlow's call; this view picks the card inside
/// it: sign-in and the browser wait from Account's phase, then the setup cards from `OB.Model`.
/// Host sizes the window to the card (920 × 500) while either screen shows.
struct OnboardingView: View {
    @ObservedObject var model: FlowModel
    @StateObject private var cards: OB.Model
    @ObservedObject private var account = Account.shared

    init(model: FlowModel) {
        self.model = model
        _cards = StateObject(wrappedValue: OB.Model(flow: model))
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    OB.Tone.cream
                    OB.LeftSide(m: cards)
                        .id(cards.step)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(x: cards.forward ? 16 : -16)),
                            removal: .opacity.combined(with: .offset(x: cards.forward ? -16 : 16))))
                    // Outside the card's transition: Back and Continue stay put from card to card.
                    OB.Footer(m: cards)
                }
                .frame(width: geo.size.width * 0.4)
                .clipped()
                OB.RightSide(m: cards)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            OB.Face.register()
            model.refreshPermissions()
            sync()
            cards.startKeyMonitor()
        }
        .onDisappear {
            cards.stopKeyMonitor()
            PermissionDragHelper.shared.close()
        }
        .onChange(of: model.screen) { _, _ in sync() }
        .onChange(of: account.phase) { _, _ in sync() }
        // The drag tile has done its job once its list includes Yapper.
        .onChange(of: model.accessibility) { _, granted in if granted && PermissionDragHelper.shared.list == .accessibility { PermissionDragHelper.shared.close() } }
        .onChange(of: model.inputMonitoring) { _, granted in if granted && PermissionDragHelper.shared.list == .inputMonitoring { PermissionDragHelper.shared.close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshPermissions() }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if model.screen == .setup { model.refreshPermissions() }
        }
        // "Change key": Yapper's own shortcut editor. Shortcuts stay off while setup shows (Host),
        // so they're suspended again when the editor closes.
        .sheet(isPresented: $model.shortcutEditorOpen, onDismiss: {
            model.endShortcutEditing()
            if model.setupShown { model.onShortcutSuspend() }
        }) {
            ShortcutsSheet(model: model)
        }
    }

    /// The card for the screen AppFlow chose.
    private func sync() {
        switch model.screen {
        case .signIn: cards.showSignIn(waiting: account.phase == .waitingForBrowser || account.phase == .signingIn)
        case .setup: cards.beginSetup(finishedBefore: model.flow.setupDone)
        case .main: break
        }
    }
}
