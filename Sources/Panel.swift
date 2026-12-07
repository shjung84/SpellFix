import AppKit

private extension NSAttributedString.Key {
    static let partIndex = NSAttributedString.Key("spellPartIndex")
}

/// 교정 구간 클릭 감지용 텍스트 뷰
final class PartTextView: NSTextView {
    var onPartClick: ((Int) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let tp = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        var frac: CGFloat = 0
        let g = lm.glyphIndex(for: tp, in: tc, fractionOfDistanceThroughGlyph: &frac)
        guard lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).contains(tp) else { return }
        let ci = lm.characterIndexForGlyph(at: g)
        if ci < ts.length, let idx = ts.attribute(.partIndex, at: ci, effectiveRange: nil) as? Int {
            onPartClick?(idx)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage else { return }
        ts.enumerateAttribute(.partIndex, in: NSRange(location: 0, length: ts.length)) { v, range, _ in
            guard v != nil else { return }
            let gr = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: gr, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { rect, _ in
                self.addCursorRect(rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y), cursor: .pointingHand)
            }
        }
    }
}

/// 포커스를 뺏지 않는 결과 패널. 원래 앱의 텍스트 선택 상태 유지 목적
final class ResultPanel: NSPanel {
    var onApply: ((String) -> Void)?
    var onCancel: (() -> Void)?

    private static let width: CGFloat = 520
    private static let inner: CGFloat = width - 32
    private static let font = NSFont.systemFont(ofSize: 15)

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let originalHeader = ResultPanel.header("원문")
    private let resultHeader = ResultPanel.header("교정 결과  ·  색칠된 부분 클릭 시 원래대로/교정 전환")
    private let originalView = PartTextView(frame: NSRect(x: 0, y: 0, width: inner, height: 20))
    private let resultView = PartTextView(frame: NSRect(x: 0, y: 0, width: inner, height: 20))
    private lazy var originalScroll = ResultPanel.scroll(originalView)
    private lazy var resultScroll = ResultPanel.scroll(resultView)
    private var originalHeight: NSLayoutConstraint!
    private var resultHeight: NSLayoutConstraint!
    private let legend = ResultPanel.makeLegend()
    private let hintLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "취소", target: nil, action: nil)
    private let applyButton = NSButton(title: "적용", target: nil, action: nil)
    private let stack = NSStackView()

    private var parts: [Part] = []
    private var sourceText = ""
    private var pasteBack = true

    var hasResult: Bool { !parts.isEmpty }
    var finalText: String { parts.map { $0.output }.joined() }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                   styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { standardWindowButton($0)?.isHidden = true }

        let bg = NSVisualEffectView()
        bg.material = .popover
        bg.state = .active
        bg.blendingMode = .behindWindow
        contentView = bg

        titleLabel.font = .boldSystemFont(ofSize: 15)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = Self.inner
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor

        cancelButton.target = self
        cancelButton.action = #selector(cancelClicked)
        applyButton.target = self
        applyButton.action = #selector(applyClicked)
        applyButton.bezelStyle = .rounded
        cancelButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"

        resultView.onPartClick = { [weak self] i in self?.toggle(i) }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bottom = NSStackView(views: [hintLabel, spacer, cancelButton, applyButton])
        bottom.orientation = .horizontal
        bottom.spacing = 8

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 16, bottom: 14, right: 16)
        [titleLabel, detailLabel, originalHeader, originalScroll, resultHeader, resultScroll, legend, bottom].forEach { stack.addArrangedSubview($0) }
        stack.setCustomSpacing(10, after: detailLabel)
        stack.setCustomSpacing(10, after: originalScroll)
        stack.setCustomSpacing(12, after: legend)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(stack)

        originalHeight = originalScroll.heightAnchor.constraint(equalToConstant: 30)
        resultHeight = resultScroll.heightAnchor.constraint(equalToConstant: 30)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: bg.topAnchor),
            stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            originalScroll.widthAnchor.constraint(equalToConstant: Self.inner),
            resultScroll.widthAnchor.constraint(equalToConstant: Self.inner),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.inner),
            bottom.widthAnchor.constraint(equalToConstant: Self.inner),
            originalHeight, resultHeight,
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // MARK: 상태별 표시

    func showLoading(_ text: String, pasteBack: Bool) {
        self.pasteBack = pasteBack
        sourceText = text
        parts = []
        titleLabel.stringValue = "검사 중…"
        detailLabel.isHidden = true
        setText(originalView, NSAttributedString(string: text, attributes: Self.baseAttrs), height: originalHeight)
        originalHeader.isHidden = false
        originalScroll.isHidden = false
        resultHeader.isHidden = true
        resultScroll.isHidden = true
        legend.isHidden = true
        hintLabel.stringValue = "esc 취소"
        applyButton.isHidden = true
        present()
    }

    func showResult(_ parts: [Part]) {
        self.parts = parts
        let count = parts.filter { $0.isChange }.count
        if count == 0 {
            showMessage("✓ 고칠 것 없음", detail: nil, keepOriginal: true)
            return
        }
        titleLabel.stringValue = "\(count)곳 교정"
        detailLabel.isHidden = true
        originalHeader.isHidden = false
        originalScroll.isHidden = false
        resultHeader.isHidden = false
        resultScroll.isHidden = false
        legend.isHidden = false
        applyButton.isHidden = false
        applyButton.title = pasteBack ? "적용" : "복사"
        hintLabel.stringValue = pasteBack ? "↵ 바로 적용   esc 취소" : "↵ 클립보드에 복사   esc 취소"
        render()
        present()
    }

    func showMessage(_ title: String, detail: String?, keepOriginal: Bool = false) {
        if !keepOriginal { parts = [] }
        titleLabel.stringValue = title
        detailLabel.stringValue = detail ?? ""
        detailLabel.isHidden = detail == nil
        originalHeader.isHidden = !keepOriginal
        originalScroll.isHidden = !keepOriginal
        resultHeader.isHidden = true
        resultScroll.isHidden = true
        legend.isHidden = true
        applyButton.isHidden = true
        hintLabel.stringValue = "↵ / esc 닫기"
        present()
    }

    // MARK: 동작

    @objc private func applyClicked() { confirm() }
    @objc private func cancelClicked() { onCancel?() }

    /// ↵ 처리. 바뀐 게 없으면 취소와 동일
    func confirm() {
        let text = finalText
        if parts.isEmpty || text == sourceText { onCancel?() } else { onApply?(text) }
    }

    private func toggle(_ i: Int) {
        guard parts.indices.contains(i) else { return }
        parts[i].accepted.toggle()
        render()
        present()
    }

    private func render() {
        let orig = NSMutableAttributedString()
        let res = NSMutableAttributedString()
        for (i, p) in parts.enumerated() {
            var oa = Self.baseAttrs
            var ra = Self.baseAttrs
            if p.isChange, let m = p.mark {
                oa[.underlineStyle] = NSUnderlineStyle.thick.rawValue
                oa[.underlineColor] = m.color
                ra[.partIndex] = i
                if p.accepted {
                    ra[.foregroundColor] = m.color
                    ra[.backgroundColor] = m.color.withAlphaComponent(0.13)
                } else {
                    ra[.foregroundColor] = NSColor.secondaryLabelColor
                    ra[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
                    ra[.underlineColor] = NSColor.secondaryLabelColor
                }
            }
            orig.append(NSAttributedString(string: p.original, attributes: oa))
            res.append(NSAttributedString(string: p.output.isEmpty ? "∅" : p.output, attributes: ra))
        }
        setText(originalView, orig, height: originalHeight)
        setText(resultView, res, height: resultHeight)
        let changed = parts.filter { $0.isChange }
        let accepted = changed.filter { $0.accepted }.count
        titleLabel.stringValue = accepted == changed.count ? "\(changed.count)곳 교정" : "\(changed.count)곳 중 \(accepted)곳 적용"
    }

    private func setText(_ tv: PartTextView, _ s: NSAttributedString, height: NSLayoutConstraint) {
        tv.textStorage?.setAttributedString(s)
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let h = lm.usedRect(for: tc).height + tv.textContainerInset.height * 2
        height.constant = min(max(h, 30), 220)
        tv.window?.invalidateCursorRects(for: tv)
    }

    /// 상단 위치 고정한 채 크기 갱신. 화면 밖으로 나가면 안쪽으로 이동. 처음엔 마우스 근처에 표시
    private func present() {
        contentView?.layoutSubtreeIfNeeded()
        let size = stack.fittingSize
        if isVisible {
            var y = frame.maxY - size.height
            // 아래로 커지다 화면 밖으로 잘리면 위로 밀어 올림
            if let vf = (screen ?? NSScreen.main)?.visibleFrame {
                y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
            }
            setFrame(NSRect(x: frame.minX, y: y, width: size.width, height: size.height), display: true)
        } else {
            let m = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main
            let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = m.x - size.width / 2
            var y = m.y - size.height - 24
            if y < vf.minY { y = m.y + 24 }
            x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
            y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
            setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
            orderFrontRegardless()
        }
    }

    // MARK: 구성 요소

    private static var baseAttrs: [NSAttributedString.Key: Any] {
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = 3
        return [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: ps]
    }

    private static func header(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 11, weight: .semibold)
        l.textColor = .secondaryLabelColor
        return l
    }

    private static func scroll(_ tv: PartTextView) -> NSScrollView {
        tv.isEditable = false
        tv.isSelectable = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)

        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.drawsBackground = true
        sv.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.5)
        sv.borderType = .noBorder
        sv.wantsLayer = true
        sv.layer?.cornerRadius = 6
        sv.documentView = tv
        return sv
    }

    private static func makeLegend() -> NSStackView {
        let items: [(Mark, String)] = [(.spelling, "맞춤법"), (.spacing, "띄어쓰기"), (.standard, "표준어 의심"), (.statistical, "통계적 교정")]
        let views: [NSView] = items.map { m, s in
            let l = NSTextField(labelWithString: "")
            l.attributedStringValue = NSAttributedString(string: "● \(s)", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let dot = NSMutableAttributedString(attributedString: l.attributedStringValue)
            dot.addAttribute(.foregroundColor, value: m.color, range: NSRange(location: 0, length: 1))
            l.attributedStringValue = dot
            return l
        }
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 12
        return s
    }

}
