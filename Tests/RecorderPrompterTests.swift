// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko

import AppKit

/// The teleprompter on a real panel, and the recorder's own list of windows to
/// leave out, compiled from the service with stand-ins for the other sources.
enum RecorderPrompterTests {
    class Fixture {
        final class RecorderIndicator { var excludedWindowNumbers = [11] }
        final class ScreenshotService {
            static let shared = ScreenshotService()
            func protectedWindowIDsForCapture(honoursVisibilityPreference: Bool) -> Set<CGWindowID> { [22] }
        }
        enum QuickToolHUD { static var currentWindowNumber: Int? { 33 } }
        enum RecorderPrompter { static var shared: VorssaintTests.RecorderPrompter { RecorderPrompterTests.prompter } }
    }

    private static let domain = "com.vorssaint.tests.recorder-prompter"
    static var prompter = VorssaintTests.RecorderPrompter()

    static func run(_ suite: TestSuite) {
        typealias Support = RecorderPrompterSupport
        suite.expect(Support.advanced(offset: 10, speed: 40, seconds: 0.5, end: 100) == 30,
                     "the script moves by its speed")
        suite.expect(Support.advanced(offset: 90, speed: 40, seconds: 1, end: 100) == 100,
                     "scrolling stops at the end of the script")
        suite.expect(Support.frame(in: CGRect(x: 0, y: 0, width: 1440, height: 875))
                        == CGRect(x: 440, y: 583, width: 560, height: 240),
                     "the panel opens centered under the camera, below the recording pill")

        guard let defaults = UserDefaults(suiteName: domain) else {
            suite.expect(false, "a scratch preference domain opens")
            return
        }
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Array(repeating: "A line of the script.", count: 40).joined(separator: "\n"),
                     forKey: DefaultsKey.recorderPrompterScript)
        defaults.set(50.0, forKey: DefaultsKey.recorderPrompterSpeed)

        prompter = VorssaintTests.RecorderPrompter(defaults: defaults)
        let service = Service()
        let indicator = Fixture.RecorderIndicator()
        suite.expect(service.captureChromeWindowNumbers(indicator: indicator) == [11, 22, 33],
                     "with the teleprompter closed the recorder leaves out what it did before")

        prompter.show()
        let numbers = prompter.excludedWindowNumbers
        suite.expect(numbers.count == 1, "an open teleprompter names its window")
        let chrome = service.captureChromeWindowNumbers(indicator: indicator)
        suite.expect(chrome == Set([11, 22, 33] + numbers),
                     "the recorder leaves the teleprompter's window out")
        if let number = numbers.first {
            suite.expect(RecorderSupport.exceptedOwnWindowIDs(
                ownWindowIDs: [CGWindowID(number), 4_000_000],
                protectedWindowIDs: Set(chrome.map { CGWindowID($0) })) == [4_000_000],
                         "the capture filter does not take the teleprompter back in")
        }
        suite.expect(prompter.sharingType == NSWindow.SharingType.none,
                     "the panel asks other captures to leave it out")

        prompter.play()
        prompter.advance(seconds: 1)
        suite.expect(prompter.isScrolling && prompter.offset == 50, "playing scrolls the script")
        prompter.pause()
        prompter.advance(seconds: 1)
        suite.expect(!prompter.isScrolling && prompter.offset == 50, "pause holds the place")
        prompter.restart()
        suite.expect(prompter.offset == 0, "restart goes back to the top")

        // Left to its own timer, as on screen.
        prompter.play()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        prompter.pause()
        suite.expect(prompter.offset > 5, "the script scrolls by itself while playing")

        prompter.hide()
        suite.expect(prompter.excludedWindowNumbers.isEmpty && !prompter.isVisible,
                     "closing it drops the panel")
    }
}
