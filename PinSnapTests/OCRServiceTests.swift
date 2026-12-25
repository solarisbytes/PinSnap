import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

struct OCRServiceTests {
    @Test("resolveLanguages filters target languages by the device-supported list")
    func filtersSupportedLanguages() {
        let resolved = OCRService.resolveLanguages(
            preferred: ["zh-Hans", "zh-Hant", "en-US"],
            supported: ["en-US", "fr-FR", "zh-Hans"]
        )
        #expect(resolved == ["zh-Hans", "en-US"])

        let empty = OCRService.resolveLanguages(preferred: ["zh-Hans"], supported: ["de-DE"])
        #expect(empty.isEmpty)
    }

    @Test("mergeRecognizedLines filters blank lines and joins with newlines")
    func mergesLines() {
        let merged = OCRService.mergeRecognizedLines(["  Hello ", "", "   ", "World"])
        #expect(merged == "Hello\nWorld")
        #expect(OCRService.mergeRecognizedLines(["  ", "\n"]).isEmpty)
    }

    @MainActor
    @Test("OCR does not return late recognition results for a cancelled task")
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
    @Test("ImageSaveService default file name follows the PinSnap yyyy-MM-dd HH.mm.ss.png format")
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
