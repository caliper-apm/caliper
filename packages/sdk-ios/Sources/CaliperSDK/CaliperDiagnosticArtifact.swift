import Foundation
#if canImport(CommonCrypto)
import CommonCrypto
#elseif canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Compression)
import Compression
#endif
#if canImport(UIKit) && os(iOS)
import UIKit
#endif

/// Zero-PII view hierarchy node used for `caliper.layout_snapshot.v1` JSON snapshots
/// and wireframe PNG synthesis. Never carries raw text, accessibility labels, or pixel data.
public struct CaliperLayoutNode: Codable, Sendable, Equatable {
    public let className: String
    public let id: String?
    public let bounds: [Int]
    public let masked: Bool?
    public let children: [CaliperLayoutNode]?

    enum CodingKeys: String, CodingKey {
        case className = "class"
        case id
        case bounds
        case masked
        case children
    }

    public init(
        className: String,
        id: String? = nil,
        bounds: [Int],
        masked: Bool? = nil,
        children: [CaliperLayoutNode]? = nil
    ) {
        self.className = className
        self.id = id
        self.bounds = bounds
        self.masked = masked
        self.children = children
    }
}

/// Foundation-only Zero-PII builder for opt-in crash/ANR masked layout snapshots (`caliper.layout_snapshot.v1`)
/// and RFC 2083 masked wireframe PNGs. Never reads UIKit text, accessibilityLabel, UIImages, or framebuffer pixels.
public enum CaliperDiagnosticArtifactBuilder {
    public static let maxArtifactBytes = 2 * 1024 * 1024
    public static let maxDepth = 12
    public static let maxNodes = 128
    public static let maxDimensionPx = 8192
    public static let maxIdentifierChars = 64
    public static let layoutSchema = "caliper.layout_snapshot.v1"
    public static let piiMode = "zero_text_zero_image"

    private static let exactSensitiveClasses: Set<String> = [
        "uilabel",
        "uitextfield",
        "uitextview",
        "uiimageview",
        "wkwebview",
        "uiwebview",
        "uibutton",
    ]

    private static let sensitiveSubstrings: [String] = [
        "text",
        "label",
        "image",
        "webview",
        "input",
        "field",
    ]

    private struct LayoutViewport: Encodable {
        let width: Int
        let height: Int
    }

    private struct LayoutSnapshotDocument: Encodable {
        let schema: String
        let masked: Bool
        let piiMode: String
        let screen: String
        let viewport: LayoutViewport
        let root: CaliperLayoutNode

        enum CodingKeys: String, CodingKey {
            case schema
            case masked
            case piiMode = "pii_mode"
            case screen
            case viewport
            case root
        }
    }

    /// Returns `true` when `className` represents a UIKit/SwiftUI view class that can render
    /// user text, credentials, images, or web content and MUST be masked by construction.
    public static func isSensitiveViewClass(_ className: String) -> Bool {
        let trimmed = className.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let lower = trimmed.lowercased()
        let simple = lower.split(separator: ".").last.map(String.init) ?? lower
        if exactSensitiveClasses.contains(lower) || exactSensitiveClasses.contains(simple) {
            return true
        }
        for needle in sensitiveSubstrings where lower.contains(needle) {
            return true
        }
        return false
    }

    /// Sanitizes and bounds a layout tree:
    /// - Enforces `maxDepth <= 12` levels (root = level 1) and `maxNodes <= 128` total nodes.
    /// - Scrubs PII from `id` and caps it to 64 characters.
    /// - Forces `masked = true` on all sensitive view classes.
    /// - Normalizes `bounds` to 4 non-negative integers `[left, top, right, bottom]`.
    public static func sanitizeTree(
        _ root: CaliperLayoutNode,
        maxDepth: Int = maxDepth,
        maxNodes: Int = maxNodes
    ) -> CaliperLayoutNode {
        let depthLimit = max(1, min(maxDepth, Self.maxDepth))
        let nodeLimit = max(1, min(maxNodes, Self.maxNodes))
        var remaining = nodeLimit
        return sanitizeNode(root, level: 1, maxDepth: depthLimit, remaining: &remaining)
    }

    /// Encodes a sanitized `caliper.layout_snapshot.v1` JSON payload (`Zero-PII` by construction).
    public static func encodeLayoutSnapshotJSON(
        screen: String,
        viewportWidth: Int,
        viewportHeight: Int,
        root: CaliperLayoutNode
    ) -> Data? {
        let vw = max(1, min(viewportWidth, maxDimensionPx))
        let vh = max(1, min(viewportHeight, maxDimensionPx))
        let scrubbedScreen = CaliperSessionContext.sanitizeScreenName(CaliperPIIScrubber.scrub(screen))
        let sanitizedRoot = sanitizeTree(root)
        let doc = LayoutSnapshotDocument(
            schema: layoutSchema,
            masked: true,
            piiMode: piiMode,
            screen: scrubbedScreen,
            viewport: LayoutViewport(width: vw, height: vh),
            root: sanitizedRoot
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(doc),
              !data.isEmpty,
              data.count <= maxArtifactBytes else {
            return nil
        }
        return data
    }

    /// Synthesizes a compact, standards-compliant RFC 2083 masked wireframe PNG (`image/png`)
    /// purely from sanitized `CaliperLayoutNode` rectangles — zero UIKit pixels ever touched.
    public static func renderMaskedWireframePNG(
        viewportWidth: Int,
        viewportHeight: Int,
        root: CaliperLayoutNode,
        targetWidth: Int = 240
    ) -> (data: Data, widthPx: Int, heightPx: Int)? {
        let vw = max(1, min(viewportWidth, maxDimensionPx))
        let vh = max(1, min(viewportHeight, maxDimensionPx))
        let outW = max(16, min(targetWidth, 1024))
        let scaledH = Int((Double(outW) * Double(vh) / Double(vw)).rounded())
        let outH = max(16, min(scaledH, 1024))

        let sanitizedRoot = sanitizeTree(root)

        // RGB24 pixel buffer (#121721 canvas)
        let rowStride = outW * 3
        var pixels = [UInt8](repeating: 0, count: rowStride * outH)
        for i in stride(from: 0, to: pixels.count, by: 3) {
            pixels[i] = 18
            pixels[i + 1] = 23
            pixels[i + 2] = 33
        }

        let scaleX = Double(outW) / Double(vw)
        let scaleY = Double(outH) / Double(vh)
        drawNode(
            sanitizedRoot,
            depth: 0,
            scaleX: scaleX,
            scaleY: scaleY,
            width: outW,
            height: outH,
            pixels: &pixels
        )

        // Assemble PNG scanlines: filter byte 0x00 + RGB row bytes
        var scanlines = Data(capacity: (1 + rowStride) * outH)
        pixels.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for y in 0..<outH {
                scanlines.append(0x00) // Filter type 0 (None)
                scanlines.append(base.advanced(by: y * rowStride), count: rowStride)
            }
        }

        guard let zlibData = zlibCompress(scanlines) else {
            return nil
        }

        var png = Data(capacity: zlibData.count + 64)
        // 8-byte RFC 2083 PNG signature
        png.append(contentsOf: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        // IHDR (13 bytes): width, height, bitDepth=8, colorType=2 (RGB), compression=0, filter=0, interlace=0
        var ihdr = Data(capacity: 13)
        appendUInt32BE(&ihdr, UInt32(outW))
        appendUInt32BE(&ihdr, UInt32(outH))
        ihdr.append(contentsOf: [8, 2, 0, 0, 0])
        appendPNGChunk(&png, type: [0x49, 0x48, 0x44, 0x52], data: ihdr)

        // IDAT
        appendPNGChunk(&png, type: [0x49, 0x44, 0x41, 0x54], data: zlibData)

        // IEND
        appendPNGChunk(&png, type: [0x49, 0x45, 0x4E, 0x44], data: Data())

        guard !png.isEmpty, png.count <= maxArtifactBytes else {
            return nil
        }
        return (data: png, widthPx: outW, heightPx: outH)
    }

    /// Computes a 64-character lowercase SHA-256 hex digest matching the Caliper ingest contract.
    public static func sha256Hex(_ data: Data) -> String {
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        if data.isEmpty {
            var zero: UInt8 = 0
            _ = CC_SHA256(&zero, 0, &digest)
        } else {
            data.withUnsafeBytes { raw in
                _ = CC_SHA256(raw.baseAddress, CC_LONG(raw.count), &digest)
            }
        }
        return hexLower(digest)
        #elseif canImport(CryptoKit)
        let digest = SHA256.hash(data: data)
        return hexLower(Array(digest))
        #else
        return String(repeating: "0", count: 64)
        #endif
    }

    /// Wraps `data` in a standards-compliant RFC 1952 gzip stream for `Content-Encoding: gzip` uploads.
    internal static func gzipCompress(_ data: Data) -> Data? {
        let deflatePayload = deflateRaw(data)
        var out = Data(capacity: deflatePayload.count + 18)
        // RFC 1952 10-byte header: ID1, ID2, CM=deflate(8), FLG=0, MTIME=0, XFL=0, OS=Unix(3)
        out.append(contentsOf: [0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03])
        out.append(deflatePayload)
        appendUInt32LE(&out, ieeeCRC32(data))
        appendUInt32LE(&out, UInt32(truncatingIfNeeded: data.count))
        return out
    }

    /// Builds a lightweight Zero-PII fallback layout tree when main-thread UIKit inspection
    /// cannot safely run (for example during a Watchdog main-thread hang).
    internal static func fallbackRootNode(
        scene: String,
        viewportWidth: Int,
        viewportHeight: Int
    ) -> CaliperLayoutNode {
        let vw = max(1, min(viewportWidth, maxDimensionPx))
        let vh = max(1, min(viewportHeight, maxDimensionPx))
        let scrubbedScene = CaliperSessionContext.sanitizeScreenName(CaliperPIIScrubber.scrub(scene))
        let headerH = max(24, min(88, vh / 10))
        return CaliperLayoutNode(
            className: "UIWindow",
            id: "root_window",
            bounds: [0, 0, vw, vh],
            masked: true,
            children: [
                CaliperLayoutNode(
                    className: "UIView",
                    id: scrubbedScene,
                    bounds: [0, headerH, vw, vh],
                    masked: true
                ),
            ]
        )
    }

    /// Encodes and records both `layout_snapshot` and masked wireframe `screenshot` artifacts
    /// for a crash/ANR trigger through `client.recordMaskedArtifact(...)`.
    internal static func recordLayoutAndWireframe(
        client: CaliperClient,
        triggerEventID: String,
        triggerKind: String,
        screen: String,
        viewportWidth: Int,
        viewportHeight: Int,
        root: CaliperLayoutNode,
        requirePolicyEnabled: Bool = true
    ) -> (layoutEventID: String?, screenshotEventID: String?) {
        let vw = max(1, min(viewportWidth, maxDimensionPx))
        let vh = max(1, min(viewportHeight, maxDimensionPx))
        let sanitizedRoot = sanitizeTree(root)

        var layoutID: String? = nil
        if let jsonData = encodeLayoutSnapshotJSON(
            screen: screen,
            viewportWidth: vw,
            viewportHeight: vh,
            root: sanitizedRoot
        ) {
            layoutID = client.recordMaskedArtifact(
                artifactType: "layout_snapshot",
                triggerEventID: triggerEventID,
                triggerKind: triggerKind,
                contentType: "application/json",
                data: jsonData,
                widthPx: vw,
                heightPx: vh,
                scene: screen,
                requirePolicyEnabled: requirePolicyEnabled
            )
        }

        var screenshotID: String? = nil
        if let png = renderMaskedWireframePNG(
            viewportWidth: vw,
            viewportHeight: vh,
            root: sanitizedRoot
        ) {
            screenshotID = client.recordMaskedArtifact(
                artifactType: "screenshot",
                triggerEventID: triggerEventID,
                triggerKind: triggerKind,
                contentType: "image/png",
                data: png.data,
                widthPx: png.widthPx,
                heightPx: png.heightPx,
                scene: screen,
                requirePolicyEnabled: requirePolicyEnabled
            )
        }

        return (layoutEventID: layoutID, screenshotEventID: screenshotID)
    }

    // MARK: - Private Tree Sanitization

    private static func sanitizeNode(
        _ node: CaliperLayoutNode,
        level: Int,
        maxDepth: Int,
        remaining: inout Int
    ) -> CaliperLayoutNode {
        remaining = max(0, remaining - 1)

        let rawClass = CaliperPIIScrubber.scrub(node.className)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let truncatedClass = CaliperSessionContext.truncateUTF8(rawClass, maxBytes: 96)
        let safeClass = truncatedClass.isEmpty ? "UIView" : truncatedClass

        let safeID: String?
        if let rawID = node.id {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                safeID = nil
            } else {
                let scrubbed = CaliperPIIScrubber.scrub(trimmed)
                let capped = String(scrubbed.prefix(maxIdentifierChars))
                safeID = capped.isEmpty ? nil : capped
            }
        } else {
            safeID = nil
        }

        let safeBounds = normalizeBounds(node.bounds)
        let mustMask = (node.masked == true) || isSensitiveViewClass(safeClass)
        let effectiveMasked: Bool? = mustMask ? true : nil

        var safeChildren: [CaliperLayoutNode] = []
        if level < maxDepth, remaining > 0, let rawChildren = node.children, !rawChildren.isEmpty {
            safeChildren.reserveCapacity(min(rawChildren.count, remaining))
            for child in rawChildren {
                guard remaining > 0 else { break }
                safeChildren.append(
                    sanitizeNode(child, level: level + 1, maxDepth: maxDepth, remaining: &remaining)
                )
            }
        }

        return CaliperLayoutNode(
            className: safeClass,
            id: safeID,
            bounds: safeBounds,
            masked: effectiveMasked,
            children: safeChildren.isEmpty ? nil : safeChildren
        )
    }

    private static func normalizeBounds(_ raw: [Int]) -> [Int] {
        guard raw.count >= 4 else { return [0, 0, 0, 0] }
        let l = max(0, min(raw[0], maxDimensionPx))
        let t = max(0, min(raw[1], maxDimensionPx))
        let r = max(l, min(raw[2], maxDimensionPx))
        let b = max(t, min(raw[3], maxDimensionPx))
        return [l, t, r, b]
    }

    // MARK: - Private Wireframe Rasterizer

    private static func drawNode(
        _ node: CaliperLayoutNode,
        depth: Int,
        scaleX: Double,
        scaleY: Double,
        width: Int,
        height: Int,
        pixels: inout [UInt8]
    ) {
        if node.bounds.count == 4 {
            let x0 = max(0, min(width, Int((Double(node.bounds[0]) * scaleX).rounded(.down))))
            let y0 = max(0, min(height, Int((Double(node.bounds[1]) * scaleY).rounded(.down))))
            let x1 = max(x0, min(width, Int((Double(node.bounds[2]) * scaleX).rounded(.up))))
            let y1 = max(y0, min(height, Int((Double(node.bounds[3]) * scaleY).rounded(.up))))

            if x1 > x0 && y1 > y0 {
                let lower = node.className.lowercased()
                let isMasked = (node.masked == true) || isSensitiveViewClass(node.className)
                let fill: (UInt8, UInt8, UInt8)
                let border: (UInt8, UInt8, UInt8)

                if isMasked {
                    if lower.contains("image") || lower.contains("webview") {
                        fill = (58, 72, 102)
                        border = (96, 118, 158)
                    } else if lower.contains("button") {
                        fill = (22, 93, 255)
                        border = (78, 134, 255)
                    } else {
                        fill = (84, 98, 124)
                        border = (118, 134, 164)
                    }
                } else if depth == 0 {
                    fill = (24, 31, 45)
                    border = (46, 58, 82)
                } else if depth % 2 == 1 {
                    fill = (32, 41, 59)
                    border = (54, 68, 94)
                } else {
                    fill = (38, 49, 70)
                    border = (62, 78, 108)
                }

                fillRect(x0: x0, y0: y0, x1: x1, y1: y1, color: fill, width: width, height: height, pixels: &pixels)
                strokeRect(x0: x0, y0: y0, x1: x1, y1: y1, color: border, width: width, height: height, pixels: &pixels)
            }
        }

        if let children = node.children {
            for child in children {
                drawNode(
                    child,
                    depth: depth + 1,
                    scaleX: scaleX,
                    scaleY: scaleY,
                    width: width,
                    height: height,
                    pixels: &pixels
                )
            }
        }
    }

    private static func fillRect(
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int,
        color: (UInt8, UInt8, UInt8),
        width: Int,
        height: Int,
        pixels: inout [UInt8]
    ) {
        let clampedX0 = max(0, min(width, x0))
        let clampedX1 = max(clampedX0, min(width, x1))
        let clampedY0 = max(0, min(height, y0))
        let clampedY1 = max(clampedY0, min(height, y1))
        guard clampedX1 > clampedX0, clampedY1 > clampedY0 else { return }

        let rowStride = width * 3
        for y in clampedY0..<clampedY1 {
            let rowBase = y * rowStride
            for x in clampedX0..<clampedX1 {
                let idx = rowBase + x * 3
                pixels[idx] = color.0
                pixels[idx + 1] = color.1
                pixels[idx + 2] = color.2
            }
        }
    }

    private static func strokeRect(
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int,
        color: (UInt8, UInt8, UInt8),
        width: Int,
        height: Int,
        pixels: inout [UInt8]
    ) {
        guard x1 - x0 >= 2, y1 - y0 >= 2 else { return }
        fillRect(x0: x0, y0: y0, x1: x1, y1: y0 + 1, color: color, width: width, height: height, pixels: &pixels)
        fillRect(x0: x0, y0: y1 - 1, x1: x1, y1: y1, color: color, width: width, height: height, pixels: &pixels)
        fillRect(x0: x0, y0: y0, x1: x0 + 1, y1: y1, color: color, width: width, height: height, pixels: &pixels)
        fillRect(x0: x1 - 1, y0: y0, x1: x1, y1: y1, color: color, width: width, height: height, pixels: &pixels)
    }

    // MARK: - Private RFC 1950 (zlib) / RFC 1951 (deflate) / RFC 2083 (PNG) / Checksums

    private static func zlibCompress(_ data: Data) -> Data? {
        let rawDeflate = deflateRaw(data)
        var out = Data(capacity: rawDeflate.count + 6)
        // Standard RFC 1950 zlib header: CMF=0x78 (deflate, 32K window), FLG=0x9C (0x789C % 31 == 0)
        out.append(contentsOf: [0x78, 0x9C])
        out.append(rawDeflate)
        appendUInt32BE(&out, adler32(data))
        return out
    }

    /// Compresses `data` into raw RFC 1951 DEFLATE bytes using Apple `Compression` (`COMPRESSION_ZLIB`),
    /// transparently falling back to RFC 1951 stored blocks if empty or incompressible beyond buffer size.
    private static func deflateRaw(_ data: Data) -> Data {
        if data.isEmpty {
            // Minimal valid RFC 1951 final empty stored block
            return Data([0x01, 0x00, 0x00, 0xFF, 0xFF])
        }

        #if canImport(Compression)
        let dstCapacity = max(data.count + 64, 1024)
        var dst = [UInt8](repeating: 0, count: dstCapacity)
        let compressedSize = data.withUnsafeBytes { raw -> Int in
            guard let srcBase = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(
                &dst,
                dstCapacity,
                srcBase,
                data.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        if compressedSize > 0 && compressedSize <= dstCapacity {
            return Data(dst.prefix(compressedSize))
        }
        #endif

        return deflateStoredBlocks(data)
    }

    private static func deflateStoredBlocks(_ data: Data) -> Data {
        let maxBlock = 65_535
        var out = Data(capacity: data.count + ((data.count / maxBlock) + 1) * 5)
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let chunkLen = min(maxBlock, bytes.count - offset)
            let isFinal = (offset + chunkLen) >= bytes.count
            out.append(isFinal ? 0x01 : 0x00)
            let len16 = UInt16(chunkLen)
            let nlen16 = ~len16
            out.append(UInt8(len16 & 0xFF))
            out.append(UInt8(len16 >> 8))
            out.append(UInt8(nlen16 & 0xFF))
            out.append(UInt8(nlen16 >> 8))
            out.append(contentsOf: bytes[offset..<(offset + chunkLen)])
            offset += chunkLen
        }
        return out
    }

    private static let crc32Table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            table[i] = c
        }
        return table
    }()

    private static func ieeeCRC32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data {
            crc = crc32Table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func ieeeCRC32(type: [UInt8], data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in type {
            crc = crc32Table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        for b in data {
            crc = crc32Table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func adler32(_ data: Data) -> UInt32 {
        let mod: UInt32 = 65521
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for b in data {
            s1 = (s1 + UInt32(b)) % mod
            s2 = (s2 + s1) % mod
        }
        return (s2 << 16) | s1
    }

    private static func appendPNGChunk(_ out: inout Data, type: [UInt8], data: Data) {
        appendUInt32BE(&out, UInt32(data.count))
        out.append(contentsOf: type)
        out.append(data)
        appendUInt32BE(&out, ieeeCRC32(type: type, data: data))
    }

    private static func appendUInt32BE(_ out: inout Data, _ value: UInt32) {
        out.append(UInt8((value >> 24) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8(value & 0xFF))
    }

    private static func appendUInt32LE(_ out: inout Data, _ value: UInt32) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }

    private static func hexLower(_ bytes: [UInt8]) -> String {
        let hexChars: [UInt8] = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(hexChars[Int(b >> 4)])
            out.append(hexChars[Int(b & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Pending binary diagnostic artifact staged for upload after batch metadata ingestion succeeds.
internal struct CaliperPendingArtifact: Sendable, Equatable {
    let eventID: String
    let contentType: String
    let data: Data
}

/// Path-traversal-safe, bounded FIFO disk spool under `<spoolDir>/artifacts/` (max 8 entries).
internal final class CaliperArtifactSpool: @unchecked Sendable {
    private struct MetadataRecord: Codable {
        let eventID: String
        let contentType: String
        let createdAtMS: Int64
        let sequence: Int64?
    }

    private let dirURL: URL
    private let maxEntries: Int
    private let lock = NSLock()
    private var sequence: Int64 = 0

    internal init(directoryURL: URL, maxEntries: Int = 8) {
        self.dirURL = directoryURL.standardizedFileURL
        self.maxEntries = max(1, maxEntries)
        try? FileManager.default.createDirectory(at: self.dirURL, withIntermediateDirectories: true)
    }

    internal static func isSafeEventID(_ eventID: String) -> Bool {
        let utf8 = eventID.utf8
        guard utf8.count >= 8, utf8.count <= 64 else { return false }
        for b in utf8 {
            let ok = (b >= 0x41 && b <= 0x5A) // A-Z
                || (b >= 0x61 && b <= 0x7A)   // a-z
                || (b >= 0x30 && b <= 0x39)   // 0-9
                || b == 0x2D                  // -
                || b == 0x5F                  // _
            if !ok { return false }
        }
        return true
    }

    @discardableResult
    internal func save(eventID: String, contentType: String, data: Data) -> Bool {
        guard Self.isSafeEventID(eventID),
              !data.isEmpty,
              data.count <= CaliperDiagnosticArtifactBuilder.maxArtifactBytes else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }

        guard let binURL = safeFileURL(eventID: eventID, ext: "bin"),
              let metaURL = safeFileURL(eventID: eventID, ext: "meta") else {
            return false
        }
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        sequence += 1
        let nowMS = Int64(Date().timeIntervalSince1970 * 1000)
        let meta = MetadataRecord(
            eventID: eventID,
            contentType: contentType,
            createdAtMS: nowMS,
            sequence: sequence
        )
        guard let metaData = try? JSONEncoder().encode(meta) else {
            return false
        }

        do {
            try data.write(to: binURL, options: .atomic)
            try metaData.write(to: metaURL, options: .atomic)
            evictLocked()
            return true
        } catch {
            try? FileManager.default.removeItem(at: binURL)
            try? FileManager.default.removeItem(at: metaURL)
            return false
        }
    }

    internal func loadAll() -> [CaliperPendingArtifact] {
        lock.lock()
        defer { lock.unlock() }

        var out: [CaliperPendingArtifact] = []
        for entry in sortedEntriesLocked() {
            guard let binURL = safeFileURL(eventID: entry.eventID, ext: "bin"),
                  let data = try? Data(contentsOf: binURL),
                  !data.isEmpty,
                  data.count <= CaliperDiagnosticArtifactBuilder.maxArtifactBytes else {
                removeLocked(eventID: entry.eventID)
                continue
            }
            out.append(CaliperPendingArtifact(
                eventID: entry.eventID,
                contentType: entry.contentType,
                data: data
            ))
        }
        return out
    }

    internal func remove(eventID: String) {
        guard Self.isSafeEventID(eventID) else { return }
        lock.lock()
        defer { lock.unlock() }
        removeLocked(eventID: eventID)
    }

    internal func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return sortedEntriesLocked().count
    }

    private func safeFileURL(eventID: String, ext: String) -> URL? {
        guard Self.isSafeEventID(eventID) else { return nil }
        let candidate = dirURL.appendingPathComponent("\(eventID).\(ext)", isDirectory: false).standardizedFileURL
        guard candidate.deletingLastPathComponent().standardizedFileURL.path == dirURL.standardizedFileURL.path else {
            return nil
        }
        return candidate
    }

    private func removeLocked(eventID: String) {
        if let binURL = safeFileURL(eventID: eventID, ext: "bin") {
            try? FileManager.default.removeItem(at: binURL)
        }
        if let metaURL = safeFileURL(eventID: eventID, ext: "meta") {
            try? FileManager.default.removeItem(at: metaURL)
        }
    }

    private func sortedEntriesLocked() -> [MetadataRecord] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil)) ?? []
        var records: [MetadataRecord] = []
        for url in items where url.pathExtension == "meta" {
            let baseID = url.deletingPathExtension().lastPathComponent
            guard Self.isSafeEventID(baseID),
                  let raw = try? Data(contentsOf: url),
                  let rec = try? JSONDecoder().decode(MetadataRecord.self, from: raw),
                  rec.eventID == baseID,
                  let binURL = safeFileURL(eventID: baseID, ext: "bin"),
                  FileManager.default.fileExists(atPath: binURL.path) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            records.append(rec)
        }
        return records.sorted {
            if $0.createdAtMS != $1.createdAtMS {
                return $0.createdAtMS < $1.createdAtMS
            }
            let s0 = $0.sequence ?? 0
            let s1 = $1.sequence ?? 0
            if s0 != s1 {
                return s0 < s1
            }
            return $0.eventID < $1.eventID
        }
    }

    private func evictLocked() {
        var entries = sortedEntriesLocked()
        while entries.count > maxEntries {
            let oldest = entries.removeFirst()
            removeLocked(eventID: oldest.eventID)
        }
    }
}

#if canImport(UIKit) && os(iOS)
/// Zero-PII UIKit view hierarchy walker that captures ONLY view class names, scrubbed
/// `accessibilityIdentifier`s, and window-relative bounds from the active foreground `UIWindow`.
/// Never reads `UILabel.text`, `UITextField.text`, `UITextView.text`, `accessibilityLabel`,
/// `UIImage`, or raw framebuffer pixels, and never deadlocks on a hung main thread.
public enum CaliperUIKitArtifactCapturer {
    /// Captures a sanitized `CaliperLayoutNode` snapshot of the active foreground `UIWindow`.
    /// - Parameter maxMainThreadWaitMS: When called off the main thread, waits at most this many ms
    ///   for the main thread (default `0`, returning immediately so Watchdog hang paths NEVER deadlock).
    public static func captureCurrentWindowSnapshot(
        maxMainThreadWaitMS: Int = 0
    ) -> (root: CaliperLayoutNode, viewportWidth: Int, viewportHeight: Int)? {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                captureOnMainActor()
            }
        }
        guard maxMainThreadWaitMS > 0 else {
            return nil
        }
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var value: (root: CaliperLayoutNode, viewportWidth: Int, viewportHeight: Int)?
        }
        let box = Box()
        DispatchQueue.main.async {
            box.value = MainActor.assumeIsolated {
                captureOnMainActor()
            }
            sem.signal()
        }
        let waited = sem.wait(timeout: .now() + .milliseconds(max(1, min(maxMainThreadWaitMS, 500))))
        guard waited == .success else { return nil }
        return box.value
    }

    /// Captures the active `UIWindow` hierarchy (Zero-PII) and records both `layout_snapshot`
    /// and masked wireframe `screenshot` artifacts via `client.recordMaskedArtifact(...)`.
    @discardableResult
    public static func captureAndRecord(
        client: CaliperClient,
        triggerEventID: String,
        triggerKind: String,
        screen: String,
        maxMainThreadWaitMS: Int = 0,
        requirePolicyEnabled: Bool = true
    ) -> (layoutEventID: String?, screenshotEventID: String?) {
        guard !requirePolicyEnabled || client.isCollectorEnabled("diagnostic_artifact") else {
            return (nil, nil)
        }
        guard let snap = captureCurrentWindowSnapshot(maxMainThreadWaitMS: maxMainThreadWaitMS) else {
            return (nil, nil)
        }
        return CaliperDiagnosticArtifactBuilder.recordLayoutAndWireframe(
            client: client,
            triggerEventID: triggerEventID,
            triggerKind: triggerKind,
            screen: screen,
            viewportWidth: snap.viewportWidth,
            viewportHeight: snap.viewportHeight,
            root: snap.root,
            requirePolicyEnabled: requirePolicyEnabled
        )
    }

    @MainActor
    private static func captureOnMainActor() -> (root: CaliperLayoutNode, viewportWidth: Int, viewportHeight: Int)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        guard let window = activeScene?.windows.first(where: { $0.isKeyWindow && !$0.isHidden })
            ?? activeScene?.windows.first(where: { !$0.isHidden }) else {
            return nil
        }

        let rawScale = window.screen.scale
        let scale: CGFloat = (rawScale.isFinite && rawScale >= 1.0) ? rawScale : 1.0
        let vw = max(1, safeCoord(window.bounds.width * scale))
        let vh = max(1, safeCoord(window.bounds.height * scale))

        var remaining = CaliperDiagnosticArtifactBuilder.maxNodes
        let root = walkView(
            window,
            in: window,
            scale: scale,
            level: 1,
            remaining: &remaining
        )
        return (root: CaliperDiagnosticArtifactBuilder.sanitizeTree(root), viewportWidth: vw, viewportHeight: vh)
    }

    private static func safeCoord(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 0 }
        let rounded = value.rounded()
        if rounded <= 0 { return 0 }
        let cap = CGFloat(CaliperDiagnosticArtifactBuilder.maxDimensionPx)
        return Int(min(rounded, cap))
    }

    @MainActor
    private static func walkView(
        _ view: UIView,
        in window: UIWindow,
        scale: CGFloat,
        level: Int,
        remaining: inout Int
    ) -> CaliperLayoutNode {
        remaining = max(0, remaining - 1)

        // Extract ONLY class name, scrubbed accessibilityIdentifier, and window-relative bounds.
        let className = NSStringFromClass(type(of: view))
        let rawID = view.accessibilityIdentifier
        let scrubbedID: String?
        if let rawID, !rawID.isEmpty {
            let clean = CaliperPIIScrubber.scrub(rawID).trimmingCharacters(in: .whitespacesAndNewlines)
            let capped = String(clean.prefix(CaliperDiagnosticArtifactBuilder.maxIdentifierChars))
            scrubbedID = capped.isEmpty ? nil : capped
        } else {
            scrubbedID = nil
        }

        let rect = view.convert(view.bounds, to: window)
        let l = safeCoord(rect.minX * scale)
        let t = safeCoord(rect.minY * scale)
        let r = max(l, safeCoord(rect.maxX * scale))
        let b = max(t, safeCoord(rect.maxY * scale))
        let masked: Bool? = CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(className) ? true : nil

        var children: [CaliperLayoutNode] = []
        if level < CaliperDiagnosticArtifactBuilder.maxDepth, remaining > 0 {
            for subview in view.subviews {
                guard remaining > 0 else { break }
                if subview.isHidden || subview.alpha <= 0.01 {
                    continue
                }
                children.append(
                    walkView(
                        subview,
                        in: window,
                        scale: scale,
                        level: level + 1,
                        remaining: &remaining
                    )
                )
            }
        }

        return CaliperLayoutNode(
            className: className,
            id: scrubbedID,
            bounds: [l, t, r, b],
            masked: masked,
            children: children.isEmpty ? nil : children
        )
    }
}
#endif
