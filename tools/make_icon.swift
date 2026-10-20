// 앱 아이콘 원본(1024px PNG) 생성: swift tools/make_icon.swift <출력.png>
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// macOS 아이콘 그리드 기준 여백
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
NSColor.white.setFill()
path.fill()
NSGraphicsContext.current?.restoreGraphicsState()

NSGradient(starting: NSColor(calibratedRed: 1.00, green: 0.55, blue: 0.75, alpha: 1),
           ending: NSColor(calibratedRed: 0.93, green: 0.27, blue: 0.56, alpha: 1))!
    .draw(in: path, angle: -90)

// 글자
let para = NSMutableParagraphStyle()
para.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 470, weight: .heavy),
    .foregroundColor: NSColor.white,
    .paragraphStyle: para,
]
let text = NSAttributedString(string: "맞", attributes: attrs)
let th = text.size().height
text.draw(in: NSRect(x: rect.minX, y: rect.midY - th / 2 + 40, width: rect.width, height: th))

// 교정 밑줄
let underline = NSBezierPath()
underline.lineWidth = 34
underline.lineCapStyle = .round
underline.move(to: NSPoint(x: rect.midX - 210, y: rect.minY + 175))
underline.curve(to: NSPoint(x: rect.midX + 210, y: rect.minY + 175),
                controlPoint1: NSPoint(x: rect.midX - 70, y: rect.minY + 135),
                controlPoint2: NSPoint(x: rect.midX + 70, y: rect.minY + 215))
NSColor(calibratedRed: 1, green: 0.85, blue: 0.25, alpha: 1).setStroke()
underline.stroke()

image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
