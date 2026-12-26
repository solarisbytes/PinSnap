import CoreGraphics
import Foundation
import os
@testable import PinSnap
import Testing
import Vision

private final class OCRAsyncSignal: Sendable {
    private struct State {
        var signaled = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func signal() {
        let continuation = state.withLock { current -> CheckedContinuation<Void, Never>? in
            current.signaled = true
            let pending = current.continuation
            current.continuation = nil
            return pending
        }
        continuation?.resume()
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let alreadySignaled = state.withLock { current -> Bool in
                if current.signaled {
                    return true
                }
                current.continuation = continuation
                return false
            }
            if alreadySignaled {
                continuation.resume()
            }
        }
    }
}

struct OCRServiceTests {
    private static func makeSolidImage(width: Int = 32, height: Int = 32) throws -> CGImage {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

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

    @Test("OCRLanguageCache does not poison cache on nil or empty lookups and caches first non-empty resolution")
    func languageCacheSkipsFailuresAndCachesNonEmptySuccess() {
        let cache = OCRLanguageCache()
        var calls = 0

        let first = cache.resolve {
            calls += 1
            return nil
        }
        #expect(first.isEmpty)

        let second = cache.resolve {
            calls += 1
            return ["de-DE"]
        }
        #expect(second.isEmpty)

        let third = cache.resolve {
            calls += 1
            return ["en-US", "zh-Hans"]
        }
        #expect(third == ["zh-Hans", "en-US"])

        let fourth = cache.resolve {
            calls += 1
            return ["fr-FR"]
        }
        #expect(fourth == ["zh-Hans", "en-US"])
        #expect(calls == 3)
    }

    @Test("mergeRecognizedLines filters blank lines and joins with newlines")
    func mergesLines() {
        let merged = OCRService.mergeRecognizedLines(["  Hello ", "", "   ", "World"])
        #expect(merged == "Hello\nWorld")
        #expect(OCRService.mergeRecognizedLines(["  ", "\n"]).isEmpty)
    }

    @Test("makeWarmupImage generates a non-blank high-contrast sample bitmap")
    func warmupImageGeneration() throws {
        let image = try #require(OCRService.makeWarmupImage())
        #expect(image.width == 256)
        #expect(image.height == 64)

        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        var darkPixels = 0
        var lightPixels = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = pixels[offset]
            let green = pixels[offset + 1]
            let blue = pixels[offset + 2]
            if red < 80, green < 80, blue < 80 {
                darkPixels += 1
            } else if red > 220, green > 220, blue > 220 {
                lightPixels += 1
            }
        }
        #expect(darkPixels > 100)
        #expect(lightPixels > 1000)
    }

    @MainActor
    @Test("Pre-cancelled OCR task does not invoke Vision performer and throws CancellationError")
    func cancelledOCRTaskDoesNotReturnLateResult() async throws {
        let image = try Self.makeSolidImage()
        let invoked = OSAllocatedUnfairLock(initialState: false)
        let service = OCRService(
            languageCache: OCRLanguageCache(),
            supportedLanguagesProvider: { ["zh-Hans", "en-US"] },
            requestPerformer: { _, _ in
                invoked.withLock { $0 = true }
            }
        )
        let task = Task {
            try await service.recognizeText(in: image)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(!invoked.withLock { $0 })
    }

    @Test("Non-cancellation Vision errors map to OCRError.recognitionFailed")
    func nonCancellationErrorsMapToRecognitionFailed() async throws {
        let image = try Self.makeSolidImage()
        let service = OCRService(
            languageCache: OCRLanguageCache(),
            supportedLanguagesProvider: { ["zh-Hans", "en-US"] },
            requestPerformer: { _, _ in
                throw NSError(
                    domain: "PinSnapTests.OCR",
                    code: 42,
                    userInfo: [NSLocalizedDescriptionKey: "synthetic-vision-failure"]
                )
            }
        )
        await #expect(throws: OCRError.recognitionFailed("synthetic-vision-failure")) {
            try await service.recognizeText(in: image)
        }
    }

    @Test("Cancelling an in-flight OCR request invokes request.cancel() and throws CancellationError")
    func cancellingInFlightRequestMapsToCancellationError() async throws {
        let image = try Self.makeSolidImage()
        let started = OCRAsyncSignal()
        let release = DispatchSemaphore(value: 0)
        let performedRequestID = OSAllocatedUnfairLock<ObjectIdentifier?>(initialState: nil)
        let cancelledRequestID = OSAllocatedUnfairLock<ObjectIdentifier?>(initialState: nil)
        let service = OCRService(
            languageCache: OCRLanguageCache(),
            supportedLanguagesProvider: { ["zh-Hans", "zh-Hant", "en-US"] },
            requestPerformer: { _, request in
                let requestID = ObjectIdentifier(request)
                performedRequestID.withLock { $0 = requestID }
                started.signal()
                _ = release.wait(timeout: .now() + 2)
                throw NSError(
                    domain: VNErrorDomain,
                    code: VNErrorCode.requestCancelled.rawValue,
                    userInfo: nil
                )
            },
            requestCanceller: { request in
                let requestID = ObjectIdentifier(request)
                cancelledRequestID.withLock { $0 = requestID }
                request.cancel()
            }
        )

        let task = Task {
            try await service.recognizeText(in: image)
        }
        await started.wait()
        task.cancel()
        release.signal()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        let performed = try #require(performedRequestID.withLock { $0 })
        #expect(cancelledRequestID.withLock { $0 } == performed)
    }

    @Test("Concurrent OCR calls use isolated cancellation boxes so cancelling one does not cancel the other")
    func concurrentRecognitionsCancelIndependently() async throws {
        let image = try Self.makeSolidImage()
        let callIndex = OSAllocatedUnfairLock(initialState: 0)
        let firstStarted = OCRAsyncSignal()
        let firstRelease = DispatchSemaphore(value: 0)
        let secondStarted = OCRAsyncSignal()
        let secondRelease = DispatchSemaphore(value: 0)

        let service = OCRService(
            languageCache: OCRLanguageCache(),
            supportedLanguagesProvider: { ["zh-Hans", "en-US"] },
            requestPerformer: { _, _ in
                let index = callIndex.withLock { value -> Int in
                    value += 1
                    return value
                }
                if index == 1 {
                    firstStarted.signal()
                    _ = firstRelease.wait(timeout: .now() + 2)
                    throw NSError(
                        domain: VNErrorDomain,
                        code: VNErrorCode.requestCancelled.rawValue,
                        userInfo: nil
                    )
                }
                secondStarted.signal()
                _ = secondRelease.wait(timeout: .now() + 2)
                // Returning with zero Vision observations yields OCRError.noTextFound (not CancellationError).
            }
        )

        let firstTask = Task { try await service.recognizeText(in: image) }
        await firstStarted.wait()

        let secondTask = Task { try await service.recognizeText(in: image) }
        await secondStarted.wait()

        firstTask.cancel()
        firstRelease.signal()
        secondRelease.signal()

        await #expect(throws: CancellationError.self) {
            try await firstTask.value
        }
        await #expect(throws: OCRError.noTextFound) {
            try await secondTask.value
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
