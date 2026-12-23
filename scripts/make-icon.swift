// Draws the app icon. Usage: swift scripts/make-icon.swift <A|B|C|D> <out.png>   (D is the one in use)
//   A: dark page, Signal-red cursor     B: paper page, dim "#" and Signal cursor     C: Signal-red page, paper cursor
//   D: dark page, dim "#" and Signal cursor
import AppKit
import CoreText

let args = CommandLine.arguments
let variant = args.count > 1 ? args[1] : "A"
let out = args.count > 2 ? args[2] : "icon.png"
func rgb(_ h: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}
let signal = rgb(0xFF5A36), ink = rgb(0x17181A), paper = rgb(0xFBFAF7), dim = rgb(0xBAB7B0)
CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "Resources/Fonts/IBMPlexMono-Bold.ttf") as CFURL, .process, nil)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
// macOS icon grid: an 824-point rounded square centered on a 1024 canvas.
let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
(variant == "A" || variant == "D" ? ink : variant == "B" ? paper : signal).setFill()
plate.fill()
if variant == "B" { dim.withAlphaComponent(0.5).setStroke(); plate.lineWidth = 2; plate.stroke() }

func cursor(x: CGFloat, color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: 312, width: 48, height: 400), xRadius: 24, yRadius: 24).fill()
}
switch variant {
case "B", "D":
    let hash = NSAttributedString(string: "#", attributes: [.font: NSFont(name: "IBMPlexMono-Bold", size: 440)!,
                                                            .foregroundColor: variant == "D" ? rgb(0x5F6065) : dim])
    hash.draw(at: NSPoint(x: 308, y: 512 - hash.size().height / 2 + 6))
    cursor(x: 668, color: signal)
case "C":
    cursor(x: 488, color: paper)
default:
    cursor(x: 488, color: signal)
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
