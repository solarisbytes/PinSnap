import Foundation
@testable import PinSnap
import Testing

struct PerformanceSignpostTests {
    private enum TestError: Error, Equatable {
        case expected
    }

    @Test("同步测量返回业务结果")
    func measureReturnsValue() {
        let result = PerformanceSignpost.measure("UnitTestSyncValue") {
            21 * 2
        }

        #expect(result == 42)
    }

    @Test("同步操作抛错时仍结束测量并原样抛出")
    func measurePropagatesThrownError() {
        do {
            _ = try PerformanceSignpost.measure("UnitTestSyncError") {
                throw TestError.expected
            }
            Issue.record("预期操作抛出 TestError.expected")
        } catch let error as TestError {
            #expect(error == .expected)
        } catch {
            Issue.record("抛出了非预期错误：\(error)")
        }
    }

    @Test("异步测量返回业务结果")
    func measureAsyncReturnsValue() async {
        let result = await PerformanceSignpost.measureAsync("UnitTestAsyncValue") {
            try? await Task.sleep(for: .milliseconds(1))
            return "ok"
        }

        #expect(result == "ok")
    }
}
