// Writes the bundle icon as an .iconset folder (default accent: mist blue).
// Built by build.sh together with Sources/IconRenderer.swift.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let bubble = CommandLine.arguments.count > 2 ? UInt32(CommandLine.arguments[2], radix: 16) ?? 0x7FA6CC : 0x7FA6CC
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    let png = renderMeshIcon(pixels: px, bubbleHex: bubble).representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
print("Wrote \(out)")
