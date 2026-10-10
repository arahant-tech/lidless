import AppKit

// 사용법: IconMaker <출력 .iconset 폴더> [미리보기 폴더]
// 앱 아이콘(.iconset)과, 메뉴 막대 아이콘 미리보기 PNG 를 만든다.

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write("usage: IconMaker <out.iconset> [previewDir]\n".data(using: .utf8)!)
    exit(1)
}

func renderPNG(pixelsWide: Int, pixelsHigh: Int, to path: String, draw: (NSRect) -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

// 앱 아이콘: 밤하늘 그라데이션 위에 뜬 눈
let iconset = arguments[1]
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try renderPNG(pixelsWide: px, pixelsHigh: px, to: "\(iconset)/\(name).png") { rect in
        let s = rect.width
        let inset = s * 100 / 1024 // 애플 아이콘 그리드의 여백
        let body = rect.insetBy(dx: inset, dy: inset)
        let background = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
        NSGradient(starting: NSColor(red: 0.27, green: 0.30, blue: 0.68, alpha: 1),
                   ending: NSColor(red: 0.07, green: 0.08, blue: 0.20, alpha: 1))!
            .draw(in: background, angle: -90)

        let eyeWidth = body.width * 0.70
        let eyeHeight = eyeWidth * EyeIcon.designSize.height / EyeIcon.designSize.width
        EyeIcon.draw(openness: 1,
                     in: NSRect(x: body.midX - eyeWidth / 2, y: body.midY - eyeHeight / 2,
                                width: eyeWidth, height: eyeHeight),
                     color: .white)
    }
}

// 메뉴 막대 아이콘 미리보기 (8배 확대, 밝은/어두운 배경)
if arguments.count >= 3 {
    let previewDir = arguments[2]
    try FileManager.default.createDirectory(atPath: previewDir, withIntermediateDirectories: true)
    let steps: [CGFloat] = [1, 0.66, 0.33, 0]
    let scale: CGFloat = 8
    let cellW = EyeIcon.designSize.width * scale, cellH = EyeIcon.designSize.height * scale
    for (suffix, bg, fg) in [("light", NSColor(white: 0.93, alpha: 1), NSColor.black),
                             ("dark", NSColor(white: 0.16, alpha: 1), NSColor.white)] {
        try renderPNG(pixelsWide: Int(cellW * CGFloat(steps.count) + 40 * CGFloat(steps.count + 1)),
                      pixelsHigh: Int(cellH + 80),
                      to: "\(previewDir)/menubar-\(suffix).png") { rect in
            bg.setFill()
            rect.fill()
            for (i, o) in steps.enumerated() {
                let x = 40 + CGFloat(i) * (cellW + 40)
                EyeIcon.draw(openness: o, in: NSRect(x: x, y: 40, width: cellW, height: cellH), color: fg)
            }
        }
    }
}
