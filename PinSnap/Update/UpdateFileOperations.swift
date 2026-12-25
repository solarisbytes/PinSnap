import Darwin
import Foundation

nonisolated struct UpdateFileOperations: Sendable {
    var createDirectory: @Sendable (URL, Bool) throws -> Void
    var copyItem: @Sendable (URL, URL) throws -> Void
    var swapItems: @Sendable (URL, URL) throws -> Void
    var removeItem: @Sendable (URL) throws -> Void

    static let live = UpdateFileOperations(
        createDirectory: { url, withIntermediates in
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: withIntermediates
            )
        },
        copyItem: { source, destination in
            try FileManager.default.copyItem(at: source, to: destination)
        },
        swapItems: { first, second in
            let result = renamex_np(first.path, second.path, UInt32(RENAME_SWAP))
            let errorCode = errno
            guard result == 0 else {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(errorCode),
                    userInfo: nil
                )
            }
        },
        removeItem: { url in
            try FileManager.default.removeItem(at: url)
        }
    )
}
