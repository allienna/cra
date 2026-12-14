import CoreGraphics
import CraCore
import Testing

/// A call's Picture in Picture window (Google Meet's) kept at the bottom of the sidebar, over the player cards
/// (Settings ▸ Advanced ▸ "Keep a call's window in the sidebar", not in Arc).
struct DockedCallWindowTests {
    func docked(enabled: Bool = true, sidebarShown: Bool = true, appActive: Bool = true, width: CGFloat = 328,
                height: CGFloat = 900, playerBottom: CGFloat = 800) -> CGRect? {
        DockedCallWindow.frame(enabled: enabled, sidebarShown: sidebarShown, appActive: appActive, columnWidth: width,
                               columnHeight: height, playerBottom: playerBottom)
    }

    /// The default sidebar (328 pt): the cards' width, 8 pt in, 16:10, its bottom where the player's room ends.
    @Test func sitsWhereThePlayerCardsRest() {
        #expect(docked() == CGRect(x: 8, y: 800 - 195, width: 312, height: 195))
        #expect(docked(width: 400) == CGRect(x: 8, y: 800 - 240, width: 384, height: 240))
    }

    /// A short window keeps its tab list: the docked window takes at most 40 % of the column.
    @Test func leavesTheTabListMostOfTheColumn() {
        #expect(docked(height: 400, playerBottom: 350)?.height == 160)
    }

    /// Each of these floats the window as before.
    @Test func floatsWhenItCannotDock() {
        #expect(docked(enabled: false) == nil, "the setting is off")
        #expect(docked(sidebarShown: false) == nil, "the sidebar is hidden or auto-hides")
        #expect(docked(appActive: false) == nil, "another app is in front: the call floats over it")
        #expect(docked(width: 240) == nil, "narrower than Chromium's smallest window")
        #expect(docked(height: 220, playerBottom: 200) == nil, "too short for Chromium's smallest window")
    }

    @Test func takesItsRoomFromTheTabList() {
        #expect(DockedCallWindow.reservedHeight(CGRect(x: 8, y: 0, width: 312, height: 195)) == 200)
        #expect(DockedCallWindow.reservedHeight(nil) == 0)
    }

    let opened = CGRect(x: 1200, y: 600, width: 400, height: 240)
    let sidebar = CGRect(x: 108, y: 160, width: 312, height: 195)

    /// Docked while Cra is in front; behind another app it goes back where Chromium opened it, and docks again on return.
    @Test func goesBackWhereItFloatedWhenItLeavesTheSidebar() {
        var placement = DockedCallWindow.Placement(openedAt: opened)
        #expect(placement.target(docked: sidebar) == sidebar)
        #expect(placement.isDocked)
        // Moving the window moves the docked frame; Cra's own moves don't change where it floats.
        placement.movedFree(to: sidebar)
        #expect(placement.target(docked: nil) == opened)
        #expect(placement.target(docked: nil) == nil, "already floating: left where it is")
        #expect(placement.target(docked: sidebar) == sidebar)
    }

    /// Dragged away, it stays where the user let it go until the call's window closes.
    @Test func draggedAwayItStaysFree() {
        var placement = DockedCallWindow.Placement(openedAt: opened)
        _ = placement.target(docked: sidebar)
        placement.dragged()
        #expect(!placement.isDocked)
        #expect(placement.target(docked: sidebar) == nil)
        #expect(placement.target(docked: nil) == nil)
    }

    /// Moved while floating (the page asked for another size), it goes back to that frame.
    @Test func remembersWhereItWasMovedWhileFloating() {
        var placement = DockedCallWindow.Placement(openedAt: opened)
        let resized = CGRect(x: 1100, y: 500, width: 500, height: 300)
        placement.movedFree(to: resized)
        _ = placement.target(docked: sidebar)
        #expect(placement.target(docked: nil) == resized)
    }

    /// Chromium keeps a size of its own: the window goes back where it floated and isn't docked again, so Cra and
    /// Chromium don't size it in turn.
    @Test func aSizeChromiumRefusesFloatsTheWindow() {
        var placement = DockedCallWindow.Placement(openedAt: opened)
        _ = placement.target(docked: sidebar)
        #expect(placement.refused() == opened)
        #expect(placement.target(docked: sidebar) == nil)
    }

    /// Chrome opens a call's window again where the last one was, the sidebar: away from Cra it floats where the last
    /// one floated, not over the sidebar's place.
    @Test func reopenedWhereItWasDockedFloatsWhereTheLastOneDid() {
        var placement = DockedCallWindow.Placement(openedAt: sidebar.offsetBy(dx: 1, dy: 0), docked: sidebar, lastFree: opened)
        _ = placement.target(docked: sidebar)
        #expect(placement.target(docked: nil) == opened)
        let elsewhere = CGRect(x: 600, y: 300, width: 400, height: 240)
        #expect(DockedCallWindow.Placement(openedAt: elsewhere, docked: sidebar, lastFree: opened).freeFrame == elsewhere)
    }

    /// The browser window dragged with a docked call's window: Cra moves the call's window with the button down, and
    /// that isn't the user dragging it out of the sidebar.
    @Test func cra_sOwnMovesAreNotADrag() {
        var drag = DocumentPictureInPictureDrag()
        drag.moved(buttonDown: true, byCra: true)
        #expect(!drag.isDragging)
        drag.moved(buttonDown: true)
        #expect(drag.isDragging)
    }

    /// Grown by its top edge, the docked window keeps its bottom on the player's line and the sidebar's width, up to
    /// three quarters of the column; shrunk, no smaller than Chromium's smallest window.
    @Test func growsUpwardByItsTopEdge() {
        #expect(docked() == CGRect(x: 8, y: 605, width: 312, height: 195))
        let taller = DockedCallWindow.frame(enabled: true, sidebarShown: true, appActive: true, columnWidth: 328,
                                            columnHeight: 900, playerBottom: 800, chosenHeight: 420)
        #expect(taller == CGRect(x: 8, y: 380, width: 312, height: 420))
        let tallest = DockedCallWindow.frame(enabled: true, sidebarShown: true, appActive: true, columnWidth: 328,
                                             columnHeight: 900, playerBottom: 800, chosenHeight: 2000)
        #expect(tallest?.height == 675)
        let smallest = DockedCallWindow.frame(enabled: true, sidebarShown: true, appActive: true, columnWidth: 328,
                                              columnHeight: 900, playerBottom: 800, chosenHeight: 20)
        #expect(smallest?.height == 100)
    }

    /// What a resize leaves: the height kept, within its bounds, or nil back at about its own 16:10 height.
    @Test func keepsTheHeightTheUserGaveIt() {
        #expect(DockedCallWindow.chosenHeight(420, columnWidth: 328, columnHeight: 900) == 420)
        #expect(DockedCallWindow.chosenHeight(2000, columnWidth: 328, columnHeight: 900) == 675)
        #expect(DockedCallWindow.chosenHeight(196, columnWidth: 328, columnHeight: 900) == nil)
    }
}
