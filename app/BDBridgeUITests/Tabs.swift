import XCTest

/// The app's tabs, by the tag each has in `RootView`.
enum AppTab: String {
    case guide, search, reservations, recordings, settings

    /// The name on the tab.
    var name: String {
        switch self {
        case .guide: "番組表"
        case .search: "検索"
        case .reservations: "予約"
        case .recordings: "録画"
        case .settings: "設定"
        }
    }
}

/// Whether the tests run on an iPad, where some of them go another way or do not apply. Read on the main thread,
/// where XCTest runs the UI tests.
var onAnIPad: Bool { MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad } }

extension XCUIApplication {
    /// A tab's button, to tap. An iPhone's tabs are a tab bar's buttons, found by their names. An iPad's, from
    /// iPadOS 26, are buttons in the window's bar with no tab bar around them, where a name is not theirs alone --
    /// the search's scope 予約 is a button too -- so they are found by the identifier the app gives each, which an
    /// iPhone's tab bar leaves out.
    func tab(_ tab: AppTab) -> XCUIElement {
        onAnIPad ? buttons.matching(identifier: "tab-" + tab.rawValue).firstMatch : tabBars.buttons[tab.name]
    }

    /// Types into a field and presses a button once the screen is back as it was before the typing. Right after
    /// `typeText` an iPad's software keyboard can go down to its small bar, as for a hardware keyboard's keys, and come
    /// back half a second or so later, a form sheet above it dropping to the middle of the screen and rising again with
    /// it; a press sent before then is lost (seen on an iPadOS 27 simulator with the kana keyboard). After digits
    /// pressed on the keyboard's own keys, a press at once was taken. Back: the button where it was before the typing,
    /// and a keyboard that was up with its keys up with them again.
    func type(_ text: String, into field: XCUIElement, thenPress button: XCUIElement) {
        let keyboard = keyboards.firstMatch
        let before = button.frame
        let keyboardWasUp = keyboard.exists && keyboard.keys.count > 0
        field.typeText(text)
        for _ in 0..<40 {
            if button.frame == before, !keyboardWasUp || keyboard.exists && keyboard.keys.count > 0 { break }
        }
        button.tap()
    }
}
