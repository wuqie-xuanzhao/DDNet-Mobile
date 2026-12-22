import CoreImage
import CryptoKit
import SwiftUI
import UIKit

struct SkinAtlas {
    let image: UIImage
    let grayscale: UIImage?
}

final class SkinRepository {
    static let shared = SkinRepository()

    private static let maxRemoteSkinBytes = 2 * 1024 * 1024
    private static let maxRemoteCacheBytes: Int64 = 5000 * 58124
    private static let maxMemoryCacheEntries = 96

    private let lock = NSLock()
    private var cache: [String: SkinAtlas] = [:]
    private var cacheOrder: [String] = []
    private let context = CIContext()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()
    private var remoteCacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("skins", isDirectory: true)
    }

    func load(_ rawName: String, grayscale: Bool) async -> SkinAtlas? {
        guard let name = Self.sanitize(rawName) else { return nil }
        if let cached = lock.withLock({ () -> SkinAtlas? in
            guard let cached = cache[name], !grayscale || cached.grayscale != nil else { return nil }
            touchMemoryCache(name)
            return cached
        }) {
            return cached
        }

        var image = bundled(name)
        if image == nil { image = await remote(name) }
        if image == nil && name != "default" { image = bundled("default") }
        guard let image else { return nil }

        let atlas = SkinAtlas(image: image, grayscale: grayscale ? grayscaleImage(image) : nil)
        lock.withLock { storeMemoryCache(name, atlas: atlas) }
        return atlas
    }

    private func touchMemoryCache(_ name: String) {
        if let index = cacheOrder.firstIndex(of: name) {
            cacheOrder.remove(at: index)
        }
        cacheOrder.append(name)
    }

    private func storeMemoryCache(_ name: String, atlas: SkinAtlas) {
        if cache[name] == nil, cacheOrder.count >= Self.maxMemoryCacheEntries, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        touchMemoryCache(name)
        cache[name] = atlas
    }

    private func bundled(_ name: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "data/skins") else {
            return nil
        }
        return UIImage(contentsOfFile: url.path)
    }

    private func remote(_ name: String) async -> UIImage? {
        if let cached = cachedRemoteSkin(name) { return cached }
        guard var encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        encoded = encoded.replacingOccurrences(of: "+", with: "%2B")
        guard let url = URL(string: "https://skins.ddnet.org/skin/\(encoded).png") else { return nil }
        do {
            var request = URLRequest(url: url)
            request.setValue("DDNet-Mobile-MVP/0.3", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  data.count <= Self.maxRemoteSkinBytes, let image = UIImage(data: data) else { return nil }
            storeRemoteSkin(name, data: data)
            return image
        } catch {
            return nil
        }
    }

    private func remoteCacheFile(for name: String) -> URL? {
        guard let directory = remoteCacheDirectory else { return nil }
        let digest = SHA256.hash(data: Data(name.utf8))
        let key = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key + ".png")
    }

    private func cachedRemoteSkin(_ name: String) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let file = remoteCacheFile(for: name), let data = try? Data(contentsOf: file),
              let image = UIImage(data: data) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return image
    }

    private func storeRemoteSkin(_ name: String, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = remoteCacheDirectory, let file = remoteCacheFile(for: name) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            pruneRemoteCache(directory: directory, keeping: file)
        } catch {
            return
        }
    }

    private func pruneRemoteCache(directory: URL, keeping keep: URL) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { return }
        let files: [(url: URL, size: Int64, modified: Date)] = entries.compactMap { url -> (url: URL, size: Int64, modified: Date)? in
            guard url.pathExtension.lowercased() == "png",
                  let values = try? url.resourceValues(forKeys: keys) else { return nil }
            return (url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast)
        }.sorted { lhs, rhs in
            if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
            return lhs.url.lastPathComponent < rhs.url.lastPathComponent
        }
        var total = files.reduce(Int64(0)) { $0 + $1.size }
        for entry in files {
            if total <= Self.maxRemoteCacheBytes { break }
            if entry.url == keep { continue }
            do {
                try FileManager.default.removeItem(at: entry.url)
                total -= entry.size
            } catch {
                continue
            }
        }
    }

    private func grayscaleImage(_ image: UIImage) -> UIImage? {
        guard let source = CIImage(image: image), let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(source, forKey: kCIInputImageKey)
        filter.setValue(0, forKey: kCIInputSaturationKey)
        guard let output = filter.outputImage, let cgImage = context.createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func sanitize(_ skinName: String) -> String? {
        var filtered = ""
        var previousSpace = false
        for scalar in skinName.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            if scalar == "/" || scalar == "\\" || CharacterSet.controlCharacters.contains(scalar)
                || "|:*?<>\"".unicodeScalars.contains(scalar) {
                continue
            }
            let character: Character = scalar.properties.isWhitespace ? " " : Character(scalar)
            if character == " " {
                if !filtered.isEmpty && !previousSpace {
                    filtered.append(character)
                    previousSpace = true
                }
            } else {
                filtered.append(character)
                previousSpace = false
            }
        }
        var cleaned = filtered.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(".") { cleaned.removeLast() }
        while cleaned.contains("..") { cleaned = cleaned.replacingOccurrences(of: "..", with: ".") }
        cleaned = String(cleaned.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(".") { cleaned.removeLast() }
        return cleaned.isEmpty || cleaned == "." ? nil : cleaned
    }
}

struct TeeAvatar: View {
    let skinName: String
    var colorBody: Int? = nil
    var colorFeet: Int? = nil
    var size: CGFloat = 46

    @State private var atlas: SkinAtlas?

    private var customColors: Bool { colorBody != nil || colorFeet != nil }

    var body: some View {
        ZStack {
            if let atlas {
                Canvas { context, canvas in
                    draw(atlas: atlas, context: context, canvas: canvas)
                }
            } else {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
            }
        }
        .frame(width: size, height: size)
        .task(id: "\(skinName)|\(colorBody ?? -1)|\(colorFeet ?? -1)") {
            atlas = await SkinRepository.shared.load(skinName.isEmpty ? "default" : skinName, grayscale: customColors)
        }
    }

    private func draw(atlas: SkinAtlas, context: GraphicsContext, canvas: CGSize) {
        let scale = canvas.width / 64
        let image = Image(uiImage: customColors ? (atlas.grayscale ?? atlas.image) : atlas.image)
        let bodyTint = customColors ? skinColor(colorBody) : nil
        let feetTint = customColors ? skinColor(colorFeet) : nil

        func part(_ cx: CGFloat, _ cy: CGFloat, _ width: CGFloat, _ height: CGFloat,
                  _ sx: CGFloat, _ sy: CGFloat, _ sw: CGFloat, _ sh: CGFloat,
                  _ tint: Color?, flip: Bool = false) {
            let dest = CGRect(
                x: (32 + cx - width / 2) * scale,
                y: (37.865 + cy - height / 2) * scale,
                width: width * scale,
                height: height * scale
            )
            let scaleX = dest.width / sw
            let scaleY = dest.height / sh
            context.drawLayer { layer in
                layer.clip(to: Path(dest))
                if let tint { layer.addFilter(.colorMultiply(tint)) }
                if flip {
                    layer.transform = CGAffineTransform(translationX: dest.midX, y: 0)
                        .scaledBy(x: -1, y: 1)
                        .translatedBy(x: -dest.midX, y: 0)
                }
                layer.draw(image, in: CGRect(
                    x: dest.minX - sx * scaleX,
                    y: dest.minY - sy * scaleY,
                    width: 256 * scaleX,
                    height: 128 * scaleY
                ))
            }
        }

        part(-7, 10, 64, 32, 192, 64, 64, 32, feetTint)
        part(0, -4, 64, 64, 96, 0, 96, 96, bodyTint)
        part(7, 10, 64, 32, 192, 64, 64, 32, feetTint)

        part(-7, 10, 64, 32, 192, 32, 64, 32, feetTint)
        part(0, -4, 64, 64, 0, 0, 96, 96, bodyTint)
        part(3.84, -7.2, 25.6, 25.6, 64, 96, 32, 32, bodyTint)
        part(12.16, -7.2, 25.6, 25.6, 64, 96, 32, 32, bodyTint, flip: true)
        part(7, 10, 64, 32, 192, 32, 64, 32, feetTint)
    }

    private func skinColor(_ value: Int?) -> Color? {
        guard let value else { return nil }
        let hue = Double((value >> 16) & 0xFF) / 255
        let saturation = Double((value >> 8) & 0xFF) / 255
        let lightness = 0.5 + Double(value & 0xFF) / 255 * 0.5
        let brightness = lightness + saturation * min(lightness, 1 - lightness)
        let hsbSaturation = brightness <= 0 ? 0 : 2 * (1 - lightness / brightness)
        return Color(hue: hue, saturation: hsbSaturation, brightness: brightness)
    }
}
