import AVFoundation
import Cocoa
import FlutterMacOS

/// The Mac's counterpart of Android's TvPlayerPlatformView: the same calls and states, played by
/// AVPlayer and drawn into a Flutter texture so that the controls can lie on top.
final class TvPlayers {
  private let registrar: FlutterPluginRegistrar
  private var players: [Int64: TvPlayer] = [:]

  init(_ registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    let channel = FlutterMethodChannel(name: "my_tv/player", binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { [self] call, result in
      switch call.method {
      case "create":
        let player = TvPlayer(registrar)
        players[player.id] = player
        result(player.id)
      case "release":
        if let id = call.arguments as? Int64 { players.removeValue(forKey: id)?.dispose() }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

final class TvPlayer: NSObject, FlutterTexture {
  private(set) var id: Int64 = 0
  private let textures: FlutterTextureRegistry
  private var channel: FlutterMethodChannel!
  private let player = AVPlayer()
  private var link: CADisplayLink?
  private var watching: [NSKeyValueObservation] = []
  private var watchingItem: [NSKeyValueObservation] = []
  private var tokens: [NSObjectProtocol] = []
  private var patience: Timer?
  private var awake: NSObjectProtocol?
  private var disposed = false

  private var opened: [String: Any]?
  private var quality = "auto"
  private var error: String?
  private var wantsPlay = false
  private var audio: AVMediaSelectionGroup?
  private var lastSent: NSDictionary?

  // Read by Flutter's drawing thread.
  private let lock = NSLock()
  private var output: AVPlayerItemVideoOutput?
  private var picture: CVPixelBuffer?

  init(_ registrar: FlutterPluginRegistrar) {
    textures = registrar.textures
    super.init()
    id = textures.register(self)
    channel = FlutterMethodChannel(name: "my_tv/player_\(id)", binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call.method, call.arguments as? [String: Any] ?? [:])
      result(nil)
    }
    watching = [player.observe(\.timeControlStatus) { [weak self] _, _ in self?.sendSoon() }]
    link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
    link?.add(to: .main, forMode: .common)
  }

  func dispose() {
    if disposed { return }
    disposed = true
    link?.invalidate()
    close()
    watching = []
    keepAwake(false)
    channel.setMethodCallHandler(nil)
    textures.unregisterTexture(id)
  }

  private func handle(_ method: String, _ arguments: [String: Any]) {
    if disposed { return }
    switch method {
    case "open": open(arguments)
    case "play":
      wantsPlay = true
      player.play()
    case "pause":
      wantsPlay = false
      player.pause()
    case "stop":
      close()
      opened = nil
      error = nil
      wantsPlay = false
    case "retry": retry()
    case "setQuality":
      quality = arguments["quality"] as? String ?? quality
      applyQuality()
    case "selectAudio":
      if let audio, let index = arguments["index"] as? Int, audio.options.indices.contains(index) {
        player.currentItem?.select(audio.options[index], in: audio)
      }
    case "dispose": dispose()
    default: break // the picture's fit is Flutter's work here, and captions aren't drawn yet
    }
    send()
  }

  private func open(_ arguments: [String: Any]) {
    close()
    opened = arguments
    quality = arguments["quality"] as? String ?? quality
    error = nil
    wantsPlay = true

    let licence = arguments["licenseUrl"] as? String ?? ""
    guard let url = URL(string: arguments["url"] as? String ?? "") else {
      return fail("This channel could not be played. Please try again.")
    }
    if !licence.isEmpty { return fail("This channel is copy-protected and only plays in the Android app.") }
    if url.path.lowercased().hasSuffix(".mpd") { return fail("This channel only plays in the Android app.") }

    var headers = arguments["headers"] as? [String: String] ?? [:]
    if !headers.keys.contains(where: { $0.lowercased() == "user-agent" }) { headers["User-Agent"] = "okhttp/4.12.0" }
    let item = AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ])
    item.add(output)
    lock.withLock { self.output = output }

    watchingItem = [
      item.observe(\.status) { [weak self] _, _ in self?.itemChanged() },
      item.observe(\.presentationSize) { [weak self] _, _ in self?.sendSoon() },
    ]
    tokens = [
      NotificationCenter.default.addObserver(
        forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
      ) { [weak self] note in
        self?.fail(Self.readable(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError))
      }
    ]
    patience = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
      self?.fail("This channel isn't answering. Try again, or go to the next one.")
    }
    player.replaceCurrentItem(with: item)
    applyQuality()
    player.play()
    Task { @MainActor [weak self] in
      let group = try? await item.asset.loadMediaSelectionGroup(for: .audible)
      guard let self, self.player.currentItem === item else { return }
      self.audio = group
      self.send()
    }
  }

  private func close() {
    patience?.invalidate()
    patience = nil
    watchingItem = []
    tokens.forEach(NotificationCenter.default.removeObserver)
    tokens = []
    audio = nil
    player.pause()
    player.replaceCurrentItem(with: nil)
    lock.withLock {
      output = nil
      picture = nil
    }
  }

  private func fail(_ message: String) {
    if disposed { return }
    close()
    error = message
    send()
  }

  /// Goes on at the live edge, or starts over when the channel had stopped with an error.
  private func retry() {
    guard error == nil, let item = player.currentItem, item.status == .readyToPlay else {
      if let opened { open(opened) }
      return
    }
    wantsPlay = true
    if let live = item.seekableTimeRanges.last?.timeRangeValue.end, live.isNumeric { player.seek(to: live) }
    player.play()
  }

  private func applyQuality() {
    guard let item = player.currentItem else { return }
    item.preferredMaximumResolution = quality == "medium" ? CGSize(width: 1280, height: 720) : .zero
    item.preferredPeakBitRate = quality == "low" ? 600_000 : 0
  }

  private func itemChanged() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let item = self.player.currentItem else { return }
      switch item.status {
      case .failed: self.fail(Self.readable(item.error as NSError?))
      case .readyToPlay:
        self.patience?.invalidate()
        self.send()
      default: break
      }
    }
  }

  private static func readable(_ error: NSError?) -> String {
    switch error?.code {
    case NSURLErrorNotConnectedToInternet: "There is no internet connection."
    case NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost:
      "This channel isn't answering. Try again, or go to the next one."
    case NSURLErrorNoPermissionsToReadFile, NSURLErrorUserAuthenticationRequired:
      "This channel doesn't allow playing here."
    default: "This channel isn't available right now."
    }
  }

  // MARK: State

  private func sendSoon() {
    DispatchQueue.main.async { [weak self] in self?.send() }
  }

  private func send() {
    if disposed { return }
    let item = player.currentItem
    let status =
      if error != nil { "error" } else if item == nil { "idle" } else if !wantsPlay { "paused" }
      else if player.timeControlStatus == .playing { "playing" } else { "buffering" }
    keepAwake(status == "playing")
    let size = item?.presentationSize ?? .zero
    let chosen = audio.flatMap { item?.currentMediaSelection.selectedMediaOption(in: $0) }
    let state: [String: Any] = [
      "status": status,
      "error": error ?? NSNull(),
      "videoWidth": Int(size.width),
      "videoHeight": Int(size.height),
      "audioTracks": (audio?.options ?? []).enumerated().map {
        ["index": $0.offset, "label": $0.element.displayName, "selected": $0.element == chosen] as [String: Any]
      },
      "hasCaptions": false,
      "captionsOn": false,
    ]
    if lastSent == state as NSDictionary { return }
    lastSent = state as NSDictionary
    channel.invokeMethod("state", arguments: state)
  }

  /// The screen must not go dark while a channel plays.
  private func keepAwake(_ on: Bool) {
    if on, awake == nil {
      awake = ProcessInfo.processInfo.beginActivity(
        options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing a channel")
    } else if !on, let activity = awake {
      ProcessInfo.processInfo.endActivity(activity)
      awake = nil
    }
  }

  // MARK: Picture

  @objc private func tick() {
    let fresh = lock.withLock { () -> Bool in
      guard let output else { return false }
      let time = output.itemTime(forHostTime: CACurrentMediaTime())
      guard output.hasNewPixelBuffer(forItemTime: time),
        let next = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
      else { return false }
      picture = next
      return true
    }
    if fresh { textures.textureFrameAvailable(id) }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.withLock { picture.map { Unmanaged.passRetained($0) } }
  }
}
