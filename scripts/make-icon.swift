import AppKit
import Foundation
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
var images: [[String: String]] = []
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = base * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        let inset = CGFloat(pixels) * 0.05
        NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: CGFloat(pixels)-inset*2, height: CGFloat(pixels)-inset*2), xRadius: CGFloat(pixels)*0.2, yRadius: CGFloat(pixels)*0.2).fill()
        if let symbol = NSImage(systemSymbolName: "envelope.fill", accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: CGFloat(pixels)*0.54, weight: .regular).applying(.init(paletteColors: [.white]))) {
            let width = CGFloat(pixels)*0.66
            let height = width * symbol.size.height / symbol.size.width
            symbol.draw(in: NSRect(x: (CGFloat(pixels)-width)/2, y: (CGFloat(pixels)-height)/2, width: width, height: height))
        }
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            let name = "icon-\(base)@\(scale)x.png"; try png.write(to: destination.appendingPathComponent(name))
            images.append(["idiom":"mac","size":"\(base)x\(base)","scale":"\(scale)x","filename":name])
        }
    }
}
let data = try JSONSerialization.data(withJSONObject: ["images":images,"info":["author":"xcode","version":1]], options: .prettyPrinted)
try data.write(to: destination.appendingPathComponent("Contents.json"))
