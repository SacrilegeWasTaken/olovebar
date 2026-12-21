import AppKit
import Testing
@testable import OLoveBar

@Test func notchMenuPopupUsesNotchBottomAndClickedButtonScreenX() {
    let visibleScreen = CGRect(x: -1440, y: 120, width: 1440, height: 850)
    let notch = CGRect(x: -1040, y: 805, width: 720, height: 165)
    let button = CGRect(x: -850, y: 825, width: 50, height: 28)
    let placement = NotchMenuPopupPlacement(buttonScreenRect: button, notchFrame: notch,
                                            visibleScreenFrame: visibleScreen)
    #expect(placement.point == CGPoint(x: -850, y: 800))
    #expect(placement.confinement == CGRect(x: -1440, y: 120, width: 1440, height: 680))
}

@Test func notchMenuPopupIgnoresFlippedButtonVerticalOrigin() {
    let notch = CGRect(x: 200, y: 600, width: 700, height: 150)
    let screen = CGRect(x: 100, y: 100, width: 1200, height: 700)
    let buttonAtTop = CGRect(x: 420, y: 710, width: 50, height: 28)
    let buttonAtBottom = CGRect(x: 420, y: 605, width: 50, height: 28)
    let top = NotchMenuPopupPlacement(buttonScreenRect: buttonAtTop, notchFrame: notch, visibleScreenFrame: screen)
    let bottom = NotchMenuPopupPlacement(buttonScreenRect: buttonAtBottom, notchFrame: notch, visibleScreenFrame: screen)
    #expect(top == bottom)
    #expect(top.point.y == notch.minY - 5)
    #expect(top.confinement?.maxY == top.point.y)
}

@Test func notchMenuConfinementFallsBackForTinyOrUnavailableScreen() {
    let button = CGRect(x: 50, y: 50, width: 40, height: 28)
    let notch = CGRect(x: 10, y: 25, width: 800, height: 150)
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 900)
    let tiny = NotchMenuPopupPlacement(buttonScreenRect: button, notchFrame: notch, visibleScreenFrame: screen)
    let unknown = NotchMenuPopupPlacement(buttonScreenRect: button, notchFrame: notch, visibleScreenFrame: nil)
    #expect(tiny.point == CGPoint(x: 50, y: 20))
    #expect(tiny.confinement == nil)
    #expect(unknown.confinement == nil)
}
