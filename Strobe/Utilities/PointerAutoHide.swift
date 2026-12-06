import SwiftUI
#if os(macOS)
import AppKit
#endif

/// When the reader hides the mouse pointer on macOS, as a video player does.
///
/// While words play the pointer would sit on or beside the word, where the
/// click that started reading left it. So the pointer hides when reading
/// starts, as long as it rests over the window's content, and shows again
/// when it moves (the system's own `NSCursor.setHiddenUntilMouseMoves(_:)`
/// brings it back) or when reading stops. A pointer that moved and then
/// rests for ``idleDelay`` while words still play hides again.
///
/// The reader's bars fade out and stop taking clicks while words play, so
/// there is no control on the reading surface to keep the pointer for; the
/// title bar, where the window's buttons are, lies outside the content and
/// never hides it. Once reading pauses the bars come back, and the pointer
/// with them.
///
/// Pure: ``PointerAutoHide`` (macOS) carries out its actions.
nonisolated struct PointerHiding: Equatable {
    /// How long a pointer that moved must rest before it hides again. Two
    /// seconds, about as long as video players wait: long enough to aim at
    /// something, so the pointer doesn't vanish on its way, and short
    /// enough that a nudged pointer doesn't sit over the words for long.
    static let idleDelay: Duration = .seconds(2)

    nonisolated enum Action: Equatable {
        case nothing
        /// Hide the pointer until it moves.
        case hide
        /// Show the pointer.
        case show
        /// Wait ``PointerHiding/idleDelay``, then report ``idleElapsed(pointerInside:)``.
        /// A later wait replaces this one.
        case waitForIdle
    }

    /// Whether words play where the pointer should get out of their way.
    private(set) var isReading = false
    /// Whether the pointer was hidden since it was last shown. Cleared only
    /// by showing it, never by the pointer moving, so a stop always shows a
    /// pointer that was hidden: a report of the pointer moving can come
    /// without it moving at all.
    private(set) var hasHidden = false
    /// Where the pointer was last reported, to tell a move from a report
    /// that only repeats it.
    private(set) var lastLocation: CGPoint?

    /// Reading started or stopped. `pointerInside` says whether the pointer
    /// rests over the window's content.
    mutating func readingChanged(to reading: Bool, pointerInside: Bool) -> Action {
        guard reading != isReading else { return .nothing }
        isReading = reading
        if reading { return hide(ifInside: pointerInside) }
        guard hasHidden else { return .nothing }
        hasHidden = false
        return .show
    }

    /// The pointer was reported at `location`, in the window's coordinates.
    mutating func pointerMoved(to location: CGPoint) -> Action {
        defer { lastLocation = location }
        guard isReading, location != lastLocation else { return .nothing }
        return .waitForIdle
    }

    /// The wait that ``Action/waitForIdle`` asked for ended.
    mutating func idleElapsed(pointerInside: Bool) -> Action {
        guard isReading else { return .nothing }
        return hide(ifInside: pointerInside)
    }

    private mutating func hide(ifInside pointerInside: Bool) -> Action {
        guard pointerInside else { return .nothing }
        hasHidden = true
        return .hide
    }
}

extension View {
    /// On macOS, hides the mouse pointer while this view shows in the key
    /// window and `isOn` (see ``PointerHiding``). Elsewhere it does nothing:
    /// iPadOS already fades a resting pointer on its own.
    func hidesPointerWhileReading(_ isOn: Bool) -> some View {
        #if os(macOS)
        modifier(PointerAutoHideModifier(isOn: isOn))
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Carries out ``PointerHiding``'s actions for one view.
///
/// `NSCursor.setHiddenUntilMouseMoves(_:)` is a flag rather than a count, so
/// hiding twice needs no second show, and any move of the mouse shows the
/// pointer whatever the app does: it can't stay hidden past the next move.
/// It hides the pointer anywhere on screen, so it's only asked for while the
/// pointer rests over this window's content.
@MainActor
private final class PointerAutoHide {
    weak var window: NSWindow?
    /// Whether the view shows and its words play.
    var wantsHidden = false
    private var state = PointerHiding()
    private var idleWait: Task<Void, Never>?

    /// Reads whether words play where the pointer should hide: in the key
    /// window. A window resigns key when the app deactivates, when a sheet
    /// or alert opens over it, and when another window comes forward.
    func update() {
        let isReading = wantsHidden && window?.isKeyWindow == true
        apply(state.readingChanged(to: isReading, pointerInside: isPointerInContent))
    }

    func pointerMoved(to location: CGPoint) {
        apply(state.pointerMoved(to: location))
    }

    /// Whether the pointer rests over the window's content, below its title
    /// bar and toolbar.
    private var isPointerInContent: Bool {
        guard let window else { return false }
        return window.contentLayoutRect.contains(window.mouseLocationOutsideOfEventStream)
    }

    private func apply(_ action: PointerHiding.Action) {
        switch action {
        case .nothing:
            break
        case .hide:
            idleWait?.cancel()
            NSCursor.setHiddenUntilMouseMoves(true)
        case .show:
            idleWait?.cancel()
            NSCursor.setHiddenUntilMouseMoves(false)
        case .waitForIdle:
            idleWait?.cancel()
            idleWait = Task { [weak self] in
                try? await Task.sleep(for: PointerHiding.idleDelay)
                guard !Task.isCancelled, let self else { return }
                let action = self.state.idleElapsed(pointerInside: self.isPointerInContent)
                self.apply(action)
            }
        }
    }
}

private struct PointerAutoHideModifier: ViewModifier {
    let isOn: Bool
    @State private var pointer = PointerAutoHide()
    @State private var isShowing = false

    func body(content: Content) -> some View {
        content
            .background(
                WindowReader { window in
                    pointer.window = window
                    pointer.update()
                }
            )
            .onContinuousHover(coordinateSpace: .global) { phase in
                if case .active(let location) = phase {
                    pointer.pointerMoved(to: location)
                }
            }
            .onAppear {
                isShowing = true
                update()
            }
            .onDisappear {
                isShowing = false
                update()
            }
            .onChange(of: isOn) {
                update()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                keyStatusChanged(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                keyStatusChanged(note)
            }
    }

    private func update() {
        pointer.wantsHidden = isShowing && isOn
        pointer.update()
    }

    private func keyStatusChanged(_ note: Notification) {
        guard let window = pointer.window, note.object as? NSWindow === window else { return }
        pointer.update()
    }
}

/// Reports the window the view is in, and nil once it leaves it.
private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReportingView {
        let view = WindowReportingView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: WindowReportingView, context: Context) {
        view.onChange = onChange
    }
}

private final class WindowReportingView: NSView {
    var onChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onChange?(window)
    }

    /// Never takes a click: the reader's gestures lie beneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
