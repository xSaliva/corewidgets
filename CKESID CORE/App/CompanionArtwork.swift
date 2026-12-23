import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum CompanionSkin: String, Codable, CaseIterable, Identifiable {
    case pip, relay, clover, atlas, orion, finn, custom
    var id: Self { self }
    /// Pip and Relay are free; the other characters and your own artwork come with Pro.
    var isFree: Bool { self == .pip || self == .relay }
    var title: String {
        switch self { case .pip: "Pip"; case .relay: "Relay"; case .clover: "Clover"; case .atlas: "Atlas"; case .orion: "Orion"; case .finn: "Finn"; case .custom: "My artwork" }
    }
    var description: String {
        switch self {
        case .pip: "A silver tabby for your desktop."
        case .relay: "A pocket-size walking radio."
        case .clover: "A long-eared hare with a quick step."
        case .atlas: "A little tortoise with a tiled shell."
        case .orion: "A wide-eyed owl on the night shift."
        case .finn: "A tiny whale with a silver tail."
        case .custom: "Your artwork, out for a walk."
        }
    }
}

/// Composed into the same sprite canvas, so clothes follow every turn and pose.
/// The bottom two pixel rows are never painted: Dock contact remains unchanged.
enum PetWearables {
    static func apply(_ accessory: PetWearable, to image: CGImage, skin: CompanionSkin, monochrome: Bool) -> CGImage {
        guard accessory != .none else { return image }
        let side = max(28, min(128, max(image.width, image.height)))
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.scaleBy(x: CGFloat(side) / 28, y: CGFloat(side) / 28)
        context.draw(image, in: CGRect(x: 0, y: 0, width: 28, height: 28))
        let head: CGRect = switch skin {
        case .pip: CGRect(x: 14, y: 6, width: 12, height: 9)
        case .relay: CGRect(x: 8, y: 8, width: 13, height: 9)
        case .clover: CGRect(x: 14, y: 6, width: 11, height: 9)
        case .atlas: CGRect(x: 20, y: 3, width: 7, height: 5)
        case .orion: CGRect(x: 5, y: 7, width: 17, height: 10)
        case .finn: CGRect(x: 13, y: 4, width: 12, height: 8)
        case .custom: CGRect(x: 6, y: 12, width: 16, height: 10)
        }
        func pixel(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ ink: Int) {
            let colors: [(CGFloat, CGFloat, CGFloat)] = [(36/255, 38/255, 43/255), (192/255, 196/255, 199/255),
                                                       (101/255, 106/255, 113/255), monochrome ? (249/255, 249/255, 246/255) : (1, 201/255, 60/255),
                                                       monochrome ? (101/255, 106/255, 113/255) : (214/255, 48/255, 49/255), (249/255, 249/255, 246/255)]
            let c = colors[ink]
            context.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            context.fill(CGRect(x: x.rounded(), y: max(3, y.rounded()), width: width.rounded(), height: height.rounded()))
        }
        let left = head.minX, right = min(26, head.maxX - 2), top = head.maxY
        let neck: CGFloat = switch skin {
        case .pip, .orion: 5
        case .relay, .clover: 6
        case .atlas, .finn: 4
        case .custom: 12
        }
        switch accessory {
        case .none: break
        case .headphones:
            pixel(left + 2, top, head.width - 4, 2, 0)
            pixel(left + 3, top + 1, head.width - 6, 1, 1)
            pixel(left + 1, head.minY + 3, 2, head.height - 2, 0)
            pixel(right, head.minY + 3, 2, head.height - 2, 0)
            for x in [left, right] {
                pixel(x, head.minY + 1, 3, 5, 0)
                pixel(x + 1, head.minY + 2, 1, 3, 2)
                pixel(x + 1, head.minY + 3, 1, 1, 3)
            }
        case .scarf:
            pixel(left + 1, neck, head.width - 3, 2, 0)
            pixel(left + 2, neck + 1, head.width - 5, 1, 1)
            pixel(head.midX, neck - 3, 3, 4, 2)
            pixel(head.midX, neck - 3, 3, 1, 3)
        case .collar:
            pixel(left + 2, neck, head.width - 4, 2, 0)
            pixel(left + 3, neck + 1, head.width - 6, 1, 1)
            pixel(head.midX, neck - 1, 2, 2, 3)
        case .santa:
            // A brim across the crown, three steps up and a bobble that falls to one side.
            let found = features(of: image, head: head)
            let crown = found.crown - (skin == .clover ? 4 : 0) // The hare's ears tuck into the hat.
            let width = min(10, head.width - 1), start = (head.midX + found.shift - width / 2).rounded()
            pixel(start, crown, width, 2, 5)
            pixel(start + 1, crown + 2, width - 2, 2, 4)
            pixel(start + 2, crown + 4, width - 4, 1, 4)
            pixel(start, crown + 4, 2, 1, 4)
            pixel(start - 1, crown + 2, 2, 2, 5)
        case .sunglasses:
            let found = features(of: image, head: head)
            let eyes = found.eyes ?? CGRect(x: head.midX + found.shift - 1, y: found.crown - (head.width > 8 ? 4 : 3), width: head.width > 8 ? 5 : 2, height: 1)
            let low = eyes.maxY - 2, twin = eyes.width >= 6
            // One long bar from the temple, then a lens for each eye that shows.
            pixel(eyes.minX - (twin ? 1 : 4), eyes.maxY, eyes.width + (twin ? 2 : 5), 1, 0)
            for x in twin ? [eyes.minX - 1, eyes.maxX - 3] : [eyes.minX - 1] {
                let width: CGFloat = twin ? 4 : eyes.width + 2
                pixel(x, low, width, 2, 0)
                pixel(x + 1, low + 1, 1, 1, 1)
            }
        }
        return context.makeImage() ?? image
    }

    /// The top of the head, without ears or antennas, and the box around the dark eyes. Read from the frame itself,
    /// because a nap or a trick moves the head.
    private static func features(of image: CGImage, head: CGRect) -> (crown: CGFloat, shift: CGFloat, eyes: CGRect?) {
        var bytes = [UInt8](repeating: 0, count: 28 * 28 * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 28, height: 28, bitsPerComponent: 8, bytesPerRow: 28 * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: 28, height: 28))
            return true
        }
        guard drawn else { return (head.maxY, 0, nil) }
        func opaque(_ x: Int, _ y: Int) -> Bool { bytes[((27 - y) * 28 + x) * 4 + 3] > 127 }
        func dark(_ x: Int, _ y: Int) -> Bool {
            let i = ((27 - y) * 28 + x) * 4
            return bytes[i + 3] > 127 && bytes[i] < 70 && bytes[i + 1] < 70 && bytes[i + 2] < 80
        }
        // A head pulled in, like the tortoise's, ends before its usual place.
        let edge = (0..<28).last { x in (3..<Int(head.maxY)).contains { opaque(x, $0) } } ?? 27
        let shift = min(0, CGFloat(edge + 1) - head.maxX)
        let columns = max(0, Int(head.minX + shift))..<min(28, Int(head.maxX + shift))
        guard let top = (3..<28).reversed().first(where: { y in columns.filter { opaque($0, y) }.count * 10 >= columns.count * 7 }) else { return (head.maxY, shift, nil) }
        var eyes: CGRect?
        for y in max(3, top - 6)...top { for x in columns where dark(x, y) {
            let dot = CGRect(x: x, y: y, width: 1, height: 1)
            eyes = eyes?.union(dot) ?? dot
        } }
        return (CGFloat(top + 1), shift, eyes)
    }
}

enum CompanionPose { case walk, trick, rest, hello, bite }

extension CompanionSkin {
    var trick: String {
        switch self {
        case .pip: "Flick tail"
        case .relay: "Tune in"
        case .clover: "Bunny hop"
        case .atlas: "Tuck in"
        case .orion: "Spread wings"
        case .finn: "Blow bubbles"
        case .custom: "Nod hello"
        }
    }

    /// Pixel centres in the 28×28 sprite measured from its bottom left.
    var mouth: CGPoint {
        let pixel: (Double, Double)
        switch self {
        case .pip: pixel = (23, 7)
        case .relay: pixel = (16, 7)
        case .clover: pixel = (22, 8)
        case .atlas: pixel = (24, 5)
        case .orion: pixel = (14, 7)
        case .finn: pixel = (23, 5)
        case .custom: pixel = (19, 11)
        }
        return CGPoint(x: (pixel.0 + 0.5) / 28, y: (pixel.1 + 0.5) / 28)
    }

    var strideFactor: Double {
        switch self {
        case .atlas: 0.75
        case .clover: 1.24
        case .relay: 0.92
        case .orion: 0.86
        case .pip, .finn, .custom: 1
        }
    }
}

enum CompanionArtwork {
    // Sprite rows run from crown to sole. All poses use the same baseline.
    static let pip = [
        "                          ",
        "               ss    ss   ",
        "               sss  sss   ",
        "              sgyssssyss  ",
        "              sgssssssss  ",
        "   ss         ssskksskkss ",
        "  sggs        ssskksskkss ",
        "  sggs       ssssssswwsss ",
        "   sgss     ssssssssssgs  ",
        "    sggsssssssssggggggs   ",
        "     sggssssssssssswwws   ",
        "      sggssssssssssyys    ",
        "       sggsssssssssss     ",
        "        sggggggggggs      ",
        "        ssgs    ssgs      ",
        "        ssss    ssss      "
    ]
    static let relay = [
        "                          ",
        "             yy           ",
        "             yy           ",
        "             gg           ",
        "        ssssssssssss      ",
        "       swwwwwwwwwwwws     ",
        "       ssgkkkkkkkkgss     ",
        "       sskkyykkkyykss     ",
        "       sskkyykkkyykss     ",
        "       ssgkkkkkkkkgss     ",
        "        ssssssssssss      ",
        "          gggggggg        ",
        "       ggssssssssssgg     ",
        "       ggswwywwwwwsgg     ",
        "         gggggggggg       ",
        "         ssg    ssg       ",
        "         ssss   ssss      "
    ]

    private static let clover = [
        "             ss   ss", "            swws swws", "            swgs swgs", "            swgs swgs",
        "             swsswws", "             swwwwwss", "           sswwwwwkws", "          swsswwwwkwwss",
        "      sssswssssswwwwwys", "     swwwwssssswwwwwss", "    swwwwsssssswwsss", "  ssswssssssssssws",
        "  swwgssggssssssws", "   ssggggssssswws", "     ssggggsswws", "      sgggs   sws", "      sssss  swwss"
    ]
    private static let atlas = [
        "", "", "", "", "        ssssss", "      sswwyywwss", "     swwggssggwws", "    swggssgyssggws  ssss",
        "   swssggssggssgwwsswwwws", "  swssyyssggyyssswsswwkws", "  sgssggssggggsssgsswwwws",
        " sgggggggggggggggggsss", " ggsssssssssssssssss", "    swws      swws", "    sgws      sgws", "    ssss      ssss"
    ]
    private static let orion = [
        "", "      ss          ss", "      sgs        sgs", "       sggssssssggs", "       sgssssssssgs",
        "      swwwwwsswwwwws", "      swkkkwsswkkkws", "      swkkwwsswkkwws", "      swwwwsyyswwwws",
        "       sgsssyysssgs", "       ggswwsswwsgg", "       gswswwwwswsg", "       gssswwwwsssg",
        "        gssgssgssg", "         gggssggg", "          yy  yy", "         yyy  yyy"
    ]
    private static let finn = [
        "                ww", "             ww ww", "              w w", "               w", "              sssss",
        "    ss      sswwwwwss", "  sswws    swwwwwwwwwss", "  swwwss  swwssssssswwss",
        "   swsswsswssssssssssswss", "    ss sssssssssssskkssws", "       gssssssssssskkssws", "       gggsssgssssssyywws",
        "        gggssggsswwwwwss", "         gggssgsswwwss", "           ssgggssss", "              sgs", "               ss"
    ]

    static func sprite(_ skin: CompanionSkin, step: Int = 0, pose: CompanionPose = .walk, monochrome: Bool = false) -> CGImage {
        let rows: [String]
        switch skin {
        case .pip, .custom: rows = pip
        case .relay: rows = relay
        case .clover: rows = clover
        case .atlas: rows = atlas
        case .orion: rows = orion
        case .finn: rows = finn
        }
        let palette: [Character: (UInt8, UInt8, UInt8)] = [
            "s": (192,196,199), "w": (249,249,246), "g": (101,106,113), "k": (36,38,43),
            "y": monochrome ? (251,251,248) : (255,201,60)
        ]
        let width = 28, height = 28
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let baseline = height - rows.count
        func paint(_ x: Int, _ y: Int, _ pixel: Character) {
            guard (0..<width).contains(x), (0..<height).contains(y), let color = palette[pixel] else { return }
            let i = (y * width + x) * 4
            rgba[i] = color.0
            rgba[i + 1] = color.1
            rgba[i + 2] = color.2
            rgba[i + 3] = 255
        }
        for (row, line) in rows.enumerated() {
            for (column, pixel) in line.enumerated() where pixel != " " {
                var x = column + 1, y = row + baseline
                var ink = pixel
                switch pose {
                case .walk:
                    if row >= rows.count - 2 && step == 1 { x += column < 14 ? 1 : -1 }
                    if skin == .finn && column < 7 && step == 1 { y -= 1 }
                case .hello, .bite:
                    // A wink, raised eyebrow, or bright display. The feet stay planted.
                    switch skin {
                    case .pip, .custom: if (20...23).contains(column) && row == 5 { ink = "s" }
                    case .relay: if (15...17).contains(column) && row == 7 { ink = "k" }
                    case .clover: if row < 4 && column >= 17 { x += 1 }
                    case .atlas: if column >= 19 { y -= 1 }
                    case .orion: if (14...18).contains(column) && (6...7).contains(row) { ink = row == 7 ? "k" : "w" }
                    case .finn: if row < 4 { x += 1 }; if row == 9 && (19...21).contains(column) { ink = "s" }
                    }
                case .rest:
                    // Lower the head and body into a compact resting silhouette.
                    y = height - 1 - (height - 1 - y) * 3 / 4
                    if pixel == "k" && !row.isMultiple(of: 2) { ink = "s" }
                    if skin == .finn && row < 4 { continue }
                case .trick:
                    switch skin {
                    case .pip, .custom:
                        if column < 9 && row < 12 {
                            x += max(0, (12 - row) / 2) * step
                            y -= step
                        }
                    case .relay:
                        if column >= 18 && (12...13).contains(row) { x += step; y -= 2 * step }
                        if row < 3 && step == 2 { ink = "w" }
                    case .clover:
                        y -= step * 2
                        if row < 5 { x += step * (5 - row) / 3 }
                    case .atlas:
                        if column >= 18 { x -= 2 * step }
                        if row >= 12 { y -= step }
                        y += step
                    case .orion:
                        if (8...13).contains(row) && (column < 10 || column > 15) {
                            x += (column < 10 ? -1 : 1) * step * 2
                            y -= step
                        }
                    case .finn:
                        if row < 4 { continue }
                        if column < 7 { y -= step }
                    }
                }
                paint(x, y, ink)
            }
        }
        if pose == .hello || pose == .bite {
            let x = Int(skin.mouth.x * CGFloat(width)), y = height - 1 - Int(skin.mouth.y * CGFloat(height))
            for dx in -2...1 { paint(x + dx, y, "k") }
            if pose == .bite {
                for dx in -2...1 { paint(x + dx, y - 1, "k"); paint(x + dx, y + 1, "k") }
                paint(x, y + 1, "y")
            } else { paint(x + 2, y - 1, "k") }
        }
        if pose == .trick && step > 0 {
            if skin == .relay {
                for dx in [-1, 1] {
                    for y in 0...2 { paint(14 + dx * (3 + step), baseline + y, "y") }
                }
            } else if skin == .finn {
                for (x, y) in [(12, 1), (13, 0), (14, 1), (13, 2), (18, 3), (19, 2), (20, 3), (19, 4)] {
                    paint(x, baseline + y - 2 * step, "w")
                }
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: CGDataProvider(data: Data(rgba) as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    }

    static func customExpression(_ image: CGImage, bite: Bool, monochrome: Bool) -> CGImage {
        let side = max(56, image.width)
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        let unit = CGFloat(side) / 28
        ctx.scaleBy(x: unit, y: unit)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 28, height: 28))
        ctx.setFillColor(gray: 0.97, alpha: 1)
        ctx.fill(CGRect(x: 17, y: 14, width: 4, height: 1))
        ctx.setFillColor(gray: 0.10, alpha: 1)
        ctx.fill(CGRect(x: 17, y: bite ? 10 : 11, width: 5, height: bite ? 4 : 1))
        if bite {
            ctx.setFillColor(red: 1, green: monochrome ? 1 : 0.79, blue: monochrome ? 1 : 0.24, alpha: 1)
            ctx.fill(CGRect(x: 18, y: 10, width: 3, height: 1))
        } else { ctx.fill(CGRect(x: 22, y: 12, width: 1, height: 1)) }
        return ctx.makeImage() ?? image
    }

    /// Normalize imported PNGs once. Transparent margins never become a gap above the Dock.
    static func groundedCustom(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w <= 128, h <= 128,
              let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = mask.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        mask.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var left = w, right = -1, top = h, bottom = -1
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4 + 3] >= 16 {
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return nil }
        let rect = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        let side = max(Int(rect.width), Int(rect.height))
        guard let crop = image.cropping(to: rect),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: CGRect(x: (side - crop.width) / 2, y: 0, width: crop.width, height: crop.height))
        return ctx.makeImage()
    }

    static func thumbnail(from url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 128,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary),
              let png = NSBitmapImageRep(cgImage: thumbnail).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileReadCorruptFile) }
        return png
    }
}
