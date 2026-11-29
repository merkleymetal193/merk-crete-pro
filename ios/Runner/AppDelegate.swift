import Flutter
import UIKit
import PDFKit
import AVFoundation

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
    let channel = FlutterMethodChannel(
      name: "merk.field/pdf",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      MerkPdfRaster.handle(call, result: result)
    }
    let audio = FlutterMethodChannel(
      name: "merk.field/audio",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    MerkAudio.channel = audio
    audio.setMethodCallHandler { call, result in
      MerkAudio.handle(call, result: result)
    }
  }
}

private enum MerkPdfRaster {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "raster" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
          let data = args["bytes"] as? FlutterStandardTypedData else {
      result(FlutterError(code: "bad_args", message: "missing bytes", details: nil))
      return
    }
    let maxPages = (args["maxPages"] as? Int) ?? 3
    guard let doc = PDFDocument(data: data.data) else {
      result(FlutterError(code: "bad_pdf", message: "Could not open PDF", details: nil))
      return
    }
    var pages: [FlutterStandardTypedData] = []
    let count = min(doc.pageCount, maxPages)
    for i in 0..<count {
      guard let page = doc.page(at: i) else { continue }
      let rect = page.bounds(for: .mediaBox)
      let scale: CGFloat = 2
      let size = CGSize(width: max(1, rect.width * scale), height: max(1, rect.height * scale))
      let renderer = UIGraphicsImageRenderer(size: size)
      let image = renderer.image { ctx in
        UIColor.white.setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.cgContext.translateBy(x: 0, y: size.height)
        ctx.cgContext.scaleBy(x: scale, y: -scale)
        page.draw(with: .mediaBox, to: ctx.cgContext)
      }
      if let jpeg = image.jpegData(compressionQuality: 0.75) {
        pages.append(FlutterStandardTypedData(bytes: jpeg))
      }
    }
    result(pages)
  }
}

/// The one owner of the audio session (Dart side: lib/voice/audio_owner.dart).
/// Same category and options speech_to_text uses, so its own setCategory call
/// is a no-op and the route does not switch when the mic starts.
///
/// Route held for the whole temps tab, best first:
///   1. Wired headset mic (3.5 mm through Apple's adapter, or Lightning)
///   2. USB-C headset
///   3. Bluetooth headset (HFP): AirPods (one or both), Shokz, Poly, etc.
///   4. Nothing connected: phone speaker + phone mic (.defaultToSpeaker)
/// A headset plugged in or connected mid-tab is picked up (route-change
/// observer) and Dart is told so the route line updates.
private enum MerkAudio {
  static var channel: FlutterMethodChannel?
  static var beepPlayer: AVAudioPlayer?
  static var beepDelegate: BeepDelegate?
  static var isOpen = false
  static var observer: NSObjectProtocol?
  static let options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP, .mixWithOthers]

  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "open":
      isOpen = true
      watchRoute()
      setUp(waitForHeadset: true, result: result)
    case "reassert":
      setUp(waitForHeadset: false, result: result)
    case "beep":
      beep(result: result)
    case "close":
      isOpen = false
      if let o = observer {
        NotificationCenter.default.removeObserver(o)
        observer = nil
      }
      let s = AVAudioSession.sharedInstance()
      try? s.setPreferredInput(nil)
      try? s.setActive(false, options: .notifyOthersOnDeactivation)
      result(routeInfo())
    case "route":
      result(routeInfo())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Best headset mic that is plugged in or connected right now.
  static func headsetInput() -> AVAudioSessionPortDescription? {
    let inputs = AVAudioSession.sharedInstance().availableInputs ?? []
    for type in [AVAudioSession.Port.headsetMic, .usbAudio, .bluetoothHFP] {
      if let p = inputs.first(where: { $0.portType == type }) { return p }
    }
    return nil
  }

  static func kind(_ port: AVAudioSession.Port?) -> String {
    guard let p = port else { return "none" }
    switch p {
    case .bluetoothHFP: return "bluetooth"
    case .headphones, .headsetMic: return "wired"
    case .usbAudio: return "usb"
    case .builtInSpeaker: return "speaker"
    case .builtInReceiver: return "earpiece"
    case .bluetoothA2DP, .bluetoothLE: return "a2dp"
    default: return p.rawValue
    }
  }

  /// True when the prompt, beep and mic are all on the headset.
  static func onHeadset() -> Bool {
    let r = AVAudioSession.sharedInstance().currentRoute
    let outPorts: [AVAudioSession.Port] = [.bluetoothHFP, .headphones, .usbAudio]
    let inPorts: [AVAudioSession.Port] = [.bluetoothHFP, .headsetMic, .usbAudio]
    let outOK = r.outputs.contains { outPorts.contains($0.portType) }
    let inOK = r.inputs.contains { inPorts.contains($0.portType) }
    return outOK && inOK
  }

  static func watchRoute() {
    if observer != nil { return }
    observer = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { note in
      guard isOpen else { return }
      let raw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ?? 0
      let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
      if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable {
        // Headset plugged in / connected / taken out: pick the best again.
        let s = AVAudioSession.sharedInstance()
        try? s.setPreferredInput(headsetInput())
      }
      channel?.invokeMethod("routeChanged", arguments: routeInfo())
    }
  }

  static func setUp(waitForHeadset: Bool, result: @escaping FlutterResult) {
    let s = AVAudioSession.sharedInstance()
    do {
      if s.category != .playAndRecord || s.mode != .default || s.categoryOptions != options {
        try s.setCategory(.playAndRecord, mode: .default, options: options)
      }
      try s.setActive(true)
      let best = headsetInput()
      if s.preferredInput?.uid != best?.uid {
        try? s.setPreferredInput(best)
      }
    } catch {
      result(routeInfo(error: error.localizedDescription))
      return
    }
    // Wait for the headset link before the prompt plays (max 2 s), so the
    // prompt and beep are not sent to the phone speaker. Wired is instant;
    // Bluetooth needs its call-audio link up the first time.
    if !waitForHeadset || headsetInput() == nil || onHeadset() {
      result(routeInfo())
      return
    }
    let start = Date()
    func poll() {
      if onHeadset() || Date().timeIntervalSince(start) > 2.0 {
        result(routeInfo())
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll() }
    }
    poll()
  }

  static func beep(result: @escaping FlutterResult) {
    let key = FlutterDartProject.lookupKey(forAsset: "assets/sounds/beep.wav")
    var url: URL? = nil
    if let path = Bundle.main.path(forResource: key, ofType: nil) {
      url = URL(fileURLWithPath: path)
    } else {
      url = Bundle.main.url(forResource: "beep", withExtension: "caf")
    }
    guard let u = url, let p = try? AVAudioPlayer(contentsOf: u) else {
      result(false)
      return
    }
    let d = BeepDelegate { result(true) }
    p.delegate = d
    beepPlayer = p
    beepDelegate = d
    p.prepareToPlay()
    if !p.play() {
      result(false)
      return
    }
    // Safety net if the finish callback never comes.
    DispatchQueue.main.asyncAfter(deadline: .now() + p.duration + 0.6) { d.finish() }
  }

  static func routeInfo(error: String? = nil) -> [String: Any] {
    let s = AVAudioSession.sharedInstance()
    let out = s.currentRoute.outputs.first
    let inp = s.currentRoute.inputs.first
    var info: [String: Any] = [
      "output": out?.portType.rawValue ?? "",
      "name": out?.portName ?? "",
      "kind": kind(out?.portType),
      "input": inp?.portName ?? "",
      "inputKind": kind(inp?.portType),
      "headset": onHeadset(),
      "hfp": out?.portType == .bluetoothHFP,
      "headsetAvailable": headsetInput() != nil,
      "category": s.category.rawValue,
      "mode": s.mode.rawValue,
    ]
    if let e = error { info["error"] = e }
    return info
  }
}

private final class BeepDelegate: NSObject, AVAudioPlayerDelegate {
  private var done: (() -> Void)?
  init(_ done: @escaping () -> Void) { self.done = done }
  func finish() {
    let d = done
    done = nil
    d?()
  }
  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { finish() }
}
