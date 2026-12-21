import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:math' as math;
import 'dart:typed_data';

/// Shared Zero-PII scrubber removing email addresses and Bearer tokens before
/// any identifier leaves the device in a diagnostic artifact.
abstract final class CaliperPiiScrubber {
  static final RegExp _emailRegex = RegExp(
    r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );
  static final RegExp _bearerRegex = RegExp(
    r'(bearer\s+)[A-Za-z0-9._-]+',
    caseSensitive: false,
  );

  /// Redacts email addresses and Bearer tokens from [text].
  static String scrub(String text) {
    if (text.isEmpty) return text;
    var out = text.replaceAll(_emailRegex, '[REDACTED_EMAIL]');
    out = out.replaceAllMapped(
      _bearerRegex,
      (Match m) => '${m.group(1)}[REDACTED_TOKEN]',
    );
    return out;
  }
}

/// Sanitized, Zero-PII layout tree node describing a widget's geometry and
/// masking state without ever holding raw text, semantics labels, or pixels.
class CaliperLayoutNode {
  const CaliperLayoutNode({
    required this.className,
    this.id,
    required this.bounds,
    this.masked = false,
    this.children = const <CaliperLayoutNode>[],
  });

  final String className;
  final String? id;

  /// Bounding rectangle `[left, top, right, bottom]` in viewport coordinates.
  final List<int> bounds;
  final bool masked;
  final List<CaliperLayoutNode> children;

  Map<String, Object?> toJson() => <String, Object?>{
        'class': className,
        if (id != null && id!.isNotEmpty) 'id': id,
        'bounds': bounds,
        'masked': masked,
        'children': children
            .map((CaliperLayoutNode c) => c.toJson())
            .toList(growable: false),
      };
}

/// Encoded, masked diagnostic artifact ready for upload through the native SDK.
class CaliperDiagnosticArtifact {
  const CaliperDiagnosticArtifact({
    required this.artifactType,
    required this.contentType,
    required this.bytes,
    required this.sha256,
    this.widthPx,
    this.heightPx,
  });

  /// `"layout_snapshot"` or `"screenshot"`.
  final String artifactType;

  /// `"application/json"` or `"image/png"`.
  final String contentType;

  final Uint8List bytes;

  /// Lowercase 64-character FIPS 180-4 SHA-256 hex digest of [bytes].
  final String sha256;

  final int? widthPx;
  final int? heightPx;

  int get sizeBytes => bytes.length;
}

/// Pure-Dart Zero-PII layout snapshot sanitizer, RFC 2083 masked wireframe PNG
/// encoder, and FIPS 180-4 SHA-256 builder (zero Flutter or third-party deps).
abstract final class CaliperDiagnosticArtifactBuilder {
  static const String layoutSnapshotSchema = 'caliper.layout_snapshot.v1';
  static const String piiMode = 'zero_text_zero_image';
  static const int maxArtifactBytes = 2 * 1024 * 1024;
  static const int maxDepth = 12;
  static const int maxNodes = 128;
  static const int maxIdentifierChars = 64;
  static const int maxDimensionPx = 8192;

  static const Set<String> _exactSensitiveClasses = <String>{
    'Text',
    'RichText',
    'SelectableText',
    'EditableText',
    'TextField',
    'TextFormField',
    'Image',
    'RawImage',
    'FadeInImage',
    'WebView',
  };

  static const List<String> _sensitiveTokens = <String>[
    'text',
    'image',
    'webview',
    'web_view',
    'input',
    'field',
  ];

  static final List<int> _pngSignature = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  static final Uint32List _crc32Table = _buildCrc32Table();
  static final Uint32List _sha256InitH = _computeSha256InitialHash();
  static final Uint32List _sha256K = _computeSha256RoundConstants();

  /// Returns `true` when [className] represents a widget that may render text,
  /// user input, images, or web content and therefore MUST be masked.
  static bool isSensitiveWidgetClass(String className) {
    final trimmed = className.trim();
    if (trimmed.isEmpty) return false;
    if (_exactSensitiveClasses.contains(trimmed)) return true;
    final lower = trimmed.toLowerCase();
    for (final token in _sensitiveTokens) {
      if (lower.contains(token)) return true;
    }
    return false;
  }

  /// Generates a lowercase RFC 4122 UUIDv4 string suitable for `trigger_event_id`.
  static String generateUuidV4({math.Random? random}) {
    final rng = random ?? _secureRandom();
    final bytes = Uint8List(16);
    for (var i = 0; i < 16; i += 1) {
      bytes[i] = rng.nextInt(256);
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    final buf = StringBuffer();
    for (var i = 0; i < 16; i += 1) {
      if (i == 4 || i == 6 || i == 8 || i == 10) {
        buf.write('-');
      }
      buf.write(bytes[i].toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  /// Sanitizes [root] by scrubbing PII from identifiers, capping identifiers to
  /// 64 characters, normalizing `[l, t, r, b]` bounds, forcing `masked: true`
  /// on all sensitive widget classes, and pruning to [maxDepth] and [maxNodes].
  static CaliperLayoutNode sanitizeTree(
    CaliperLayoutNode root, {
    int maxDepth = maxDepth,
    int maxNodes = maxNodes,
  }) {
    final depthCap = maxDepth < 0 ? 0 : maxDepth;
    final nodeCap = maxNodes < 1 ? 1 : maxNodes;
    var nodeCount = 0;

    CaliperLayoutNode visit(CaliperLayoutNode node, int depth) {
      nodeCount += 1;
      final cleanClass = _sanitizeText(node.className, fallback: 'Widget');
      final rawId = node.id;
      final cleanId = rawId == null ? null : _sanitizeOptionalId(rawId);
      final cleanBounds = _normalizeBounds(node.bounds);
      final isMasked = node.masked || isSensitiveWidgetClass(cleanClass);

      final sanitizedChildren = <CaliperLayoutNode>[];
      if (depth < depthCap && nodeCount < nodeCap) {
        for (final child in node.children) {
          if (nodeCount >= nodeCap) break;
          sanitizedChildren.add(visit(child, depth + 1));
        }
      }

      return CaliperLayoutNode(
        className: cleanClass,
        id: cleanId,
        bounds: cleanBounds,
        masked: isMasked,
        children: List<CaliperLayoutNode>.unmodifiable(sanitizedChildren),
      );
    }

    return visit(root, 0);
  }

  /// Serializes a Zero-PII `caliper.layout_snapshot.v1` JSON document bounded
  /// to [maxArtifactBytes].
  static Uint8List encodeLayoutSnapshotJson({
    required String screen,
    required int viewportWidth,
    required int viewportHeight,
    required CaliperLayoutNode root,
  }) {
    final cleanScreen = _sanitizeText(screen, fallback: 'unknown');
    final safeW = _clampViewportDim(viewportWidth, fallback: 1080);
    final safeH = _clampViewportDim(viewportHeight, fallback: 2400);
    final sanitizedRoot = sanitizeTree(root);

    Map<String, Object?> buildDoc(CaliperLayoutNode treeRoot) =>
        <String, Object?>{
          'schema': layoutSnapshotSchema,
          'masked': true,
          'pii_mode': piiMode,
          'screen': cleanScreen,
          'viewport': <String, int>{
            'width': safeW,
            'height': safeH,
          },
          'root': treeRoot.toJson(),
        };

    var encoded =
        Uint8List.fromList(utf8.encode(jsonEncode(buildDoc(sanitizedRoot))));
    if (encoded.length <= maxArtifactBytes) {
      return encoded;
    }

    // Fail-closed fallback: strip children if payload ever exceeded 2 MiB.
    final rootOnly = CaliperLayoutNode(
      className: sanitizedRoot.className,
      id: sanitizedRoot.id,
      bounds: sanitizedRoot.bounds,
      masked: sanitizedRoot.masked,
    );
    encoded = Uint8List.fromList(utf8.encode(jsonEncode(buildDoc(rootOnly))));
    return encoded;
  }

  /// Renders a Zero-PII RFC 2083 RGBA PNG wireframe purely from sanitized
  /// [CaliperLayoutNode] bounds: neutral containers, solid opaque mask blocks
  /// over sensitive widgets, and a red fault bar at the bottom. Never reads any
  /// raw text or image pixels.
  static ({Uint8List bytes, int widthPx, int heightPx})
      renderMaskedWireframePng({
    required int viewportWidth,
    required int viewportHeight,
    required CaliperLayoutNode root,
    int targetWidth = 240,
  }) {
    final vpW = _clampViewportDim(viewportWidth, fallback: 1080);
    final vpH = _clampViewportDim(viewportHeight, fallback: 2400);
    final sanitizedRoot = sanitizeTree(root);

    final clampedTargetW = targetWidth <= 0 ? 240 : targetWidth.clamp(16, 1024);

    ({Uint8List bytes, int widthPx, int heightPx}) renderAtWidth(int width) {
      final height = ((vpH * width) / vpW).round().clamp(16, 2048);
      final rgba = Uint8List(width * height * 4);

      void fillRect(
          int x0, int y0, int x1, int y1, int r, int g, int b, int a) {
        final left = x0.clamp(0, width);
        final top = y0.clamp(0, height);
        final right = x1.clamp(0, width);
        final bottom = y1.clamp(0, height);
        if (right <= left || bottom <= top) return;
        for (var y = top; y < bottom; y += 1) {
          var idx = (y * width + left) * 4;
          for (var x = left; x < right; x += 1) {
            rgba[idx] = r;
            rgba[idx + 1] = g;
            rgba[idx + 2] = b;
            rgba[idx + 3] = a;
            idx += 4;
          }
        }
      }

      void strokeRect(
          int x0, int y0, int x1, int y1, int r, int g, int b, int a) {
        if (x1 <= x0 || y1 <= y0) return;
        fillRect(x0, y0, x1, y0 + 1, r, g, b, a);
        fillRect(x0, y1 - 1, x1, y1, r, g, b, a);
        fillRect(x0, y0, x0 + 1, y1, r, g, b, a);
        fillRect(x1 - 1, y0, x1, y1, r, g, b, a);
      }

      // 1. Dark neutral wireframe background.
      fillRect(0, 0, width, height, 18, 23, 33, 255);

      // 2. Paint sanitized layout hierarchy from root down.
      void paintNode(CaliperLayoutNode node, int depth) {
        final b = node.bounds;
        final x0 = ((b[0] * width) / vpW).floor().clamp(0, width);
        final y0 = ((b[1] * height) / vpH).floor().clamp(0, height);
        final x1 = ((b[2] * width) / vpW).ceil().clamp(0, width);
        final y1 = ((b[3] * height) / vpH).ceil().clamp(0, height);

        if (x1 > x0 && y1 > y0) {
          if (node.masked) {
            final lower = node.className.toLowerCase();
            final isMedia = lower.contains('image') ||
                lower.contains('webview') ||
                lower.contains('web_view');
            if (isMedia) {
              // Solid opaque mask block for image/webview surfaces.
              fillRect(x0, y0, x1, y1, 58, 72, 102, 255);
              strokeRect(x0, y0, x1, y1, 92, 114, 156, 255);
            } else {
              // Solid opaque mask block for text/input/field widgets.
              fillRect(x0, y0, x1, y1, 84, 98, 124, 255);
              strokeRect(x0, y0, x1, y1, 116, 132, 160, 255);
            }
          } else {
            // Neutral structural container block.
            final step = depth.clamp(0, 5);
            fillRect(
              x0,
              y0,
              x1,
              y1,
              30 + step * 4,
              39 + step * 4,
              56 + step * 5,
              255,
            );
            strokeRect(x0, y0, x1, y1, 56, 70, 96, 255);
          }
        }

        for (final child in node.children) {
          paintNode(child, depth + 1);
        }
      }

      paintNode(sanitizedRoot, 0);

      // 3. Red fault indicator bar at the bottom of the wireframe.
      final margin = math.max(2, (width * 0.05).round());
      final barHeight = math.max(6, math.min(28, (height * 0.06).round()));
      final barTop = math.max(0, height - barHeight - margin);
      final barBottom = math.min(height, barTop + barHeight);
      final barLeft = math.min(margin, width - 1);
      final barRight = math.max(barLeft + 1, width - margin);
      fillRect(barLeft, barTop, barRight, barBottom, 245, 63, 63, 255);

      final innerPadX = math.max(2, (width * 0.04).round());
      final innerPadY = math.max(1, barHeight ~/ 3);
      final innerLeft = barLeft + innerPadX;
      final innerRight = math.max(innerLeft, barRight - innerPadX * 3);
      final innerTop = barTop + innerPadY;
      final innerBottom = math.max(innerTop + 1, barBottom - innerPadY);
      if (innerRight > innerLeft && innerBottom > innerTop) {
        fillRect(
          innerLeft,
          innerTop,
          innerRight,
          innerBottom,
          255,
          236,
          232,
          255,
        );
      }

      final pngBytes = _encodeRgbaPng(width, height, rgba);
      return (bytes: pngBytes, widthPx: width, heightPx: height);
    }

    var result = renderAtWidth(clampedTargetW);
    if (result.bytes.length > maxArtifactBytes && clampedTargetW > 120) {
      result = renderAtWidth(120);
    }
    return result;
  }

  /// Pure-Dart FIPS 180-4 SHA-256 hex digest (64 lowercase hex characters).
  static String sha256Hex(List<int> bytes) {
    final len = bytes.length;
    final rem = (len + 9) % 64;
    final padZeros = rem == 0 ? 0 : 64 - rem;
    final totalLen = len + 1 + padZeros + 8;
    final padded = Uint8List(totalLen);
    for (var i = 0; i < len; i += 1) {
      padded[i] = bytes[i] & 0xff;
    }
    padded[len] = 0x80;

    // 64-bit big-endian bit length: (len * 8).
    final hiBits = (len >>> 29) & 0xffffffff;
    final loBits = (len << 3) & 0xffffffff;
    final lenOff = totalLen - 8;
    padded[lenOff] = (hiBits >>> 24) & 0xff;
    padded[lenOff + 1] = (hiBits >>> 16) & 0xff;
    padded[lenOff + 2] = (hiBits >>> 8) & 0xff;
    padded[lenOff + 3] = hiBits & 0xff;
    padded[lenOff + 4] = (loBits >>> 24) & 0xff;
    padded[lenOff + 5] = (loBits >>> 16) & 0xff;
    padded[lenOff + 6] = (loBits >>> 8) & 0xff;
    padded[lenOff + 7] = loBits & 0xff;

    var h0 = _sha256InitH[0];
    var h1 = _sha256InitH[1];
    var h2 = _sha256InitH[2];
    var h3 = _sha256InitH[3];
    var h4 = _sha256InitH[4];
    var h5 = _sha256InitH[5];
    var h6 = _sha256InitH[6];
    var h7 = _sha256InitH[7];

    final w = Uint32List(64);
    for (var offset = 0; offset < totalLen; offset += 64) {
      for (var i = 0; i < 16; i += 1) {
        final j = offset + i * 4;
        w[i] = ((padded[j] << 24) |
                (padded[j + 1] << 16) |
                (padded[j + 2] << 8) |
                padded[j + 3]) &
            0xffffffff;
      }
      for (var i = 16; i < 64; i += 1) {
        final w15 = w[i - 15];
        final s0 = _rotr32(w15, 7) ^ _rotr32(w15, 18) ^ (w15 >>> 3);
        final w2 = w[i - 2];
        final s1 = _rotr32(w2, 17) ^ _rotr32(w2, 19) ^ (w2 >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h0;
      var b = h1;
      var c = h2;
      var d = h3;
      var e = h4;
      var f = h5;
      var g = h6;
      var h = h7;

      for (var i = 0; i < 64; i += 1) {
        final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (h + s1 + ch + _sha256K[i] + w[i]) & 0xffffffff;
        final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }

    final words = <int>[h0, h1, h2, h3, h4, h5, h6, h7];
    final hex = StringBuffer();
    for (final word in words) {
      hex.write(word.toRadixString(16).padLeft(8, '0'));
    }
    return hex.toString();
  }

  /// Builds both Zero-PII crash artifacts (`layout_snapshot` JSON and masked
  /// wireframe `screenshot` PNG) from a single sanitized widget geometry tree.
  static ({
    CaliperDiagnosticArtifact layoutSnapshot,
    CaliperDiagnosticArtifact screenshot,
  }) buildCrashArtifacts({
    required String screen,
    required int viewportWidth,
    required int viewportHeight,
    required CaliperLayoutNode root,
    int targetWidth = 240,
  }) {
    final sanitizedRoot = sanitizeTree(root);
    final layoutBytes = encodeLayoutSnapshotJson(
      screen: screen,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      root: sanitizedRoot,
    );
    final png = renderMaskedWireframePng(
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
      root: sanitizedRoot,
      targetWidth: targetWidth,
    );

    final layoutArtifact = CaliperDiagnosticArtifact(
      artifactType: 'layout_snapshot',
      contentType: 'application/json',
      bytes: layoutBytes,
      sha256: sha256Hex(layoutBytes),
    );
    final screenshotArtifact = CaliperDiagnosticArtifact(
      artifactType: 'screenshot',
      contentType: 'image/png',
      bytes: png.bytes,
      sha256: sha256Hex(png.bytes),
      widthPx: png.widthPx,
      heightPx: png.heightPx,
    );

    return (
      layoutSnapshot: layoutArtifact,
      screenshot: screenshotArtifact,
    );
  }

  static Uint8List _encodeRgbaPng(int width, int height, Uint8List rgba) {
    final rowStride = width * 4;
    final rawScanlines = Uint8List(height * (1 + rowStride));
    for (var y = 0; y < height; y += 1) {
      final dstOff = y * (1 + rowStride);
      rawScanlines[dstOff] = 0; // PNG filter type 0 (None)
      final srcOff = y * rowStride;
      rawScanlines.setRange(
        dstOff + 1,
        dstOff + 1 + rowStride,
        rgba,
        srcOff,
      );
    }

    final compressed = zlib.encode(rawScanlines);

    final ihdr = Uint8List(13);
    _writeUint32BE(ihdr, 0, width);
    _writeUint32BE(ihdr, 4, height);
    ihdr[8] = 8; // 8-bit channel depth
    ihdr[9] = 6; // RGBA truecolor with alpha
    ihdr[10] = 0; // deflate compression
    ihdr[11] = 0; // adaptive filtering
    ihdr[12] = 0; // non-interlaced

    final out = BytesBuilder(copy: false);
    out.add(_pngSignature);
    _writePngChunk(out, 'IHDR', ihdr);
    _writePngChunk(out, 'IDAT', compressed);
    _writePngChunk(out, 'IEND', const <int>[]);
    return out.takeBytes();
  }

  static void _writePngChunk(BytesBuilder out, String type, List<int> data) {
    final typeBytes = type.codeUnits;
    final lenBuf = Uint8List(4);
    _writeUint32BE(lenBuf, 0, data.length);
    out.add(lenBuf);
    out.add(typeBytes);
    if (data.isNotEmpty) {
      out.add(data);
    }
    final crc = _crc32(typeBytes, data);
    final crcBuf = Uint8List(4);
    _writeUint32BE(crcBuf, 0, crc);
    out.add(crcBuf);
  }

  static void _writeUint32BE(Uint8List target, int offset, int value) {
    target[offset] = (value >>> 24) & 0xff;
    target[offset + 1] = (value >>> 16) & 0xff;
    target[offset + 2] = (value >>> 8) & 0xff;
    target[offset + 3] = value & 0xff;
  }

  static int _crc32(List<int> typeBytes, List<int> data) {
    var crc = 0xffffffff;
    for (final b in typeBytes) {
      crc = _crc32Table[(crc ^ b) & 0xff] ^ (crc >>> 8);
    }
    for (final b in data) {
      crc = _crc32Table[(crc ^ b) & 0xff] ^ (crc >>> 8);
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }

  static Uint32List _buildCrc32Table() {
    final table = Uint32List(256);
    for (var n = 0; n < 256; n += 1) {
      var c = n;
      for (var k = 0; k < 8; k += 1) {
        if ((c & 1) != 0) {
          c = 0xedb88320 ^ (c >>> 1);
        } else {
          c = c >>> 1;
        }
      }
      table[n] = c & 0xffffffff;
    }
    return table;
  }

  static int _rotr32(int value, int shift) {
    final v = value & 0xffffffff;
    return ((v >>> shift) | ((v << (32 - shift)) & 0xffffffff)) & 0xffffffff;
  }

  static List<int> _firstNPrimes(int count) {
    final primes = <int>[];
    var candidate = 2;
    while (primes.length < count) {
      var isPrime = true;
      for (final p in primes) {
        if (p * p > candidate) break;
        if (candidate % p == 0) {
          isPrime = false;
          break;
        }
      }
      if (isPrime) primes.add(candidate);
      candidate += 1;
    }
    return primes;
  }

  static int _fractionalWord32(double value) {
    final frac = value - value.floorToDouble();
    return (frac * 4294967296.0).floor() & 0xffffffff;
  }

  static Uint32List _computeSha256InitialHash() {
    final primes = _firstNPrimes(8);
    final out = Uint32List(8);
    for (var i = 0; i < 8; i += 1) {
      out[i] = _fractionalWord32(math.sqrt(primes[i]));
    }
    return out;
  }

  static Uint32List _computeSha256RoundConstants() {
    final primes = _firstNPrimes(64);
    final out = Uint32List(64);
    for (var i = 0; i < 64; i += 1) {
      out[i] = _fractionalWord32(math.pow(primes[i], 1.0 / 3.0).toDouble());
    }
    return out;
  }

  static math.Random _secureRandom() {
    try {
      return math.Random.secure();
    } catch (_) {
      return math.Random();
    }
  }

  static String _sanitizeText(String input, {required String fallback}) {
    final scrubbed = CaliperPiiScrubber.scrub(input.trim());
    final capped = _capChars(scrubbed, maxIdentifierChars);
    return capped.isEmpty ? fallback : capped;
  }

  static String? _sanitizeOptionalId(String input) {
    final scrubbed = CaliperPiiScrubber.scrub(input.trim());
    final capped = _capChars(scrubbed, maxIdentifierChars);
    return capped.isEmpty ? null : capped;
  }

  static String _capChars(String input, int maxChars) {
    if (input.length <= maxChars) return input;
    var end = maxChars;
    final lastUnit = input.codeUnitAt(end - 1);
    if (lastUnit >= 0xd800 && lastUnit <= 0xdbff) {
      end -= 1;
    }
    return input.substring(0, end);
  }

  static List<int> _normalizeBounds(List<int> raw) {
    final l = raw.isNotEmpty ? raw[0] : 0;
    final t = raw.length > 1 ? raw[1] : 0;
    final rRaw = raw.length > 2 ? raw[2] : l;
    final bRaw = raw.length > 3 ? raw[3] : t;
    final r = rRaw < l ? l : rRaw;
    final b = bRaw < t ? t : bRaw;
    return List<int>.unmodifiable(<int>[l, t, r, b]);
  }

  static int _clampViewportDim(int value, {required int fallback}) {
    if (value <= 0) return fallback;
    if (value > maxDimensionPx) return maxDimensionPx;
    return value;
  }
}
