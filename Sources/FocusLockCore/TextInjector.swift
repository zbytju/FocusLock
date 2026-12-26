import Foundation
import AppKit
import ApplicationServices

/// Injects Unicode / Chinese text directly into a background PID with ZERO focus switching.
public enum TextInjector {
    private static var savedClipboardBeforeBurst: [[NSPasteboard.PasteboardType: Data]]? = nil
    private static var lastInjectedChangeCount: Int? = nil
    private static var pendingRestoreWorkItem: DispatchWorkItem? = nil

    @discardableResult
    public static func inject(text: String, to pid: pid_t, mode: TextDeliveryMode) -> Bool {
        guard !text.isEmpty else { return false }
        switch mode {
        case .smart:
            // Try AX direct write ONLY when verified to actually mutate the focused element;
            // otherwise fall back to burst-safe stealth Cmd+V paste (universally compatible with Chrome/Electron/WeChat/etc.).
            if injectViaAXSelectedText(text: text, pid: pid, verifyMutation: true) {
                return true
            }
            return injectViaStealthPaste(text: text, pid: pid)
        case .unicodeEvent:
            return injectViaUnicodeCGEvent(text: text, pid: pid)
        case .axDirect:
            return injectViaAXSelectedText(text: text, pid: pid, verifyMutation: false)
        case .stealthPaste:
            return injectViaStealthPaste(text: text, pid: pid)
        }
    }

    /// Writes text directly into the background app's focused AX text control via kAXSelectedTextAttribute.
    /// When `verifyMutation` is true, reads back value/length to avoid Chromium/Electron silent no-op success.
    public static func injectViaAXSelectedText(text: String, pid: pid_t, verifyMutation: Bool = true) -> Bool {
        let appElem = AXUIElementCreateApplication(pid)
        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(appElem, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard focusErr == .success, let focusedObj = focusedRef else {
            return false
        }
        let focusedElem = focusedObj as! AXUIElement

        var isSettable: DarwinBoolean = false
        let settableErr = AXUIElementIsAttributeSettable(focusedElem, kAXSelectedTextAttribute as CFString, &isSettable)
        guard settableErr == .success, isSettable.boolValue else {
            return false
        }

        let beforeValue = verifyMutation ? readAXStringValue(focusedElem) : nil
        let beforeCount = verifyMutation ? readAXCharCount(focusedElem) : nil

        let writeErr = AXUIElementSetAttributeValue(focusedElem, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
        guard writeErr == .success else { return false }

        if verifyMutation {
            let afterValue = readAXStringValue(focusedElem)
            let afterCount = readAXCharCount(focusedElem)
            if let b = beforeValue, let a = afterValue {
                return a != b
            }
            if let bc = beforeCount, let ac = afterCount {
                return ac != bc
            }
            // Unable to confirm mutation -> do not falsely report success
            return false
        }
        return true
    }

    private static func readAXStringValue(_ elem: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXValueAttribute as CFString, &ref) == .success,
              let s = ref as? String else {
            return nil
        }
        return s
    }

    private static func readAXCharCount(_ elem: AXUIElement) -> Int? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(elem, kAXNumberOfCharactersAttribute as CFString, &ref) == .success,
              let num = ref as? NSNumber else {
            return nil
        }
        return num.intValue
    }

    /// Injects Unicode text directly into target PID via CGEventKeyboardSetUnicodeString + postToPid.
    public static func injectViaUnicodeCGEvent(text: String, pid: pid_t) -> Bool {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty else { return false }

        let chunkSize = 16
        var offset = 0
        while offset < utf16.count {
            let end = min(offset + chunkSize, utf16.count)
            let chunk = Array(utf16[offset..<end])

            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                return false
            }

            chunk.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: base)
            }

            down.flags = []
            up.flags = []
            down.setIntegerValueField(.eventSourceUserData, value: FocusLockMarker.injectedMagic)
            up.setIntegerValueField(.eventSourceUserData, value: FocusLockMarker.injectedMagic)

            down.postToPid(pid)
            up.postToPid(pid)
            offset = end
        }
        return true
    }

    /// Burst-safe stealth paste: snapshots original clipboard once per burst, places text on pasteboard,
    /// posts Cmd+V straight to target PID, and restores original clipboard cleanly after burst settles.
    public static func injectViaStealthPaste(text: String, pid: pid_t) -> Bool {
        let dispatchBlock = {
            let pb = NSPasteboard.general
            pendingRestoreWorkItem?.cancel()

            // Only snapshot clipboard if we aren't already mid-burst
            if savedClipboardBeforeBurst == nil {
                var savedItems: [[NSPasteboard.PasteboardType: Data]] = []
                if let existing = pb.pasteboardItems {
                    for item in existing {
                        var dict: [NSPasteboard.PasteboardType: Data] = [:]
                        for type in item.types {
                            if let data = item.data(forType: type) {
                                dict[type] = data
                            }
                        }
                        if !dict.isEmpty {
                            savedItems.append(dict)
                        }
                    }
                }
                savedClipboardBeforeBurst = savedItems
            }

            pb.clearContents()
            pb.setString(text, forType: .string)
            let expectedChangeCount = pb.changeCount
            lastInjectedChangeCount = expectedChangeCount

            // Send Cmd+V (virtualKey 9 = 'v') straight to background PID
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) {
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.setIntegerValueField(.eventSourceUserData, value: FocusLockMarker.injectedMagic)
                up.setIntegerValueField(.eventSourceUserData, value: FocusLockMarker.injectedMagic)
                down.postToPid(pid)
                up.postToPid(pid)
            }

            let restoreWork = DispatchWorkItem {
                let currentPB = NSPasteboard.general
                defer {
                    savedClipboardBeforeBurst = nil
                    lastInjectedChangeCount = nil
                    pendingRestoreWorkItem = nil
                }
                guard let saved = savedClipboardBeforeBurst,
                      let expected = lastInjectedChangeCount,
                      currentPB.changeCount == expected else {
                    return
                }
                currentPB.clearContents()
                if !saved.isEmpty {
                    let restored: [NSPasteboardItem] = saved.map { dict in
                        let item = NSPasteboardItem()
                        for (type, data) in dict {
                            item.setData(data, forType: type)
                        }
                        return item
                    }
                    currentPB.writeObjects(restored)
                }
            }
            pendingRestoreWorkItem = restoreWork
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: restoreWork)
        }

        if Thread.isMainThread {
            dispatchBlock()
        } else {
            DispatchQueue.main.async(execute: dispatchBlock)
        }
        return true
    }
}
