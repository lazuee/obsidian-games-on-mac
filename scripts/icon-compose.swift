// icon-compose <source .icon> <out.png>: a full-bleed 1024x1024 PNG of an Icon Composer .icon, for a
// build without actool (make-app.sh icns_from_png). Draws what icon.json gives: the background
// fill (a linear gradient top to bottom, or a solid colour) and each visible layer's image, centred
// at its scale and offset (an image's pixels count as points on the 1024-point canvas, as in Icon
// Composer). Glass, shadows and blend modes are left out: they need actool.
//
// Full bleed matters: macOS 26 masks an opaque square icon to its own shape, as it does ROS
// Origin's, but puts one with transparent corners (a PNG that is already rounded, or one that does
// not fill the square) on a grey plate, smaller.
import AppKit
import Foundation

let side = 1024.0

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(("icon-compose: " + message + "\n").data(using: .utf8)!)
    exit(1)
}

/// "srgb:r,g,b,a", "display-p3:r,g,b,a", "extended-srgb:..." or "gray:w,a".
func color(_ spec: String) -> CGColor? {
    let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return nil }
    let c = parts[1].split(separator: ",").compactMap { CGFloat(Double($0.trimmingCharacters(in: .whitespaces)) ?? .nan) }
    guard !c.contains(where: { $0.isNaN }) else { return nil }
    switch (parts[0], c.count) {
    case ("display-p3", 4): return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: c)
    case ("srgb", 4), ("extended-srgb", 4): return CGColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
    case ("gray", 2), ("extended-gray", 2): return CGColor(gray: c[0], alpha: c[1])
    default: return nil
    }
}

let args = CommandLine.arguments
guard args.count == 3 else { fail("usage: icon-compose <source .icon> <out.png>") }
let iconDir = URL(fileURLWithPath: args[1])
guard let data = try? Data(contentsOf: iconDir.appendingPathComponent("icon.json")),
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
else { fail("no readable icon.json in \(iconDir.path)") }

guard let ctx = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fail("no bitmap context") }
ctx.interpolationQuality = .high

// the fill; without one (or "automatic") Icon Composer's default, white
let fill = json["fill"] as? [String: Any]
if let stops = (fill?["linear-gradient"] as? [String])?.compactMap(color), stops.count >= 2,
   let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops as CFArray, locations: nil) {
    // CoreGraphics' origin is bottom left: the first stop at the top
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: 0, y: 0), options: [])
} else if let solid = (fill?["solid"] as? String).flatMap(color) {
    ctx.setFillColor(solid)
    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
} else {
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
}

// layers: groups and layers are listed front to back, so draw them in reverse
var drew = 0
for group in ((json["groups"] as? [[String: Any]]) ?? []).reversed() where (group["hidden"] as? Bool) != true {
    let groupPos = group["position"] as? [String: Any]
    let groupScale = (groupPos?["scale"] as? Double) ?? 1
    for layer in ((group["layers"] as? [[String: Any]]) ?? []).reversed() where (layer["hidden"] as? Bool) != true {
        guard let name = layer["image-name"] as? String else { continue }
        let url = iconDir.appendingPathComponent("Assets").appendingPathComponent(name)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { fail("cannot read \(url.path)") }
        let pos = layer["position"] as? [String: Any]
        let scale = ((pos?["scale"] as? Double) ?? 1) * groupScale
        let t = (pos?["translation-in-points"] as? [Double]) ?? [0, 0]
        let w = Double(image.width) * scale, h = Double(image.height) * scale
        // Icon Composer's y offset points down, CoreGraphics' up
        let rect = CGRect(x: (side - w) / 2 + t[0], y: (side - h) / 2 - (t.count > 1 ? t[1] : 0), width: w, height: h)
        ctx.draw(image, in: rect)
        drew += 1
    }
}
guard drew > 0 else { fail("no image layer in \(iconDir.path)") }

guard let out = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, "public.png" as CFString, 1, nil)
else { fail("cannot write \(args[2])") }
CGImageDestinationAddImage(dest, out, nil)
guard CGImageDestinationFinalize(dest) else { fail("cannot write \(args[2])") }
