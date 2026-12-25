import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct OCRServiceTests {
    @Test("resolveLanguages 按设备支持列表过滤目标语言")
    func filtersSupportedLanguages() {
        let resolved = OCRService.resolveLanguages(
            preferred: ["zh-Hans", "zh-Hant", "en-US"],
            supported: ["en-US", "fr-FR", "zh-Hans"]
        )
        #expect(resolved == ["zh-Hans", "en-US"])

        let empty = OCRService.resolveLanguages(preferred: ["zh-Hans"], supported: ["de-DE"])
        #expect(empty.isEmpty)
    }

    @Test("mergeRecognizedLines 过滤空白并按换行拼接")
    func mergesLines() {
        let merged = OCRService.mergeRecognizedLines(["  Hello ", "", "   ", "世界"])
        #expect(merged == "Hello\n世界")
        #expect(OCRService.mergeRecognizedLines(["  ", "\n"]).isEmpty)
    }

    @MainActor
    @Test("OCR 在已取消任务中不返回迟到识别结果")
    func cancelledOCRTaskDoesNotReturnLateResult() async throws {
        var pixels = [UInt8](repeating: 255, count: 32 * 32 * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        let context = try #require(CGContext(
            data: &pixels,
            width: 32,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 32 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let service = OCRService()
        let task = Task {
            try await service.recognizeText(in: image)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @MainActor
    @Test("ImageSaveService 默认文件名遵循 PinSnap yyyy-MM-dd HH.mm.ss.png 格式")
    func defaultFileNameFormat() {
        let components = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            year: 2026,
            month: 5,
            day: 12,
            hour: 9,
            minute: 4,
            second: 7
        )
        let date = components.date ?? Date(timeIntervalSince1970: 0)
        #expect(ImageSaveService.defaultFileName(date: date) == "PinSnap 2026-05-12 09.04.07.png")
    }
}
