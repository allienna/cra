import AppKit

/// Keeps a call's Document Picture in Picture window (Google Meet's) at the bottom of the sidebar, over the player
/// cards, while Cra is in front (Settings ▸ Advanced ▸ "Keep a call's window in the sidebar", not in Arc).
///
/// The window is Chromium's own and stays top level (`PictureInPictureWindow.isChromiums` needs no parent, and the
/// call's watch, the spring and `docPip` find it that way): Cra moves and sizes it with `setFrame` and follows the
/// browser window. Where it goes is CraCore's `DockedCallWindow`; the sidebar of the main window says where its
/// player's room is and gives the docked window that room from its tab list.
@MainActor
final class DocumentPictureInPictureDock {
    static let shared = DocumentPictureInPictureDock()

    private var placements: [ObjectIdentifier: (window: NSWindow, placement: DockedCallWindow.Placement)] = [:]
    /// The sidebars that can hold a docked window: one per browser window.
    private let hosts = NSHashTable<SidebarView>.weakObjects()
    /// The sidebar the docked window sits in, and its frame in that sidebar's column.
    private(set) weak var dockedHost: SidebarView?
    private(set) var dockedFrame: CGRect?
    /// Cra is moving a window itself: its moves aren't the page's or the user's.
    private var placing = false
    var isPlacing: Bool { placing }
    /// Where the last call's window floated, for one Chrome opens again over the sidebar's place.
    private var lastFreeFrame: CGRect?
    private var observers: [NSObjectProtocol] = []
    private var refreshQueued = false

    private init() {}

    /// Listens to windows only while the setting is on somewhere or a window is docked: off, Cra hears nothing more
    /// than before the setting existed.
    private func listen() {
        if !active {
            for o in observers { NotificationCenter.default.removeObserver(o) }
            observers = []
            return
        }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let window = { (note: Notification) in note.object as? NSWindow }
        // A Chromium window that comes on screen or goes changes its occlusion: that's how Cra hears a call's
        // window open and close, as Chromium sends nothing else.
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                     NSWindow.didBecomeMainNotification, NSWindow.didResizeNotification, NSWindow.didMoveNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                let w = window(note), name = note.name
                MainActor.assumeIsolated { DocumentPictureInPictureDock.shared.changed(w, name) }
            })
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DocumentPictureInPictureDock.shared.refresh() }
            })
        }
    }

    /// A sidebar column that can hold the docked window.
    func register(_ host: SidebarView) {
        hosts.add(host)
        queueRefresh()
    }

    /// The setting changed in a sidebar: start or stop listening, and dock or float the call's window.
    func settingChanged() {
        listen()
        queueRefresh()
    }

    /// The user dragged a Document Picture in Picture window by its top bar (DocumentPictureInPictureSpring): it stays
    /// where they let it go until it closes.
    func dragged(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        guard var entry = placements[id], resizing !== window else { return }
        // Its left edge pulled: the window moves and changes size; a drag by its top bar keeps the size.
        if entry.placement.isDocked, let docked = dockedScreenFrame,
           abs(window.frame.width - docked.width) > 1 || abs(window.frame.height - docked.height) > 1 {
            userResizing(window)
            return
        }
        let wasDocked = entry.placement.isDocked
        entry.placement.dragged()
        placements[id] = entry
        if wasDocked {
            CraLog.note("pip: docked call window dragged out of the sidebar")
            refresh()
        }
    }

    /// A docked window the user is resizing by an edge: left to macOS until the button comes up, then given its new
    /// height in the sidebar's width, its bottom on the player's line, and that height kept for the next call.
    private var resizing: NSWindow?
    private var resizeEnd: Timer?
    /// Where the docked window was last put, on screen.
    private var dockedScreenFrame: CGRect?

    private func userResizing(_ window: NSWindow) {
        guard resizing == nil else { return }
        resizing = window
        resizeEnd = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
                DocumentPictureInPictureDock.shared.resized()
            }
        }
    }

    private func resized() {
        resizeEnd?.invalidate()
        resizeEnd = nil
        guard let window = resizing else { return }
        resizing = nil
        guard let host = dockedHost else { return refresh() }
        let kept = host.keepCallDockHeight(window.frame.height)
        CraLog.note("pip: docked call window resized to \(Int(window.frame.height)) pt high, keeps "
                    + (kept.map { "\(Int($0)) pt" } ?? "its own 16:10 height"))
        refresh()
        host.callDockChanged()
    }

    /// `cra://debug?docPipResize=<height>`: the docked window's top edge pulled to that height, as the user does,
    /// then let go.
    func debugResize(_ height: CGFloat) {
        guard let window = placements.values.first(where: { $0.placement.isDocked })?.window else {
            return CraLog.note("pip: no docked call window to resize")
        }
        userResizing(window)
        window.setFrame(NSRect(x: window.frame.minX, y: window.frame.minY, width: window.frame.width, height: height), display: true)
    }

    /// The setting is on in a sidebar, or a window is still docked: off, the dock does nothing at all.
    private var active: Bool {
        dockedHost != nil || hosts.allObjects.contains { $0.callDockEnabled }
    }

    private func changed(_ window: NSWindow?, _ name: Notification.Name) {
        guard active else { return }
        let closing = name == NSWindow.willCloseNotification
        // A window of Chromium's coming on screen is not yet floating when macOS says so, and nothing is said once it
        // is: look again a few times in the next second.
        if let window, !closing, NSStringFromClass(type(of: window)).hasPrefix("NativeWidgetMac"),
           !DocumentPictureInPictureSpring.isDocumentWindow(window) {
            for delay in [0.1, 0.3, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated { DocumentPictureInPictureDock.shared.queueRefresh() }
                }
            }
        }
        if let window, DocumentPictureInPictureSpring.isDocumentWindow(window) {
            let id = ObjectIdentifier(window)
            if closing || !window.isVisible {
                placements[id] = nil
            } else if !placing, var entry = placements[id] {
                // The docked window resized by an edge, the button held: the user giving it another height.
                if entry.placement.isDocked, name == NSWindow.didResizeNotification, NSEvent.pressedMouseButtons & 1 != 0 {
                    userResizing(window)
                }
                entry.placement.movedFree(to: window.frame)
                placements[id] = entry
            }
        }
        queueRefresh()
    }

    /// Many notifications come at once (a window move sends move and occlusion); one refresh after them.
    func queueRefresh() {
        guard !refreshQueued, active else { return }
        refreshQueued = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                DocumentPictureInPictureDock.shared.refreshQueued = false
                DocumentPictureInPictureDock.shared.refresh()
            }
        }
    }

    /// Docks the call's window in the main window's sidebar, or lets it float where it floated before.
    func refresh() {
        guard !placing else { return }
        // Listening follows the outcome: a window just undocked with the setting off stops it.
        defer { listen() }
        guard active else {
            placements = [:]
            return
        }
        let shown = DocumentPictureInPictureSpring.windows()
        placements = placements.filter { id, _ in shown.contains { ObjectIdentifier($0) == id } }
        let host = currentHost()
        let area = host?.callDockArea()
        var areaOnScreen: CGRect?
        if let host, let area, let hostWindow = host.window {
            areaOnScreen = hostWindow.convertToScreen(host.callDockColumn.convert(area, to: nil))
        }
        for window in shown where placements[ObjectIdentifier(window)] == nil {
            placements[ObjectIdentifier(window)] = (window, DockedCallWindow.Placement(openedAt: window.frame, docked: areaOnScreen,
                                                                                         lastFree: lastFreeFrame))
        }
        for (_, entry) in placements { lastFreeFrame = entry.placement.freeFrame }
        // One call's window docks: the newest one not dragged away.
        let candidate = shown.last { placements[ObjectIdentifier($0)]?.placement.detached == false }
        var docked: (host: SidebarView, frame: CGRect)?
        for window in shown {
            let id = ObjectIdentifier(window)
            guard var entry = placements[id] else { continue }
            var target: CGRect?
            if window === candidate, let host, let area, let areaOnScreen {
                target = areaOnScreen
                dockedScreenFrame = areaOnScreen
                docked = (host, area)
            }
            if window === resizing {
                // The user's resize: macOS moves it until the button comes up.
            } else if let frame = entry.placement.target(docked: target), frame != window.frame {
                placing = true
                window.setFrame(frame, display: true)
                if target != nil, abs(window.frame.width - frame.width) > 1 || abs(window.frame.height - frame.height) > 1 {
                    // Chromium kept a size of its own: back where it floated, and free from now on.
                    CraLog.note("pip: Chromium kept the call window at \(Int(window.frame.width))×\(Int(window.frame.height)), not docked")
                    window.setFrame(entry.placement.refused(), display: true)
                    docked = nil
                }
                placing = false
            }
            placements[id] = entry
        }
        let previousHost = dockedHost
        if previousHost !== docked?.host || dockedFrame != docked?.frame {
            dockedHost = docked?.host
            dockedFrame = docked?.frame
            previousHost?.callDockChanged()
            if docked?.host !== previousHost { docked?.host.callDockChanged() }
            CraLog.note(docked.map { "pip: call window docked in the sidebar at \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))×\(Int($0.frame.height))" }
                        ?? "pip: call window floats")
        }
    }

    /// The sidebar a call's window docks in: the main browser window's. While none of them is main (Settings, a Little
    /// Window or the call's own window clicked; no main window at all while Cra comes forward), the one it's docked in
    /// keeps it, else the frontmost browser window's.
    private func currentHost() -> SidebarView? {
        let shown = hosts.allObjects.filter { $0.window?.isVisible == true }
        if let main = shown.first(where: { $0.window === NSApp.mainWindow }) { return main }
        if let docked = dockedHost, shown.contains(where: { $0 === docked }) { return docked }
        return NSApp.orderedWindows.lazy.compactMap { w in shown.first { $0.window === w } }.first
    }

    /// The docked frame in this sidebar's column, nil when no call's window sits there.
    func frame(in host: SidebarView) -> CGRect? {
        dockedHost === host ? dockedFrame : nil
    }

    /// `docPip`'s word on a window: docked or not, and its frame from the top left of its browser window's content.
    func readout(_ window: NSWindow) -> String {
        guard let entry = placements[ObjectIdentifier(window)], entry.placement.isDocked, let host = dockedHost,
              let hostWindow = host.window else {
            // Why it floats, for Export Diagnostics: no sidebar of the main window, or what that sidebar says.
            let host = currentHost()
            let why = placements[ObjectIdentifier(window)].map { $0.placement.detached ? " dragged" : "" } ?? " unknown"
            return " docked=0\(why) active=\(NSApp.isActive ? 1 : 0) hosts=\(hosts.allObjects.count)"
                + " mainIsBrowser=\(host?.window === NSApp.mainWindow ? 1 : 0)" + (host.map { " sidebar: \($0.callDockReadout)" } ?? " no sidebar")
        }
        let content = hostWindow.contentLayoutRect
        let f = hostWindow.convertFromScreen(window.frame)
        return " docked=1 inWindow=\(Int(f.minX - content.minX)),\(Int(content.maxY - f.maxY)),\(Int(f.width)),\(Int(f.height))"
    }
}
