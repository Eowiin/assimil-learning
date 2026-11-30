import AppKit

// Usage : swift tools/make-icon.swift
//
// Régénère l'icône lalalang (AppIcon) depuis les SVG de tools/icone/ : claire, sombre,
// teintée (iOS 18+). Les deux formes en miroir sont un « ll », deux voix qui se
// répondent. PNG 1024 × 1024 sans couche alpha, comme le veut l'App Store.
let size = 1024
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let out = root.appendingPathComponent("AssimilES/Assets.xcassets/AppIcon.appiconset")

for variant in ["light", "dark", "tinted"] {
    let svg = root.appendingPathComponent("tools/icone/\(variant).svg")
    guard let image = NSImage(contentsOf: svg) else { fatalError("SVG illisible : \(svg.path)") }
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!
        .write(to: out.appendingPathComponent("AppIcon-\(variant).png"))
    print("AppIcon-\(variant).png")
}
