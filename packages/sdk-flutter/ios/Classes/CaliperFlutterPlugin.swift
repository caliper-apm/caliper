import CryptoKit
import Flutter
import Foundation
import UIKit
import CaliperSDK

/// Caliper APM Flutter iOS Plugin bridging `dev.caliper.apm/flutter` MethodChannel calls
/// directly onto `CaliperIOSAgent` and its Native `CaliperClient`.
///
/// Preserves Native-First separation: `CaliperSDK` retains zero Flutter dependencies, while
/// Flutter apps automatically inherit C/Mach crash reporting, 9-branch FOOM detection,
/// Watchdog, MetricKit, `phys_footprint`/CPU sampling, and offline disk spooling.
public final class CaliperFlutterPlugin: NSObject, FlutterPlugin {
    public static let channelName = "dev.caliper.apm/flutter"
    public static let sdkVersion = "1.11.0"
    private static let maxArtifactBytes = 2 * 1024 * 1024

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
        let instance = CaliperFlutterPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]

        switch call.method {
        case "initializeNative":
            handleInitializeNative(args: args)
            result(nil)

        case "setScene":
            let scene = (args["scene"] as? String) ?? "unknown"
            CaliperIOSAgent.setScene(scene)
            result(nil)

        case "addBreadcrumb":
            let category = (args["category"] as? String) ?? "custom"
            let message = (args["message"] as? String) ?? ""
            CaliperIOSAgent.client()?.addBreadcrumb(category: category, message: message)
            result(nil)

        case "markRuntimeInitDone":
            CaliperIOSAgent.markRuntimeInitDone()
            result(nil)

        case "markFirstContentFrame":
            let runtimeInitMS = (args["runtimeInitMs"] as? NSNumber)?.doubleValue
            CaliperIOSAgent.markFirstContentFrame(runtimeInitMS: runtimeInitMS)
            result(nil)

        case "enqueueEvent":
            handleEnqueueEvent(args: args)
            result(nil)

        case "recordDiagnosticArtifact":
            handleRecordDiagnosticArtifact(args: args)
            result(nil)

        case "flush":
            if let client = CaliperIOSAgent.client() {
                Task { _ = try? await client.flush() }
            }
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func handleInitializeNative(args: [String: Any]) {
        guard let endpointStr = args["endpointUrl"] as? String,
              let endpointURL = URL(string: endpointStr) else {
            return
        }
        let appID = (args["appId"] as? String) ?? Bundle.main.bundleIdentifier ?? "dev.caliper.flutter"
        let env = (args["env"] as? String) ?? "prod"
        let appVersion = (args["appVersion"] as? String) ?? "1.0.0"
        let buildNumber = (args["buildNumber"] as? String) ?? "1"
        let apiKey = args["apiKey"] as? String
        let gitSHA = args["gitSha"] as? String
        let userHash = args["userHash"] as? String
        let adapter = (args["adapter"] as? String) ?? "flutter"
        let disableNativeFluency = (args["disableNativeFluency"] as? Bool) ?? true
        let disableNativeAutoScenes = (args["disableNativeAutoScenes"] as? Bool) ?? true
        let targets = (args["tracePropagationTargets"] as? [String]) ?? []

        let (installSeed, installHash) = loadOrCreateInstallIdentity()
        let config = CaliperConfig(
            endpointURL: endpointURL,
            apiKey: apiKey,
            resource: ResourceIdentity(
                appID: appID,
                platform: "ios",
                env: env,
                appVersion: appVersion,
                buildNumber: buildNumber,
                gitSHA: gitSHA,
                adapter: adapter,
                sdkName: "caliper-flutter",
                sdkVersion: Self.sdkVersion,
                installHash: installHash,
                userHash: userHash,
                osVersion: UIDevice.current.systemVersion,
                deviceModel: hardwareModelIdentifier()
            ),
            installSeed: installSeed,
            tracePropagationTargets: targets
        )
        let options = CaliperIOSAgentOptions(
            enableFluencyMonitor: !disableNativeFluency,
            autoInstrumentViewControllers: !disableNativeAutoScenes
        )
        let client = CaliperIOSAgent.install(config: config, options: options)
        client.applyLease(PolicyLease(
            policyID: "pol-flutter-bootstrap",
            ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000),
            leaseTTLMS: 3_600_000,
            maxEvents24h: 2000,
            enabledCollectors: ["startup", "fluency", "resources", "network", "stability", "screen_load", "span"]
        ))
    }

    private func handleEnqueueEvent(args: [String: Any]) {
        guard let client = CaliperIOSAgent.client(),
              let kind = args["kind"] as? String,
              let payloadJSON = args["payloadJson"] as? String,
              let data = payloadJSON.data(using: .utf8) else {
            return
        }
        let rawScene = (args["scene"] as? String) ?? ""
        let scene: String? = rawScene.isEmpty ? nil : rawScene
        let windowID = args["windowId"] as? String
        let rawEventID = (args["eventId"] as? String) ?? ""
        let eventID: String? = rawEventID.isEmpty ? nil : rawEventID
        let bypassArg = (args["bypassSampling"] as? Bool) ?? false
        let bypass = bypassArg || kind == "crash" || kind == "anr" || kind == "abnormal_exit"
        let decoder = JSONDecoder()

        switch kind {
        case "fluency_window":
            if let p = try? decoder.decode(FluencyWindowPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .fluency(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "network_summary":
            if let p = try? decoder.decode(NetworkSummaryPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .networkSummary(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "network_transport":
            if let p = try? decoder.decode(NetworkTransportPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .networkTransport(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "crash", "anr", "abnormal_exit":
            if let p = try? decoder.decode(StabilityPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .stability(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
                Task { _ = try? await client.flush() }
            }
        case "custom_scene":
            if let p = try? decoder.decode(CustomScenePayload.self, from: data) {
                client.enqueue(kind: kind, payload: .customScene(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "resource_window":
            if let p = try? decoder.decode(ResourceWindowPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .resource(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "cpu_profile":
            if let p = try? decoder.decode(CPUProfilePayload.self, from: data) {
                client.enqueue(kind: kind, payload: .cpuProfile(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "heap_snapshot":
            if let p = try? decoder.decode(HeapSnapshotPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .heapSnapshot(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "screen_load":
            if let p = try? decoder.decode(ScreenLoadPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .screenLoad(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        case "span":
            if let p = try? decoder.decode(SpanPayload.self, from: data) {
                client.enqueue(kind: kind, payload: .span(p), scene: scene, windowID: windowID, bypassSampling: bypass, eventID: eventID)
            }
        default:
            break
        }
    }

    /// Records an opt-in Zero-PII masked crash artifact (`layout_snapshot` or wireframe `screenshot`)
    /// into Native `CaliperClient`. Strictly gated by remote policy `diagnostic_artifact` (default OFF).
    private func handleRecordDiagnosticArtifact(args: [String: Any]) {
        guard let client = CaliperIOSAgent.client(),
              client.isCollectorEnabled("diagnostic_artifact") else {
            return
        }
        guard let artifactType = args["artifactType"] as? String, !artifactType.isEmpty,
              let triggerEventId = args["triggerEventId"] as? String, !triggerEventId.isEmpty,
              let contentType = args["contentType"] as? String, !contentType.isEmpty else {
            return
        }
        let triggerKind = (args["triggerKind"] as? String) ?? "crash"
        let data: Data?
        if let typed = args["bytes"] as? FlutterStandardTypedData {
            data = typed.data
        } else {
            data = args["bytes"] as? Data
        }
        guard let bytes = data, !bytes.isEmpty, bytes.count <= Self.maxArtifactBytes else {
            return
        }
        let widthPx = (args["widthPx"] as? NSNumber)?.intValue
        let heightPx = (args["heightPx"] as? NSNumber)?.intValue
        let rawScene = (args["scene"] as? String) ?? ""
        let scene: String? = rawScene.isEmpty ? nil : rawScene

        client.recordMaskedArtifact(
            artifactType: artifactType,
            triggerEventID: triggerEventId,
            triggerKind: triggerKind,
            contentType: contentType,
            data: bytes,
            widthPx: widthPx,
            heightPx: heightPx,
            scene: scene,
            requirePolicyEnabled: true
        )
    }

    private func loadOrCreateInstallIdentity() -> (String, String) {
        let key = "dev.caliper.apm.flutter.install_seed"
        let defaults = UserDefaults.standard
        let seed: String
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            seed = existing
        } else {
            seed = UUID().uuidString.lowercased()
            defaults.set(seed, forKey: key)
        }
        let digest = SHA256.hash(data: Data(seed.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return (seed, hex)
    }

    private func hardwareModelIdentifier() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let mirror = Mirror(reflecting: sysinfo.machine)
        let bytes = mirror.children.compactMap { elem -> UInt8? in
            guard let v = elem.value as? Int8, v != 0 else { return nil }
            return UInt8(v)
        }
        return String(bytes: bytes, encoding: .utf8) ?? "iOS"
    }
}
