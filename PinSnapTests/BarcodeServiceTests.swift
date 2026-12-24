import CoreGraphics
import CoreImage
import Foundation
@testable import PinSnap
import Testing

struct BarcodeServiceTests {
    @Test("mergePayloads 去除空白与重复项并保持首次出现顺序")
    func mergeAndDeduplicate() {
        let input = ["  https://example.com  ", "", "   ", "ABC-123", "https://example.com", "XYZ-789"]
        let merged = BarcodeService.mergePayloads(input)
        #expect(merged == ["https://example.com", "ABC-123", "XYZ-789"])
        #expect(BarcodeService.formatClipboardText(from: input) == "https://example.com\nABC-123\nXYZ-789")
    }

    @Test("webURL 仅接受单个合法 http/https URL")
    func webURLFiltering() {
        #expect(BarcodeService.webURL(from: ["https://example.com/path"]) == URL(string: "https://example.com/path"))
        #expect(BarcodeService.webURL(from: ["http://localhost:8080"]) == URL(string: "http://localhost:8080"))
        // 多个载荷时不提示自动打开链接
        #expect(BarcodeService.webURL(from: ["https://a.com", "https://b.com"]) == nil)
        // 拒绝非 web scheme，防止恶意二维码诱导执行
        #expect(BarcodeService.webURL(from: ["javascript:alert(1)"]) == nil)
        #expect(BarcodeService.webURL(from: ["file:///etc/passwd"]) == nil)
        #expect(BarcodeService.webURL(from: ["plain text"]) == nil)
    }

    @Test("detectBarcodes 可离线识别生成的二维码，空白图抛出 noBarcodeFound")
    func detectBarcodesOffline() async throws {
        let qrFilter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        qrFilter.setValue(Data("https://example.com/pinsnap".utf8), forKey: "inputMessage")
        qrFilter.setValue("M", forKey: "inputCorrectionLevel")
        let qrCI = try #require(qrFilter.outputImage)
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let padded = qrCI.composited(over: CIImage(color: .white).cropped(to: qrCI.extent.insetBy(dx: -32, dy: -32)))
        let ciContext = CIContext()
        let qrImage = try #require(ciContext.createCGImage(padded, from: padded.extent))

        let service = BarcodeService()
        let results = try await service.detectBarcodes(in: qrImage)
        #expect(results == ["https://example.com/pinsnap"])

        let blankCI = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 120, height: 120))
        let blankImage = try #require(ciContext.createCGImage(blankCI, from: blankCI.extent))
        do {
            _ = try await service.detectBarcodes(in: blankImage)
            Issue.record("空白图像应抛出 BarcodeError.noBarcodeFound")
        } catch let error as BarcodeError {
            #expect(error == .noBarcodeFound)
        }
    }
}
