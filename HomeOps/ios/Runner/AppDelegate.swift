import AVFoundation
import AVKit
import Flutter
import HealthKit
import UIKit
import UserNotifications
import flutter_local_notifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 1.8.0 notifications on the iPhone (owner: "i do not receive
    // notifications in the iphone"): shown also while HomeOps is open, and
    // their Done / Snooze / Skip buttons reach HomeOps.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // The plugins in the background engines: a notification button pressed
    // while HomeOps is closed, and the background check.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // The background check (rain, calendar, tasks, home devices): iOS runs
    // it when it decides, at the earliest 20 minutes apart. With the UIScene
    // life cycle the launch handlers must be registered here.
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.registerPeriodicTask(withIdentifier: "homeops.companion.check", earliestBeginInSeconds: NSNumber(value: 20 * 60))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeOpsHealth") {
      HomeOpsHealth.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeOpsRoute") {
      HomeOpsRoute.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeOpsIcon") {
      HomeOpsIcon.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeOpsFiles") {
      HomeOpsFiles.register(with: registrar)
    }
  }
}

/// 1.8.0 music downloads: the downloads folder (and what is in it) stays
/// out of iCloud and computer backups, as Apple asks for files that can be
/// downloaded again. Channel "homeops/files".
final class HomeOpsFiles: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "homeops/files", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HomeOpsFiles(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "excludeFromBackup":
      guard let path = (call.arguments as? [String: Any])?["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "files", message: "No folder given.", details: nil))
        return
      }
      var url = URL(fileURLWithPath: path, isDirectory: true)
      do {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        result(true)
      } catch {
        result(FlutterError(code: "files", message: error.localizedDescription, details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// 1.7.0 app icons (Settings > Display > App icon): the iPhone's alternate
/// icons, the asset catalog's AppIcon-<Name> sets (Classic is AppIcon
/// itself). Channel "homeops/icon"; iOS confirms a change with its own
/// message.
final class HomeOpsIcon: NSObject, FlutterPlugin {
  private static let prefix = "AppIcon-"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "homeops/icon", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HomeOpsIcon(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "current":
      DispatchQueue.main.async {
        guard let name = UIApplication.shared.alternateIconName, name.hasPrefix(HomeOpsIcon.prefix) else {
          result("Classic")
          return
        }
        result(String(name.dropFirst(HomeOpsIcon.prefix.count)))
      }
    case "set":
      let icon = (call.arguments as? [String: Any])?["name"] as? String ?? "Classic"
      DispatchQueue.main.async {
        guard UIApplication.shared.supportsAlternateIcons else {
          result(FlutterError(code: "icon", message: "This iPhone does not allow other app icons.", details: nil))
          return
        }
        let target: String? = icon == "Classic" ? nil : HomeOpsIcon.prefix + icon
        if UIApplication.shared.alternateIconName == target {
          result(true)
          return
        }
        UIApplication.shared.setAlternateIconName(target) { error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "icon", message: error.localizedDescription, details: nil))
            } else {
              result(true)
            }
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// 1.7.0 music: the speaker button opens the system's own AirPlay and
/// Bluetooth picker, as other music apps do (owner: "route it just like the
/// native player do"). Channel "homeops/route".
final class HomeOpsRoute: NSObject, FlutterPlugin {
  private var picker: AVRoutePickerView?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "homeops/route", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(HomeOpsRoute(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "show":
      DispatchQueue.main.async { result(self.show()) }
    case "current":
      result(current())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// AVRoutePickerView has no call that opens it, so its own button is
  /// pressed. The view sits almost invisible near the bottom of the window
  /// (where HomeOps' speaker button is; an iPad shows the picker beside it)
  /// and lets every touch through.
  private func show() -> Bool {
    guard let window = keyWindow() else { return false }
    let view = picker ?? AVRoutePickerView()
    view.frame = CGRect(x: window.bounds.midX - 22, y: window.bounds.maxY - 140, width: 44, height: 44)
    view.alpha = 0.02
    view.isUserInteractionEnabled = false
    if view.superview !== window { window.addSubview(view) }
    picker = view
    guard let button = findButton(view) else { return false }
    button.sendActions(for: .touchUpInside)
    return true
  }

  private func keyWindow() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }

  private func findButton(_ v: UIView) -> UIButton? {
    for s in v.subviews {
      if let b = s as? UIButton { return b }
      if let b = findButton(s) { return b }
    }
    return nil
  }

  /// Where the sound plays now (AirPlay, Bluetooth, headphones), or nil for
  /// the iPhone's own speaker.
  private func current() -> String? {
    guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return nil }
    switch out.portType {
    case .builtInSpeaker, .builtInReceiver:
      return nil
    default:
      return out.portName.isEmpty ? nil : out.portName
    }
  }
}

/// Apple Health for HomeOps (1.5.0, experimental): reads sleep and the
/// doses logged in the Health app's Medications. Read only: HomeOps never
/// writes to Apple Health. Channel "homeops/health".
///
/// 1.5.1 (HomeOps closed on "Connect" on the owner's iPhone): sleep and
/// medications are asked for in two separate steps, each started on the
/// main thread; the medication dose type is never put into the normal
/// permission request (it is shared through the medications, one by one).
/// 1.6.0: whether this copy has the Health permission is read in Dart (from
/// its signature and profile) and shown; HealthKit is asked either way and
/// answers itself.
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

  /// Step 1: the sleep permission (the usual Health sheet).
  ///
  /// 1.6.0: asked also when the profile does not list Apple Health. Without
  /// the permission HealthKit answers with an error ("Missing
  /// com.apple.developer.healthkit entitlement"), it does not crash; the
  /// owner then sees Apple Health's own answer. (1.5.1 never asked, and told
  /// him to install the file he had installed.)
  private func authorizeSleep(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable(), let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) else {
      reply(result, ["ok": false, "error": "Apple Health is not available on this device."])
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
