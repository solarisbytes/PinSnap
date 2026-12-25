import AppKit

extension AppDelegate {
    func handleIncomingURLCommand(_ url: URL) {
        do {
            let command = try URLCommandRouter.parse(url)
            logger.info("Received URL command: \(command.logName, privacy: .public)")
            dispatchURLCommand(command)
        } catch let error as URLCommandError {
            logger.error("Rejected invalid URL command: \(error.errorCode, privacy: .public)")
        } catch {
            logger.error("Rejected invalid URL command: invalid")
        }
    }

    private func dispatchURLCommand(_ command: URLCommand) {
        if dispatchPinURLCommand(command) { return }
        switch command {
        case .capture: startImmediateCapture(autoOCR: false)
        case .captureOCR: startImmediateCapture(autoOCR: true)
        case let .delayedCapture(seconds): startDelayedCapture(seconds: seconds)
        case let .openWhiteboard(hex, width, height):
            openWhiteboard(colorHex: hex, width: width, height: height)
        case .openCodeCard:
            openCodeCardFromClipboardOrBlank()
        default: break
        }
    }

    private func dispatchPinURLCommand(_ command: URLCommand) -> Bool {
        switch command {
        case .pinClipboard: handlePinAction()
        case .togglePinsVisibility: toggleAllPinsVisibility()
        case .showAllPins: pinManager.showAllPins()
        case .hideAllPins: pinManager.hideAllPins()
        case .closeAllPins: closeAllPins()
        case .reopenLastClosedPin: reopenLastClosedPin()
        case .restoreAllMouseEvents: restoreAllMouseEvents()
        default: return false
        }
        return true
    }
}
