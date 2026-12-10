import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Platform bridge abstraction connecting the Flutter Dart adapter to the
/// Native Android (`CaliperAndroidAgent`) and iOS (`CaliperIOSAgent`) SDKs.
///
/// All persistence, offline spooling, Gzip compression, sampling lease checks,
/// native crash capture, FOOM detection, and PSS/phys_footprint sampling live
/// strictly inside the Native SDK.
abstract class CaliperPlatformBridge {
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
  });

  Future<void> setScene(String scene);

  Future<void> addBreadcrumb(String category, String message);

  Future<void> markRuntimeInitDone();

  Future<void> markFirstContentFrame({double? runtimeInitMs});

  Future<void> enqueueEvent({
    required String kind,
    required String scene,
    String? windowId,
    String? eventId,
    required String payloadJson,
    bool bypassSampling = false,
  });

  Future<void> recordDiagnosticArtifact({
    required String artifactType,
    required String triggerEventId,
    required String triggerKind,
    required String contentType,
    required Uint8List bytes,
    int? widthPx,
    int? heightPx,
    String? scene,
  });

  Future<void> flush();
}

/// Default `MethodChannel` implementation backed by `CaliperFlutterPlugin`
/// on Android (Kotlin) and iOS (Swift).
class MethodChannelCaliperBridge implements CaliperPlatformBridge {
  MethodChannelCaliperBridge({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'dev.caliper.apm/flutter';

  final MethodChannel _channel;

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
  }) async {
    await _channel.invokeMethod<void>('initializeNative', <String, Object?>{
      'endpointUrl': endpointUrl,
      if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
      'appId': appId,
      'env': env,
      'appVersion': appVersion,
      'buildNumber': buildNumber,
      if (gitSha != null && gitSha.isNotEmpty) 'gitSha': gitSha,
      if (userHash != null && userHash.isNotEmpty) 'userHash': userHash,
      'adapter': adapter,
      'disableNativeFluency': disableNativeFluency,
      'disableNativeAutoScenes': disableNativeAutoScenes,
      'tracePropagationTargets': tracePropagationTargets,
    });
  }

  @override
  Future<void> setScene(String scene) async {
    await _channel.invokeMethod<void>('setScene', <String, Object?>{
      'scene': scene,
    });
  }

  @override
  Future<void> addBreadcrumb(String category, String message) async {
    await _channel.invokeMethod<void>('addBreadcrumb', <String, Object?>{
      'category': category,
      'message': message,
    });
  }

  @override
  Future<void> markRuntimeInitDone() async {
    await _channel.invokeMethod<void>('markRuntimeInitDone');
  }

  @override
  Future<void> markFirstContentFrame({double? runtimeInitMs}) async {
    await _channel.invokeMethod<void>('markFirstContentFrame', <String, Object?>{
      if (runtimeInitMs != null) 'runtimeInitMs': runtimeInitMs,
    });
  }

  @override
  Future<void> enqueueEvent({
    required String kind,
    required String scene,
    String? windowId,
    String? eventId,
    required String payloadJson,
    bool bypassSampling = false,
  }) async {
    await _channel.invokeMethod<void>('enqueueEvent', <String, Object?>{
      'kind': kind,
      'scene': scene,
      'windowId': windowId,
      if (eventId != null && eventId.isNotEmpty) 'eventId': eventId,
      'payloadJson': payloadJson,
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
    await _channel.invokeMethod<void>(
      'recordDiagnosticArtifact',
      <String, Object?>{
        'artifactType': artifactType,
        'triggerEventId': triggerEventId,
        'triggerKind': triggerKind,
        'contentType': contentType,
        'bytes': bytes,
        if (widthPx != null) 'widthPx': widthPx,
        if (heightPx != null) 'heightPx': heightPx,
        if (scene != null && scene.isNotEmpty) 'scene': scene,
      },
    );
  }

  @override
  Future<void> flush() async {
    await _channel.invokeMethod<void>('flush');
  }
}
