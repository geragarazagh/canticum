import SwiftUI

/// Covers: in memory while the app runs, on disk in the app's own folder.
@MainActor final class Pictures {
    static let shared = Pictures()
    struct Shot: @unchecked Sendable {
        var image: CGImage, focus: Double
        var wide: Double { Double(image.width) / Double(image.height) }
    }  // @unchecked: a CGImage is never changed once made
    struct Wish: Equatable {
        var url: String?
        var px: Int
    }
    /// One that did not come is asked for again, ever more seldom, as long as its place is on the screen.
    func wait(_ url: String?, _ px: Int) async -> NSImage? {
        guard url != nil else { return nil }
        for pause in [0, 3, 15, 60, 300] {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            if Task.isCancelled { return nil }
            if let i = await load(url, px) { return i }
        }
        return nil
    }
    private let memory = NSCache<NSString, NSImage>()
    private var jobs: [String: Task<NSImage?, Never>] = [:]
    private var shots: [(String, Shot)] = []  // the photos of the last artists; one is some 15 MB
    func shot(_ url: String) -> Shot? { shots.first { $0.0 == url }?.1 }
    func keep(_ s: Shot, _ url: String) {
        shots.removeAll { $0.0 == url }
        shots.append((url, s))
        if shots.count > 6 { shots.removeFirst() }
    }
    func bytes(_ u: URL) async -> Data? {
        guard let (d, r) = try? await net.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }
    private let net: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(
            memoryCapacity: 0, diskCapacity: 150 << 20, directory: AppFolder.url.appending(path: "Covers"))
        c.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: c)
    }()
    /// Google's picture addresses end in the size: the size wanted is asked for.
    nonisolated static func address(_ url: String, _ px: Int) -> String {
        if let r = url.range(of: #"=w\d+-h\d+"#, options: .regularExpression) {
            return url.replacingCharacters(in: r, with: "=w\(px)-h\(px)")
        }
        return url
    }
    /// An account's own picture.
    func face(_ u: String) -> NSImage? { ready(u, 176) }
    func load(face u: String) async -> NSImage? { await load(u, 176) }
    /// The middle square of a picture, at most 1500 points, as a JPEG.
    nonisolated static func square(_ file: URL) -> Data? { (try? Data(contentsOf: file)).flatMap(square(data:)) }
    nonisolated static func square(data: Data) -> Data? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil),
            let i = CGImageSourceCreateThumbnailAtIndex(
                s, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000,
                ] as CFDictionary)
        else { return nil }
        let n = min(i.width, i.height)
        let side = min(1500, n)
        guard let c = i.cropping(to: CGRect(x: (i.width - n) / 2, y: (i.height - n) / 2, width: n, height: n)),
            let x = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        x.interpolationQuality = .high
        x.setFillColor(.white)
        x.fill(CGRect(x: 0, y: 0, width: side, height: side))
        x.draw(c, in: CGRect(x: 0, y: 0, width: side, height: side))
        let out = NSMutableData()
        guard let done = x.makeImage(), let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(d, done, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
    func ready(_ url: String?, _ px: Int) -> NSImage? {
        url.flatMap { memory.object(forKey: Self.address($0, px) as NSString) }
    }
    func load(_ url: String?, _ px: Int) async -> NSImage? {
        guard let url else { return nil }
        let a = Self.address(url, px)
        if let i = memory.object(forKey: a as NSString) { return i }
        if let j = jobs[a] { return await j.value }
        let j = Task { [net] () -> NSImage? in
            guard let u = URL(string: a), let (d, _) = try? await net.data(from: u) else { return nil }
            return NSImage(data: d)
        }
        jobs[a] = j
        let i = await j.value
        jobs[a] = nil
        if let i { memory.setObject(i, forKey: a as NSString) }
        return i
    }
}

/// The addresses in a text.
@MainActor func links(in s: String) -> [(NSRange, URL)] {
    (try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue))?.matches(
        in: s, range: NSRange(s.startIndex..., in: s)
    ).compactMap { m in m.url.map { (m.range, $0) } } ?? []
}

/// The address without its size: with =s0 it is the picture as it was given to YouTube.
func base(_ url: String) -> String { String(url.prefix { $0 != "=" }) }
