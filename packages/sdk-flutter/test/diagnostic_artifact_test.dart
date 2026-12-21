import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter_test/flutter_test.dart';

class _ArtifactFakeBridge implements CaliperPlatformBridge {
  final List<Map<String, Object?>> events = <Map<String, Object?>>[];
  final List<Map<String, Object?>> artifacts = <Map<String, Object?>>[];
  int flushCount = 0;

  @override
  Future<void> initializeNative({
    required String endpointUrl,
    String? apiKey,
    required String appId,
    required String env,
    required String appVersion,
    required String buildNumber,
    String? gitSha,
    String? userHash,
    required String adapter,
    required bool disableNativeFluency,
    required bool disableNativeAutoScenes,
    List<String> tracePropagationTargets = const <String>[],
  }) async {}

  @override
  Future<void> setScene(String scene) async {}

  @override
  Future<void> addBreadcrumb(String category, String message) async {}

  @override
  Future<void> markRuntimeInitDone() async {}

  @override
  Future<void> markFirstContentFrame({double? runtimeInitMs}) async {}

  @override
  Future<void> enqueueEvent({
    required String kind,
    required String scene,
    String? windowId,
    String? eventId,
    required String payloadJson,
    bool bypassSampling = false,
  }) async {
    events.add(<String, Object?>{
      'kind': kind,
      'scene': scene,
      'windowId': windowId,
      'eventId': eventId,
      'payload': jsonDecode(payloadJson) as Map<String, dynamic>,
      'bypassSampling': bypassSampling,
    });
  }

  @override
  Future<void> recordDiagnosticArtifact({
    required String artifactType,
    required String triggerEventId,
    required String triggerKind,
    required String contentType,
    required Uint8List bytes,
    int? widthPx,
    int? heightPx,
    String? scene,
  }) async {
    artifacts.add(<String, Object?>{
      'artifactType': artifactType,
      'triggerEventId': triggerEventId,
      'triggerKind': triggerKind,
      'contentType': contentType,
      'bytes': bytes,
      'widthPx': widthPx,
      'heightPx': heightPx,
      'scene': scene,
    });
  }

  @override
  Future<void> flush() async {
    flushCount += 1;
  }
}

int _readUint32BE(Uint8List data, int offset) =>
    ((data[offset] << 24) |
        (data[offset + 1] << 16) |
        (data[offset + 2] << 8) |
        data[offset + 3]) &
    0xffffffff;

int _countNodes(CaliperLayoutNode node) {
  var total = 1;
  for (final child in node.children) {
    total += _countNodes(child);
  }
  return total;
}

int _maxTreeDepth(CaliperLayoutNode node) {
  if (node.children.isEmpty) return 0;
  var deepest = 0;
  for (final child in node.children) {
    final d = 1 + _maxTreeDepth(child);
    if (d > deepest) deepest = d;
  }
  return deepest;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await CaliperFlutter.dispose();
  });

  group('CaliperDiagnosticArtifactBuilder (Zero-PII M4b)', () {
    test('FIPS 180-4 SHA-256 matches official NIST test vectors', () {
      expect(
        CaliperDiagnosticArtifactBuilder.sha256Hex(const <int>[]),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        CaliperDiagnosticArtifactBuilder.sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        CaliperDiagnosticArtifactBuilder.sha256Hex(
          utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      // 64-byte single-block boundary vectors.
      final sixtyFourBytes = '0123456789abcdef' * 4;
      expect(sixtyFourBytes.length, 64);
      expect(
        CaliperDiagnosticArtifactBuilder.sha256Hex(utf8.encode(sixtyFourBytes)),
        'a8ae6e6ee929abea3afcfc5258c8ccd6f85273e0d4626d26c7279f3250f77c8e',
      );
      expect(
        CaliperDiagnosticArtifactBuilder.sha256Hex(utf8.encode('a' * 64)),
        'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb',
      );
    });

    test(
        'sensitive widget masking, PII scrubbing, depth=12 and nodes=128 pruning',
        () {
      for (final sensitive in const <String>[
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
        'CupertinoTextField',
        'CachedNetworkImage',
        'InAppWebView',
        'SearchInput',
        'PasswordField',
      ]) {
        expect(
          CaliperDiagnosticArtifactBuilder.isSensitiveWidgetClass(sensitive),
          isTrue,
          reason: '$sensitive must be masked',
        );
      }
      for (final neutral in const <String>[
        'Scaffold',
        'Column',
        'Row',
        'Container',
        'ListView',
        'Card',
        'SizedBox',
        'Stack',
      ]) {
        expect(
          CaliperDiagnosticArtifactBuilder.isSensitiveWidgetClass(neutral),
          isFalse,
          reason: '$neutral is a structural container',
        );
      }

      // Build a deep chain of depth 18 to verify pruning to maxDepth=12.
      var deep = const CaliperLayoutNode(
        className: 'Text',
        id: 'leaf_user@example.com_Bearer secretToken12345',
        bounds: <int>[10, 20, 200, 60],
        masked: false,
      );
      for (var i = 17; i >= 0; i -= 1) {
        deep = CaliperLayoutNode(
          className: 'Container',
          id: 'lvl_${i}_${'x' * 80}',
          bounds: const <int>[0, 0, 1080, 2400],
          children: <CaliperLayoutNode>[deep],
        );
      }
      final prunedDeep = CaliperDiagnosticArtifactBuilder.sanitizeTree(deep);
      expect(
          _maxTreeDepth(prunedDeep), CaliperDiagnosticArtifactBuilder.maxDepth);
      expect(prunedDeep.id!.length, 64);

      // Build a wide tree of 200 children to verify pruning to maxNodes=128.
      final wideRoot = CaliperLayoutNode(
        className: 'ListView',
        id: 'feed:alice@corp.io Bearer tok_999',
        bounds: const <int>[0, 0, 1080, 2400],
        children: List<CaliperLayoutNode>.generate(
          200,
          (int i) => CaliperLayoutNode(
            className: i.isEven ? 'Text' : 'Image',
            id: 'item_${i}:bob@example.org',
            bounds: <int>[16, i * 20, 1064, i * 20 + 18],
            masked: false,
          ),
        ),
      );
      final prunedWide =
          CaliperDiagnosticArtifactBuilder.sanitizeTree(wideRoot);
      expect(
          _countNodes(prunedWide), CaliperDiagnosticArtifactBuilder.maxNodes);
      expect(prunedWide.masked, isFalse);
      expect(prunedWide.id, 'feed:[REDACTED_EMAIL] Bearer [REDACTED_TOKEN]');
      for (final child in prunedWide.children) {
        expect(child.masked, isTrue);
        expect(child.id, isNot(contains('bob@example.org')));
        expect(child.id, contains('[REDACTED_EMAIL]'));
      }
    });

    test(
        'layout_snapshot schema and masked wireframe PNG pass structural & 2 MiB checks',
        () {
      const tree = CaliperLayoutNode(
        className: 'Scaffold',
        id: 'checkout_root',
        bounds: <int>[0, 0, 1080, 2400],
        children: <CaliperLayoutNode>[
          CaliperLayoutNode(
            className: 'Text',
            id: 'owner:alice@example.com',
            bounds: <int>[48, 88, 520, 148],
          ),
          CaliperLayoutNode(
            className: 'Image',
            id: 'hero_card_0',
            bounds: <int>[32, 200, 1048, 840],
          ),
          CaliperLayoutNode(
            className: 'TextField',
            id: 'auth:Bearer superSecretToken999',
            bounds: <int>[32, 900, 1048, 1020],
          ),
        ],
      );

      final bundle = CaliperDiagnosticArtifactBuilder.buildCrashArtifacts(
        screen: 'checkout',
        viewportWidth: 1080,
        viewportHeight: 2400,
        root: tree,
      );

      // 1. Layout snapshot JSON contract check.
      final layout = bundle.layoutSnapshot;
      expect(layout.artifactType, 'layout_snapshot');
      expect(layout.contentType, 'application/json');
      expect(layout.bytes.length, greaterThan(0));
      expect(
        layout.bytes.length,
        lessThanOrEqualTo(CaliperDiagnosticArtifactBuilder.maxArtifactBytes),
      );
      expect(
        layout.sha256,
        CaliperDiagnosticArtifactBuilder.sha256Hex(layout.bytes),
      );
      expect(RegExp(r'^[a-f0-9]{64}$').hasMatch(layout.sha256), isTrue);

      final rawJson = utf8.decode(layout.bytes);
      expect(rawJson, isNot(contains('alice@example.com')));
      expect(rawJson, isNot(contains('superSecretToken999')));

      final doc = jsonDecode(rawJson) as Map<String, dynamic>;
      expect(doc['schema'], 'caliper.layout_snapshot.v1');
      expect(doc['masked'], isTrue);
      expect(doc['pii_mode'], 'zero_text_zero_image');
      expect(doc['screen'], 'checkout');
      expect(doc['viewport'], <String, int>{'width': 1080, 'height': 2400});

      final rootJson = doc['root'] as Map<String, dynamic>;
      expect(rootJson['class'], 'Scaffold');
      expect(rootJson['masked'], isFalse);
      final childrenJson = rootJson['children'] as List<dynamic>;
      expect(childrenJson.length, 3);
      expect((childrenJson[0] as Map<String, dynamic>)['masked'], isTrue);
      expect((childrenJson[0] as Map<String, dynamic>)['id'],
          'owner:[REDACTED_EMAIL]');
      expect((childrenJson[1] as Map<String, dynamic>)['masked'], isTrue);
      expect((childrenJson[2] as Map<String, dynamic>)['masked'], isTrue);
      expect(
        (childrenJson[2] as Map<String, dynamic>)['id'],
        'auth:Bearer [REDACTED_TOKEN]',
      );

      // 2. Masked wireframe PNG RFC 2083 validation.
      final shot = bundle.screenshot;
      expect(shot.artifactType, 'screenshot');
      expect(shot.contentType, 'image/png');
      expect(shot.widthPx, 240);
      expect(shot.heightPx, 533);
      expect(shot.bytes.length, greaterThan(64));
      expect(
        shot.bytes.length,
        lessThanOrEqualTo(CaliperDiagnosticArtifactBuilder.maxArtifactBytes),
      );
      expect(
          shot.sha256, CaliperDiagnosticArtifactBuilder.sha256Hex(shot.bytes));

      final png = shot.bytes;
      expect(
        png.sublist(0, 8),
        const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );

      // Parse PNG chunks: IHDR -> IDAT -> IEND.
      var pos = 8;
      int? ihdrW;
      int? ihdrH;
      final idatPayload = BytesBuilder(copy: false);
      var sawIend = false;

      while (pos < png.length) {
        final chunkLen = _readUint32BE(png, pos);
        final chunkType = ascii.decode(png.sublist(pos + 4, pos + 8));
        final chunkData = png.sublist(pos + 8, pos + 8 + chunkLen);
        pos += 12 + chunkLen;

        if (chunkType == 'IHDR') {
          expect(chunkLen, 13);
          ihdrW = _readUint32BE(chunkData, 0);
          ihdrH = _readUint32BE(chunkData, 4);
          expect(chunkData[8], 8); // 8-bit depth
          expect(chunkData[9], 6); // RGBA
        } else if (chunkType == 'IDAT') {
          idatPayload.add(chunkData);
        } else if (chunkType == 'IEND') {
          expect(chunkLen, 0);
          sawIend = true;
        }
      }

      expect(ihdrW, 240);
      expect(ihdrH, 533);
      expect(sawIend, isTrue);

      final decompressed = zlib.decode(idatPayload.takeBytes());
      expect(decompressed.length, 533 * (1 + 240 * 4));
      // Every scanline uses filter type 0 (None).
      for (var y = 0; y < 533; y += 1) {
        expect(decompressed[y * (1 + 240 * 4)], 0);
      }
    });

    test('CaliperFlutter captures crash artifacts only when opted-in AND fatal',
        () async {
      final bridge = _ArtifactFakeBridge();
      await CaliperFlutter.init(
        const CaliperFlutterConfig(
          endpointUrl: 'http://127.0.0.1:8080',
          appId: 'dev.caliper.flutter',
          appVersion: '1.12.0',
          buildNumber: '112',
          enableAutoHttpTracking: false,
          autoMarkFirstContentFrame: false,
          enableCrashDiagnosticArtifacts: true,
          flushInterval: Duration.zero,
        ),
        bridge: bridge,
      );

      // Non-fatal exception must NOT trigger diagnostic artifact capture.
      CaliperFlutter.captureException(
        StateError('recoverable'),
        StackTrace.empty,
        fatal: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(bridge.artifacts, isEmpty);

      // Fatal crash triggers both layout_snapshot and masked screenshot linked to eventId.
      CaliperFlutter.captureException(
        StateError('fatal crash'),
        StackTrace.empty,
        fatal: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final fatalCrash = bridge.events.lastWhere((e) => e['kind'] == 'crash');
      final triggerId = fatalCrash['eventId'] as String;
      expect(triggerId.length, 36);
      expect(bridge.artifacts.length, 2);
      expect(
        bridge.artifacts.map((a) => a['artifactType']).toList(),
        <String>['layout_snapshot', 'screenshot'],
      );
      for (final art in bridge.artifacts) {
        expect(art['triggerEventId'], triggerId);
        expect(art['triggerKind'], 'crash');
      }
    });
  });
}
