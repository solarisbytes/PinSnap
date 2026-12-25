import Foundation
@testable import PinSnap
import Testing

struct PerformanceSignpostTests {
    private enum TestError: Error, Equatable {
        case expected
    }

    @Test("Synchronous measurement returns the business result")
    func measureReturnsValue() {
        let result = PerformanceSignpost.measure("UnitTestSyncValue") {
            21 * 2
        }

        #expect(result == 42)
    }

    @Test("Synchronous operation errors still end measurement and rethrow unchanged")
    func measurePropagatesThrownError() {
        do {
            _ = try PerformanceSignpost.measure("UnitTestSyncError") {
                throw TestError.expected
            }
            Issue.record("Expected operation to throw TestError.expected")
        } catch let error as TestError {
            #expect(error == .expected)
        } catch {
            Issue.record("Threw an unexpected error: \(error)")
        }
    }

    @Test("Asynchronous measurement returns the business result")
    func measureAsyncReturnsValue() async {
        let result = await PerformanceSignpost.measureAsync("UnitTestAsyncValue") {
            await Task.yield()
            return "ok"
        }

        #expect(result == "ok")
    }
}
