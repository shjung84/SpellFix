import AppKit
import Carbon

// MARK: - 전역 단축키

private func hotKeyHandler(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hk = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                      nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
    let id = hk.id
    DispatchQueue.main.async { HotKeys.shared.fire(id) }
    return noErr
}

final class HotKeys {
    static let shared = HotKeys()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var installed = false

    @discardableResult
    func register(id: UInt32, keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> Bool {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, nil)
            installed = true
        }
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x5350_4C46), id: id)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let r = ref else { return false }
        refs[id] = r
        handlers[id] = handler
        return true
    }

    func unregister(id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        handlers[id] = nil
    }

    func fire(_ id: UInt32) { handlers[id]?() }
}

// MARK: - 키 입력 전송

enum Keyboard {
    static func press(_ key: Int, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    /// 단축키 누른 손을 뗄 때까지 대기 (최대 1초). 안 기다리면 ⌥⌘C 로 들어감
    static func whenModifiersReleased(tries: Int = 0, _ block: @escaping () -> Void) {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if flags.intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl]).isEmpty || tries > 50 {
            block()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { whenModifiersReleased(tries: tries + 1, block) }
        }
    }
}

// MARK: - 클립보드

enum Clipboard {
    typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    static func snapshot() -> Snapshot {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
    }

    static func restore(_ snap: Snapshot) {
        let pb = NSPasteboard.general
        pb.clearContents()
        guard !snap.isEmpty else { return }
        let items: [NSPasteboardItem] = snap.map { d in
            let item = NSPasteboardItem()
            for (t, v) in d { item.setData(v, forType: t) }
            return item
        }
        pb.writeObjects(items)
    }

    static func set(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// ⌘C 전송 후 클립보드 변경 대기. 변경 없으면 nil
    static func copySelection(_ completion: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let before = pb.changeCount
        Keyboard.press(kVK_ANSI_C, flags: .maskCommand)
        var tries = 0
        func poll() {
            if pb.changeCount != before { return completion(pb.string(forType: .string)) }
            tries += 1
            if tries > 30 { return completion(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll)
        }
        poll()
    }
}

// MARK: - 손쉬운 사용 권한

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func prompt() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
