// The original of this file is tool/ios/AppDelegate.swift; tool/patch_platforms.py copies it to ios/Runner.
import CoreLocation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let presenter = NotificationPresenter()
  private let tracking = TrackingHost()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = presenter
    let ok = super.application(application, didFinishLaunchingWithOptions: launchOptions)
    // After the app was closed, iOS may have opened it in the background for a location event:
    // no screen is ever created then, so tracking has to continue from here.
    tracking.resumeIfWanted()
    return ok
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    tracking.attachUI(engineBridge.applicationRegistrar.messenger())
  }

  override func applicationWillTerminate(_ application: UIApplication) {
    tracking.armWakeRegion()
    super.applicationWillTerminate(application)
  }
}

/// Show notifications (the horn) while the app is on screen too; iOS swallows them by default.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }
}

/// Runs tracking in a second, headless Flutter engine independent of the screen
/// (the counterpart of the background service on Android), and makes iOS wake the app again
/// even if the user swipes it away:
///  - significant location change monitoring (about every 500 m),
///  - leaving a 200 m region around the last position.
/// Both need the "Always" location permission.
final class TrackingHost: NSObject, CLLocationManagerDelegate {
  private static let wantedKey = "flutter.takip_acik"  // written by Settings.setTrackingWanted

  private let wake = CLLocationManager()
  private var engine: FlutterEngine?
  private var engineChannel: FlutterMethodChannel?
  private var uiChannel: FlutterMethodChannel?
  private var lastStatus: Any?

  override init() {
    super.init()
    wake.delegate = self
    NotificationCenter.default.addObserver(
      self, selector: #selector(armWakeRegion),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
  }

  private var wanted: Bool { UserDefaults.standard.bool(forKey: Self.wantedKey) }

  private var authorized: Bool {
    wake.authorizationStatus == .authorizedAlways || wake.authorizationStatus == .authorizedWhenInUse
  }

  func attachUI(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "kantar/ekran", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "basla":
        self.start()
        result(nil)
        self.uiChannel?.invokeMethod("durum", arguments: self.lastStatus)
      case "dur":
        self.stop()
        result(nil)
      case "herZamanIste":
        self.wake.requestAlwaysAuthorization()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    uiChannel = ch
  }

  func resumeIfWanted() {
    if wanted && authorized { start() }
  }

  private func start() {
    wake.startMonitoringSignificantLocationChanges()
    guard engine == nil else { return }

    // If woken in the background, avoid being suspended until the Dart side starts listening.
    var task = UIBackgroundTaskIdentifier.invalid
    let endTask = {
      if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
      task = .invalid
    }
    task = UIApplication.shared.beginBackgroundTask(expirationHandler: endTask)
    DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: endTask)

    let e = FlutterEngine(name: "kantar_takip", project: nil, allowHeadlessExecution: true)
    guard
      e.run(
        withEntrypoint: "iosTakipMain",
        libraryURI: "package:kantar_uyari/services/background.dart")
    else { return NSLog("kantar: takip motoru başlatılamadı") }
    GeneratedPluginRegistrant.register(with: e)
    let ch = FlutterMethodChannel(name: "kantar/takip", binaryMessenger: e.binaryMessenger)
    ch.setMethodCallHandler { [weak self] call, result in
      if call.method == "durum" {
        self?.lastStatus = call.arguments
        self?.uiChannel?.invokeMethod("durum", arguments: call.arguments)
      }
      result(nil)
    }
    engine = e
    engineChannel = ch
  }

  private func stop() {
    wake.stopMonitoringSignificantLocationChanges()
    wake.monitoredRegions.forEach { wake.stopMonitoring(for: $0) }
    guard let e = engine, let ch = engineChannel else { return }
    engine = nil
    engineChannel = nil
    lastStatus = nil
    ch.invokeMethod("dur", arguments: nil) { _ in e.destroyContext() }
  }

  /// Sets a "wake on exit" region around the last position. The same id replaces the previous one.
  @objc func armWakeRegion() {
    guard wanted, authorized, let here = wake.location?.coordinate else { return }
    let region = CLCircularRegion(center: here, radius: 200, identifier: "kantar_uyandir")
    region.notifyOnEntry = false
    region.notifyOnExit = true
    wake.startMonitoring(for: region)
  }

  // MARK: CLLocationManagerDelegate

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    resumeIfWanted()
    armWakeRegion()
  }

  func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
    resumeIfWanted()
    armWakeRegion()
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    // If "Always" is granted later, set up the wake-up monitoring again with the new permission.
    if engine != nil { wake.startMonitoringSignificantLocationChanges() }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    NSLog("kantar: konum hatası %@", error.localizedDescription)
  }
}
