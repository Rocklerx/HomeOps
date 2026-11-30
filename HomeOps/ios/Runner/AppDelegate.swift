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
      result(["health": HKHealthStore.isHealthDataAvailable(), "medications": medications])
    case "authorize":
      authorize(result)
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

  private func authorize(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable(), let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
      reply(result, ["ok": false, "error": "Apple Health is not available on this device."])
      return
    }
    var read: Set<HKObjectType> = [sleepType]
    if #available(iOS 26.0, *) {
      let doseType = HKObjectType.medicationDoseEventType()
      if !doseType.requiresPerObjectAuthorization() { read.insert(doseType) }
    }
    store.requestAuthorization(toShare: nil, read: read) { ok, error in
      if let error = error {
        self.reply(result, ["ok": false, "error": error.localizedDescription])
        return
      }
      if #available(iOS 26.0, *) {
        // Medications are shared one by one: Health asks which ones.
        self.store.requestPerObjectReadAuthorization(for: HKObjectType.userAnnotatedMedicationType(), predicate: nil) { ok2, error2 in
          var answer: [String: Any] = ["ok": ok, "medications": ok2]
          if let error2 = error2 { answer["error"] = error2.localizedDescription }
          self.reply(result, answer)
        }
      } else {
        self.reply(result, ["ok": ok, "medications": false])
      }
    }
  }

  private func sleep(from: Date, to: Date, _ result: @escaping FlutterResult) {
    guard let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
      reply(result, [])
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
