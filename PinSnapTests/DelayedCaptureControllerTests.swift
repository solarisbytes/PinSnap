import Foundation
@testable import PinSnap
import Testing

@MainActor
struct DelayedCaptureControllerTests {
    @Test("Countdown decrements on a virtual clock, calls completion at zero, and rejects duplicate triggers")
    func countdownCompletesAndBlocksReentry() async {
        let controller = DelayedCaptureController()
        controller.ordersPanelFront = false
        var states: [DelayedCaptureState] = []
        controller.onStateChanged = { states.append($0) }
        controller.sleepSecond = { await Task.yield() }

        var completed = false
        let started = controller.start(seconds: 3, canStart: { true }, onComplete: {
            completed = true
        })
        #expect(started)
        #expect(controller.isCountingDown)

        // Re-entry interception
        let second = controller.start(seconds: 2, canStart: { true }, onComplete: {})
        #expect(!second)

        for _ in 0 ..< 200 where controller.isCountingDown {
            await Task.yield()
        }
        #expect(completed)
        #expect(!controller.isCountingDown)
        #expect(controller.state == .idle)
        #expect(states.first == .countingDown(remaining: 3, total: 3))
        #expect(states.contains(.countingDown(remaining: 2, total: 3)))
        #expect(states.contains(.countingDown(remaining: 1, total: 3)))
        #expect(states.last == .idle)
    }

    @Test("Completion callback does not fire when canStart is false or cancelled mid-way")
    func blockedOrCancelledCountdownDoesNotFire() {
        let controller = DelayedCaptureController()
        controller.ordersPanelFront = false
        let blocked = controller.start(seconds: 2, canStart: { false }, onComplete: {})
        #expect(!blocked)
        #expect(!controller.isCountingDown)

        var fired = false
        controller.sleepSecond = {
            try await Task.sleep(for: .seconds(60))
        }
        let started = controller.start(seconds: 5, canStart: { true }, onComplete: { fired = true })
        #expect(started)
        controller.cancel()
        #expect(!controller.isCountingDown)
        #expect(controller.state == .idle)
        #expect(!fired)
    }

    @Test(
        "Global Esc hotkey callback cancels the countdown across apps and unregisters the hotkey and overlay on finish"
    )
    func globalEscapeCallbackCancelsAndUnregisters() async {
        let controller = DelayedCaptureController()
        controller.ordersPanelFront = false
        var escapeCallback: (@MainActor () -> Void)?
        var registerCount = 0
        var unregisterCount = 0
        controller.registerGlobalEscape = { callback in
            registerCount += 1
            escapeCallback = callback
            return true
        }
        controller.unregisterGlobalEscape = {
            unregisterCount += 1
        }
        controller.sleepSecond = {
            try await Task.sleep(for: .seconds(60))
        }

        var fired = false
        let started = controller.start(seconds: 5, canStart: { true }, onComplete: { fired = true })
        #expect(started)
        #expect(registerCount == 1)
        #expect(controller.isCountingDown)

        escapeCallback?()
        await Task.yield()

        #expect(!controller.isCountingDown)
        #expect(controller.state == .idle)
        #expect(controller.overlayWindowNumber == nil)
        #expect(unregisterCount >= 1)
        #expect(!fired)
    }
}
