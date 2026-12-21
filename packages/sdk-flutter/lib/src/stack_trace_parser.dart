/// One structured stack frame matching Caliper `spec/protocol/events.schema.json`.
class DartStackFrame {
  const DartStackFrame({
    this.module,
    required this.symbol,
    this.file,
    this.line,
    this.address,
    this.buildId,
    required this.inApp,
  });

  final String? module;
  final String symbol;
  final String? file;
  final int? line;
  final String? address;
  final String? buildId;
  final bool inApp;

  Map<String, Object?> toJson() {
    final map = <String, Object?>{
      'symbol': _truncate(symbol, 256),
      'in_app': inApp,
    };
    if (module != null && module!.isNotEmpty) {
      map['module'] = _truncate(module!, 128);
    }
    if (file != null && file!.isNotEmpty) {
      map['file'] = _truncate(file!, 256);
    }
    if (line != null && line! > 0) {
      map['line'] = line;
    }
    if (address != null && address!.isNotEmpty) {
      map['address'] = _truncate(address!, 32);
    }
    if (buildId != null && buildId!.isNotEmpty) {
      map['build_id'] = _truncate(buildId!, 64);
    }
    return map;
  }

  static String _truncate(String s, int maxLen) =>
      s.length <= maxLen ? s : s.substring(0, maxLen);
}

/// Parsed Dart stack trace supporting both symbolic (debug/unobfuscated) and
/// Release AOT obfuscated (`--obfuscate --split-debug-info`) stack traces.
class DartParsedStackTrace {
  const DartParsedStackTrace({
    required this.frames,
    required this.obfuscated,
    this.buildId,
    this.os,
    this.arch,
    this.threadName,
  });

  final List<DartStackFrame> frames;
  final bool obfuscated;
  final String? buildId;
  final String? os;
  final String? arch;
  final String? threadName;
}

/// Zero-dependency parser for Dart VM & Flutter AOT stack traces.
abstract final class DartStackTraceParser {
  static final RegExp _buildIdRe = RegExp(r"build_id:\s*'([a-fA-F0-9-]+)'");
  static final RegExp _osArchRe =
      RegExp(r'\bos:\s*([a-zA-Z0-9_]+)\s+arch:\s*([a-zA-Z0-9_]+)');
  static final RegExp _threadNameRe = RegExp(r'\bname\s+([^\s,]+)');

  // Release AOT non-symbolic line:
  //   #00 abs 0000007a1213c4f8 virt 00000000000fc4f8 _kDartIsolateSnapshotInstructions+0xf14f8
  //   #01 abs 0000000104a1b2c0 _kDartIsolateSnapshotInstructions+0xef110
  static final RegExp _aotFrameRe = RegExp(
    r'^#\d+\s+abs\s+([a-fA-F0-9]+)(?:\s+virt\s+([a-fA-F0-9]+))?(?:\s+(.+))?$',
  );

  // Symbolic Dart VM line:
  //   #0      CheckoutController.submit (package:shop_app/checkout/controller.dart:142:7)
  //   #1      _rootRun (dart:async/zone.dart:1399:13)
  static final RegExp _symbolicFrameRe = RegExp(
    r'^#\d+\s+(.+?)\s+\((.+?)(?::(\d+)(?::\d+)?)?\)$',
  );

  // Package prefix used to identify in-app frames when symbolic.
  static const List<String> _frameworkPrefixes = <String>[
    'dart:',
    'package:flutter/',
    'package:flutter_test/',
    'package:caliper_flutter/',
  ];

  /// Parses raw `StackTrace.toString()` into bounded Caliper `StackFrame` records.
  static DartParsedStackTrace parse(
    String rawStack, {
    int maxFrames = 64,
    List<String> extraFrameworkPackages = const <String>[],
  }) {
    if (rawStack.trim().isEmpty) {
      return const DartParsedStackTrace(
          frames: <DartStackFrame>[], obfuscated: false);
    }

    String? buildId;
    String? os;
    String? arch;
    String? threadName;
    var sawAotHeader = false;
    final frames = <DartStackFrame>[];

    final lines = rawStack.split('\n');
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line == '<asynchronous suspension>') {
        continue;
      }

      if (buildId == null) {
        final bidMatch = _buildIdRe.firstMatch(line);
        if (bidMatch != null) {
          buildId = bidMatch.group(1)?.toLowerCase();
          sawAotHeader = true;
          continue;
        }
      }
      if (os == null) {
        final oaMatch = _osArchRe.firstMatch(line);
        if (oaMatch != null) {
          os = oaMatch.group(1)?.toLowerCase();
          arch = oaMatch.group(2)?.toLowerCase();
          sawAotHeader = true;
          continue;
        }
      }
      if (threadName == null && line.startsWith('pid:')) {
        final tnMatch = _threadNameRe.firstMatch(line);
        if (tnMatch != null) {
          threadName = tnMatch.group(1);
          sawAotHeader = true;
          continue;
        }
      }
      if (line.startsWith('***') ||
          line.startsWith('Warning:') ||
          line.startsWith('isolate_dso_base:') ||
          line.startsWith('isolate_instructions:') ||
          line.startsWith('vm_dso_base:')) {
        sawAotHeader = true;
        continue;
      }

      if (frames.length >= maxFrames) {
        break;
      }

      final aot = _aotFrameRe.firstMatch(line);
      if (aot != null) {
        sawAotHeader = true;
        final absHex = aot.group(1)!;
        final virtHex = aot.group(2);
        final symOffset = aot.group(3)?.trim();
        final normalizedAddr = virtHex != null && virtHex.isNotEmpty
            ? _formatHex(virtHex)
            : _formatHex(absHex);
        final module = os == 'ios' ? 'App' : 'libapp.so';
        final symbolText = (symOffset != null && symOffset.isNotEmpty)
            ? symOffset
            : normalizedAddr;
        final isVmStub = symbolText.contains('_kDartVmSnapshotInstructions');
        frames.add(DartStackFrame(
          module: module,
          symbol: symbolText,
          address: normalizedAddr,
          buildId: buildId,
          inApp: !isVmStub,
        ));
        continue;
      }

      final sym = _symbolicFrameRe.firstMatch(line);
      if (sym != null) {
        final symbolName = sym.group(1)!.trim();
        final fileUri = sym.group(2)!.trim();
        final lineNum = int.tryParse(sym.group(3) ?? '');
        final module = _extractModuleFromUri(fileUri);
        final inApp = _isInAppFile(fileUri, extraFrameworkPackages);
        frames.add(DartStackFrame(
          module: module,
          symbol: symbolName,
          file: fileUri,
          line: lineNum,
          inApp: inApp,
        ));
        continue;
      }

      // Fallback for non-standard Dart frame lines starting with '#'.
      if (line.startsWith('#')) {
        frames.add(DartStackFrame(
          module: 'dart',
          symbol: line,
          inApp: true,
        ));
      }
    }

    return DartParsedStackTrace(
      frames: frames,
      obfuscated: sawAotHeader,
      buildId: buildId,
      os: os,
      arch: arch,
      threadName: threadName,
    );
  }

  /// Generates a deterministic, low-cardinality issue fingerprint safe for aggregation.
  static String buildFingerprint(
    String exceptionType,
    DartParsedStackTrace parsed, {
    String fallbackMessage = 'error',
  }) {
    final cleanType = _sanitizeToken(exceptionType, maxLen: 40);
    DartStackFrame? anchor;
    for (final f in parsed.frames) {
      if (f.inApp) {
        anchor = f;
        break;
      }
    }
    anchor ??= parsed.frames.isNotEmpty ? parsed.frames.first : null;

    if (anchor != null) {
      final loc = parsed.obfuscated
          ? (anchor.address ?? anchor.symbol)
          : '${anchor.symbol}_${anchor.line ?? 0}';
      return _truncate(
        'flutter-$cleanType-${_sanitizeToken(loc, maxLen: 72)}',
        128,
      );
    }
    return _truncate(
      'flutter-$cleanType-${_sanitizeToken(fallbackMessage, maxLen: 64)}',
      128,
    );
  }

  static String _formatHex(String rawHex) {
    final trimmed = rawHex.toLowerCase().replaceFirst(RegExp(r'^0x'), '');
    final compact = trimmed.replaceFirst(RegExp(r'^0+(?=[a-f0-9])'), '');
    return '0x$compact';
  }

  static String _extractModuleFromUri(String uri) {
    if (uri.startsWith('package:')) {
      final slash = uri.indexOf('/');
      if (slash > 8) {
        return uri.substring(0, slash);
      }
    }
    if (uri.startsWith('dart:')) {
      final slash = uri.indexOf('/');
      return slash > 5 ? uri.substring(0, slash) : uri;
    }
    return 'dart';
  }

  static bool _isInAppFile(String uri, List<String> extraFrameworkPackages) {
    for (final prefix in _frameworkPrefixes) {
      if (uri.startsWith(prefix)) return false;
    }
    for (final pkg in extraFrameworkPackages) {
      if (uri.startsWith('package:$pkg/')) return false;
    }
    return true;
  }

  static String _sanitizeToken(String raw, {required int maxLen}) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]+'), '_');
    final collapsed =
        cleaned.replaceAll(RegExp(r'_+'), '_').replaceAll(RegExp(r'^_|_$'), '');
    final safe = collapsed.isEmpty ? 'unknown' : collapsed;
    return _truncate(safe, maxLen);
  }

  static String _truncate(String s, int maxLen) =>
      s.length <= maxLen ? s : s.substring(0, maxLen);
}
