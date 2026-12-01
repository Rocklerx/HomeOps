import Flutter
import HealthKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeOpsHealth") {
      HomeOpsHealth.register(with: registrar)
    }
  }
}

/// Apple Health for HomeOps (1.5.0, experimental): reads sleep and the
/// doses logged in the Health app's Medications. Read only: HomeOps never
/// writes to Apple Health. Channel "homeops/health".
///
/// 1.5.1 (HomeOps closed on "Connect" on the owner's iPhone): HealthKit is
/// only called when the installed copy has the Health permission in its
/// provisioning profile; sleep and medications are asked for in two
/// separate steps, each started on the main thread; the medication dose
/// type is never put into the normal permission request (it is shared
/// through the medications, one by one).
final class HomeOpsHealth: NSObject, FlutterPlugin {
  private let store = HKHealthStore()

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "homeops/health", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HomeOpsHealth(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "available":
      var medications = false
      if #available(iOS 26.0, *) { medications = true }
      result(["health": HKHealthStore.isHealthDataAvailable(), "medications": medications, "entitled": healthEntitlement()])
    case "authorize":
      authorizeSleep(result)
    case "authorizeMedications":
      if #available(iOS 26.0, *) {
        authorizeMedications(result)
      } else {
        result(["ok": false, "error": "Medications in Apple Health need iOS 26."])
      }
    case "sleep":
      sleep(from: date(args["from"]), to: date(args["to"]), result)
    case "doses":
      if #available(iOS 26.0, *) {
        doses(from: date(args["from"]), to: date(args["to"]), result)
      } else {
        result([])
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func date(_ v: Any?) -> Date {
    Date(timeIntervalSince1970: ((v as? NSNumber)?.doubleValue ?? 0) / 1000)
  }

  private func ms(_ d: Date) -> Int64 {
    Int64(d.timeIntervalSince1970 * 1000)
  }

  private func reply(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async { result(value) }
  }

  /// Whether this installed copy may use HealthKit: "yes" / "no" from the
  /// provisioning profile that the installing tool (Sideloadly, Xcode)
  /// embedded, "unknown" without one. Read only, nothing is changed.
  private func healthEntitlement() -> String {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let text = String(data: data, encoding: .isoLatin1),
          let start = text.range(of: "<?xml"),
          let end = text.range(of: "</plist>", options: [], range: start.upperBound..<text.endIndex),
          let xml = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
          let plist = (try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil)) as? [String: Any],
          let entitlements = plist["Entitlements"] as? [String: Any]
    else { return "unknown" }
    return (entitlements["com.apple.developer.healthkit"] as? Bool) == true ? "yes" : "no"
  }

  private static let noEntitlement = "entitlement: this copy of HomeOps was installed without the Apple Health permission (com.apple.developer.healthkit)."

  /// Step 1: the sleep permission (the usual Health sheet).
  private func authorizeSleep(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable(), let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
      reply(result, ["ok": false, "error": "Apple Health is not available on this device."])
      return
    }
    if healthEntitlement() == "no" {
      reply(result, ["ok": false, "error": HomeOpsHealth.noEntitlement])
      return
    }
    let read: Set<HKObjectType> = [sleepType]
    DispatchQueue.main.async {
      self.store.requestAuthorization(toShare: nil, read: read) { ok, error in
        if let error = error {
          self.reply(result, ["ok": false, "error": error.localizedDescription])
          return
        }
        self.reply(result, ["ok": ok])
      }
    }
  }

  /// Step 2 (iOS 26): which medications HomeOps may read (Health asks one
  /// by one; their dose events come with them).
  @available(iOS 26.0, *)
  private func authorizeMedications(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      reply(result, ["ok": false, "error": "Apple Health is not available on this device."])
      return
    }
    if healthEntitlement() == "no" {
      reply(result, ["ok": false, "error": HomeOpsHealth.noEntitlement])
      return
    }
    DispatchQueue.main.async {
      self.store.requestPerObjectReadAuthorization(for: HKObjectType.userAnnotatedMedicationType(), predicate: nil) { ok, error in
        var answer: [String: Any] = ["ok": ok]
        if let error = error { answer["error"] = error.localizedDescription }
        self.reply(result, answer)
      }
    }
  }

  private func sleep(from: Date, to: Date, _ result: @escaping FlutterResult) {
    guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
      reply(result, [])
      return
    }
    if healthEntitlement() == "no" {
      reply(result, FlutterError(code: "health", message: HomeOpsHealth.noEntitlement, details: nil))
      return
    }
    let predicate = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
    let sort = [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
    let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: sort) { _, samples, error in
      if let error = error {
        self.reply(result, FlutterError(code: "health", message: error.localizedDescription, details: nil))
        return
      }
      var out: [[String: Any]] = []
      for case let s as HKCategorySample in samples ?? [] {
        out.append(["start": self.ms(s.startDate), "end": self.ms(s.endDate), "value": s.value, "source": s.sourceRevision.source.name])
      }
      self.reply(result, out)
    }
    store.execute(query)
  }

  @available(iOS 26.0, *)
  private func doses(from: Date, to: Date, _ result: @escaping FlutterResult) {
    if healthEntitlement() == "no" {
      reply(result, FlutterError(code: "health", message: HomeOpsHealth.noEntitlement, details: nil))
      return
    }
    Task {
      do {
        let medications = try await HKUserAnnotatedMedicationQueryDescriptor(predicate: nil, limit: nil).result(for: store)
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        let events: [HKMedicationDoseEvent] = try await withCheckedThrowingContinuation { cont in
          let query = HKSampleQuery(
            sampleType: HKObjectType.medicationDoseEventType(),
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
          ) { _, samples, error in
            if let error = error {
              cont.resume(throwing: error)
            } else {
              var list: [HKMedicationDoseEvent] = []
              for case let e as HKMedicationDoseEvent in samples ?? [] { list.append(e) }
              cont.resume(returning: list)
            }
          }
          self.store.execute(query)
        }
        var out: [[String: Any]] = []
        for e in events {
          var d: [String: Any] = ["start": ms(e.startDate), "status": status(e.logStatus)]
          if let m = medications.first(where: { $0.medication.identifier == e.medicationConceptIdentifier }) {
            d["name"] = m.medication.displayText
            if let nick = m.nickname { d["nickname"] = nick }
          }
          if let s = e.scheduledDate { d["scheduled"] = ms(s) }
          out.append(d)
        }
        reply(result, out)
      } catch {
        reply(result, FlutterError(code: "health", message: error.localizedDescription, details: nil))
      }
    }
  }

  @available(iOS 26.0, *)
  private func status(_ s: HKMedicationDoseEvent.LogStatus) -> String {
    switch s {
    case .taken: return "taken"
    case .skipped: return "skipped"
    case .snoozed: return "snoozed"
    case .notLogged: return "notLogged"
    case .notInteracted: return "notInteracted"
    case .notificationNotSent: return "notificationNotSent"
    @unknown default: return "other"
    }
  }
}
