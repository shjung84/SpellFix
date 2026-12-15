import AppKit
import Carbon

private enum HotKeyID {
    static let check: UInt32 = 1
    static let confirm: UInt32 = 2
    static let confirmPad: UInt32 = 3
    static let cancel: UInt32 = 4
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let updater = Updater()
    private let versionItem = NSMenuItem(title: "버전 \(Updater.current)", action: nil, keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let speller = NaverSpeller()
    private let panel = ResultPanel()
    private var savedClipboard: Clipboard.Snapshot?
    private var copiedChangeCount: Int?
    private var pasteBack = true
    private var token = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()

        let ok = HotKeys.shared.register(id: HotKeyID.check, keyCode: kVK_ANSI_K, modifiers: cmdKey | optionKey) { [weak self] in
            self?.checkSelection()
        }
        if !ok { NSLog("⌥⌘K 등록 실패") }

        panel.onApply = { [weak self] text in self?.apply(text) }
        panel.onCancel = { [weak self] in self?.close(restoreClipboard: true) }

        if !Accessibility.isTrusted { Accessibility.prompt() }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // 앱 아이콘과 같은 '맞' 글자. 입력 소스 표시(Abc)와 구분 목적
        statusItem.button?.attributedTitle = NSAttributedString(string: "맞", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold)])
        statusItem.button?.setAccessibilityLabel("맞춤법 검사")

        let menu = NSMenu()
        let check = NSMenuItem(title: "선택한 텍스트 검사", action: #selector(checkSelectionFromMenu), keyEquivalent: "k")
        check.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(check)
        menu.addItem(NSMenuItem(title: "클립보드 텍스트 검사", action: #selector(checkClipboard), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "손쉬운 사용 권한 설정…", action: #selector(openAccessibility), keyEquivalent: ""))
        menu.addItem(.separator())
        versionItem.isEnabled = false
        updateItem.action = #selector(openUpdate)
        updateItem.isHidden = true
        menu.addItem(versionItem)
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.items.forEach { if $0.action != #selector(NSApplication.terminate(_:)) { $0.target = self } }
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        checkUpdate()
    }

    // MARK: 업데이트 확인

    func menuWillOpen(_ menu: NSMenu) { checkUpdate() }

    private func checkUpdate() {
        updater.checkIfNeeded { [weak self] in self?.refreshVersionItems() }
    }

    private func refreshVersionItems() {
        if let r = updater.newer {
            versionItem.title = "버전 \(Updater.current)"
            updateItem.title = "새 버전 v\(r.version) 받기…"
            updateItem.isHidden = false
        } else {
            versionItem.title = "버전 \(Updater.current) · 최신 버전 사용 중"
            updateItem.isHidden = true
        }
    }

    @objc private func openUpdate() {
        if let url = updater.newer?.url { NSWorkspace.shared.open(url) }
    }

    // MARK: 검사 시작

    @objc private func checkSelectionFromMenu() {
        // 메뉴 닫히고 원래 앱에 포커스 돌아온 뒤 복사
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.checkSelection() }
    }

    private func checkSelection() {
        guard Accessibility.isTrusted else {
            Accessibility.prompt()
            panel.showMessage("손쉬운 사용 권한 필요", detail: "시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 '맞춤법검사'를 켜줘. 켠 뒤 다시 ⌥⌘K")
            enableModalKeys()
            return
        }
        if panel.isVisible { close(restoreClipboard: true) }

        Keyboard.whenModifiersReleased {
            self.savedClipboard = Clipboard.snapshot()
            Clipboard.copySelection { text in
                guard let text = text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.restoreClipboard()
                    self.panel.showMessage("선택된 텍스트 없음", detail: "글자를 드래그하거나 ⌘A 로 선택한 뒤 다시 ⌥⌘K. 텍스트 박스가 따로 있는 앱(캡컷 등)은 더블클릭해 편집 상태로 만든 뒤 선택")
                    self.enableModalKeys()
                    return
                }
                self.copiedChangeCount = NSPasteboard.general.changeCount
                self.start(text, pasteBack: true)
            }
        }
    }

    @objc private func checkClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            panel.showMessage("클립보드에 텍스트 없음", detail: nil)
            enableModalKeys()
            return
        }
        savedClipboard = nil
        start(text, pasteBack: false)
    }

    @objc private func openAccessibility() { Accessibility.openSettings() }

    private func start(_ text: String, pasteBack: Bool) {
        self.pasteBack = pasteBack
        token += 1
        let t = token
        panel.showLoading(text, pasteBack: pasteBack)
        enableModalKeys()
        speller.check(text) { [weak self] r in
            guard let self = self, t == self.token else { return }
            switch r {
            case .success(let parts): self.panel.showResult(parts)
            case .failure(let e): self.panel.showMessage("검사 실패", detail: e.localizedDescription)
            }
        }
    }

    // MARK: 적용/취소

    private func apply(_ text: String) {
        let saved = savedClipboard
        savedClipboard = nil
        copiedChangeCount = nil
        hidePanel()
        Clipboard.set(text)
        guard pasteBack else { return }
        Keyboard.press(kVK_ANSI_V, flags: .maskCommand)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if let s = saved { Clipboard.restore(s) }
        }
    }

    private func close(restoreClipboard: Bool) {
        hidePanel()
        // 창이 떠 있는 동안 캡처·복사 등으로 클립보드가 바뀌었으면 복원 생략
        let untouched = copiedChangeCount == nil || NSPasteboard.general.changeCount == copiedChangeCount
        copiedChangeCount = nil
        if restoreClipboard, untouched { self.restoreClipboard() } else { savedClipboard = nil }
    }

    private func hidePanel() {
        token += 1
        disableModalKeys()
        panel.orderOut(nil)
    }

    private func restoreClipboard() {
        if let s = savedClipboard { Clipboard.restore(s) }
        savedClipboard = nil
    }

    /// 패널이 포커스를 안 가지므로 ↵/esc 를 패널 떠 있는 동안만 전역 단축키로 가로챔
    private func enableModalKeys() {
        let hk = HotKeys.shared
        hk.register(id: HotKeyID.confirm, keyCode: kVK_Return, modifiers: 0) { [weak self] in self?.panel.confirm() }
        hk.register(id: HotKeyID.confirmPad, keyCode: kVK_ANSI_KeypadEnter, modifiers: 0) { [weak self] in self?.panel.confirm() }
        hk.register(id: HotKeyID.cancel, keyCode: kVK_Escape, modifiers: 0) { [weak self] in self?.close(restoreClipboard: true) }
    }

    private func disableModalKeys() {
        [HotKeyID.confirm, HotKeyID.confirmPad, HotKeyID.cancel].forEach { HotKeys.shared.unregister(id: $0) }
    }
}

// MARK: - 진입점

let args = CommandLine.arguments
if args.count > 2, args[1] == "--check" {
    // 터미널 테스트용: SpellFix --check "문장"
    NaverSpeller().check(args[2]) { r in
        switch r {
        case .success(let parts):
            print(parts.map { $0.corrected }.joined())
            for p in parts where p.isChange { print("  \(p.original) → \(p.corrected)  [\(p.mark!)]") }
            exit(0)
        case .failure(let e):
            print("실패: \(e.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
