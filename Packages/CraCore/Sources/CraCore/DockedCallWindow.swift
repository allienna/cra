import CoreGraphics
import Foundation

/// A call's Document Picture in Picture window (Google Meet's, #198) kept at the bottom of the sidebar, where the player
/// cards rest, instead of floating where Chromium put it (Settings ▸ Advanced ▸ "Keep a call's window in the sidebar",
/// not in Arc, off by default). The window stays Chromium's own, with the call's buttons: Cra only moves and sizes it
/// over the player and keeps it there as the window moves. It floats as before when Cra isn't the active app, when the
/// sidebar isn't shown, when the sidebar is too narrow for it, and once the user drags it away.
public enum DockedCallWindow {
    /// The player cards' inset from the sidebar's edges (NowPlayingMetrics.inset).
    public static let inset: CGFloat = 8
    /// The docked window's width over its height.
    public static let aspect: CGFloat = 16.0 / 10.0
    /// The most of the sidebar column the docked window takes at its own 16:10 height, so the tab list keeps its room.
    public static let heightCap: CGFloat = 0.4
    /// The most of the column it may be given by its top edge: the tab list keeps a few rows.
    public static let chosenHeightCap: CGFloat = 0.75
    /// The room between the docked window and the cards or the tab list above it.
    public static let gap: CGFloat = 5
    /// The smallest Document Picture in Picture window Chromium keeps, its top bar included: smaller, Chromium grows
    /// it back, so the window floats instead.
    public static let minimumSize = CGSize(width: 240, height: 100)

    /// Where the docked window goes in the sidebar column (flipped: y grows down), or nil when it floats.
    /// `columnWidth` and `columnHeight` are the column's size, `playerBottom` where the player cards' room ends,
    /// `chosenHeight` the height the user gave it by its top edge (nil: 16:10).
    public static func frame(enabled: Bool, sidebarShown: Bool, appActive: Bool, columnWidth: CGFloat,
                             columnHeight: CGFloat, playerBottom: CGFloat, chosenHeight: CGFloat? = nil,
                             minimum: CGSize = minimumSize) -> CGRect? {
        guard enabled, sidebarShown, appActive else { return nil }
        let width = columnWidth - 2 * inset
        let height = chosenHeight.map { min(max($0, minimum.height), columnHeight * chosenHeightCap, playerBottom).rounded() }
            ?? min(width / aspect, columnHeight * heightCap).rounded()
        guard width >= minimum.width, height >= minimum.height, playerBottom - height >= 0 else { return nil }
        return CGRect(x: inset, y: playerBottom - height, width: width, height: height)
    }

    /// A docked window the user resized by its top edge to `height`: the height it keeps, or nil when that's about its
    /// own 16:10 one (the docked size again). The width stays the sidebar's.
    public static func chosenHeight(_ height: CGFloat, columnWidth: CGFloat, columnHeight: CGFloat,
                                    minimum: CGSize = minimumSize) -> CGFloat? {
        let kept = min(max(height, minimum.height), columnHeight * chosenHeightCap).rounded()
        let natural = min((columnWidth - 2 * inset) / aspect, columnHeight * heightCap).rounded()
        return abs(kept - natural) <= 2 ? nil : kept
    }

    /// The room the docked window takes from the tab list, its gap included; none when it floats.
    public static func reservedHeight(_ frame: CGRect?) -> CGFloat {
        frame.map { $0.height + gap } ?? 0
    }

    /// One Document Picture in Picture window, from when it opens until it closes: where it floats, and whether it is
    /// docked or was dragged away.
    public struct Placement: Equatable, Sendable {
        /// Where the window floats: where Chromium opened it, or where it was moved while not docked.
        public private(set) var freeFrame: CGRect
        public private(set) var isDocked = false
        /// The user dragged it: it stays where they let it go until it closes.
        public private(set) var detached = false

        /// `docked`: where it would dock now, on screen; `lastFree`: where the call's previous window floated. Chrome
        /// opens a window again where the last one was, which was the sidebar: then it floats where the last one did.
        public init(openedAt frame: CGRect, docked: CGRect? = nil, lastFree: CGRect? = nil) {
            if let docked, let lastFree, Self.near(frame, docked) {
                freeFrame = lastFree
            } else {
                freeFrame = frame
            }
        }

        static func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
        }

        /// The user dragged the window by its top bar.
        public mutating func dragged() {
            detached = true
            isDocked = false
        }

        /// Chromium kept another size than the docked one (a smaller sidebar than its smallest window): the window goes
        /// back where it floated and stays free, rather than Cra and Chromium sizing it in turn.
        public mutating func refused() -> CGRect {
            detached = true
            isDocked = false
            return freeFrame
        }

        /// The window moved or changed size on its own (the page, Chromium, the spring after a drag) while floating.
        public mutating func movedFree(to frame: CGRect) {
            guard !isDocked else { return }
            freeFrame = frame
        }

        /// Where to put the window now, given the docked frame on screen (nil when it should float); nil when it stays
        /// where it is. A docked window that should float goes back where it floated before.
        public mutating func target(docked: CGRect?) -> CGRect? {
            guard !detached else { return nil }
            if let docked {
                isDocked = true
                return docked
            }
            guard isDocked else { return nil }
            isDocked = false
            return freeFrame
        }
    }
}
