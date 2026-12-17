import UIKit
import Flutter
import AVFoundation
import ImageIO
import Speech
import Vision

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  private let ocrQueue = DispatchQueue(
    label: "ru.tgrk.vulturenotes.ocr",
    qos: .userInitiated
  )
  private var audioRecorder: AVAudioRecorder?
  private var audioPlayer: AVAudioPlayer?
  private var recordingFilePath: String?
  private var activeRecognitionTask: SFSpeechRecognitionTask?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let ocrChannel = FlutterMethodChannel(
        name: "ru.tgrk.vulturenotes/ocr",
        binaryMessenger: controller.binaryMessenger
      )
      ocrChannel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "recognizeText" else {
          result(FlutterMethodNotImplemented)
          return
        }

        let imageData: Data?
        if let typed = call.arguments as? FlutterStandardTypedData {
          imageData = typed.data
        } else if let args = call.arguments as? [String: Any],
                  let typed = args["bytes"] as? FlutterStandardTypedData {
          imageData = typed.data
        } else {
          imageData = nil
        }

        guard let data = imageData, !data.isEmpty else {
          result(nil)
          return
        }

        self?.recognizeText(from: data, completion: result)
      }

      let wakelockChannel = FlutterMethodChannel(
        name: "ru.tgrk.vulturenotes/wakelock",
        binaryMessenger: controller.binaryMessenger
      )
      wakelockChannel.setMethodCallHandler { call, result in
        guard call.method == "setEnabled" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let enabled: Bool
        if let flag = call.arguments as? Bool {
          enabled = flag
        } else if let args = call.arguments as? [String: Any],
                  let flag = args["enabled"] as? Bool {
          enabled = flag
        } else {
          enabled = false
        }
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = enabled
          result(true)
        }
      }

      let audioChannel = FlutterMethodChannel(
        name: "ru.tgrk.vulturenotes/audio",
        binaryMessenger: controller.binaryMessenger
      )
      audioChannel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(
            FlutterError(
              code: "UNAVAILABLE",
              message: "AppDelegate deallocated",
              details: nil
            )
          )
          return
        }
        self.handleAudioMethodCall(call, result: result)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func handleAudioMethodCall(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "startRecording":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(
          FlutterError(
            code: "INVALID_ARGS",
            message: "Recording path is required",
            details: nil
          )
        )
        return
      }
      startAudioRecording(to: path, result: result)

    case "pauseRecording":
      audioRecorder?.pause()
      result(true)

    case "resumeRecording":
      audioRecorder?.record()
      result(true)

    case "stopRecording":
      let durationMs = Int((audioRecorder?.currentTime ?? 0) * 1000)
      let path = recordingFilePath ?? audioRecorder?.url.path ?? ""
      audioRecorder?.stop()
      audioRecorder = nil
      recordingFilePath = nil
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: .notifyOthersOnDeactivation
      )
      result(["path": path, "durationMs": max(0, durationMs)])

    case "playAudio":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(
          FlutterError(
            code: "INVALID_ARGS",
            message: "Audio file path is required",
            details: nil
          )
        )
        return
      }
      let positionMs = (args?["positionMs"] as? NSNumber)?.intValue ?? 0
      let rate = (args?["rate"] as? NSNumber)?.doubleValue ?? 1.0
      playAudioFile(path: path, positionMs: positionMs, rate: rate, result: result)

    case "pauseAudio":
      audioPlayer?.pause()
      result(true)

    case "resumeAudio":
      audioPlayer?.play()
      result(true)

    case "stopAudio":
      audioPlayer?.stop()
      audioPlayer = nil
      result(true)

    case "seekAudio":
      let positionMs = (args?["positionMs"] as? NSNumber)?.intValue ?? 0
      if let player = audioPlayer {
        let targetSec = max(0.0, Double(positionMs) / 1000.0)
        player.currentTime = min(targetSec, max(0.0, player.duration))
      }
      result(true)

    case "setPlaybackRate":
      let rate = (args?["rate"] as? NSNumber)?.doubleValue ?? 1.0
      if let player = audioPlayer {
        let clamped = Float(max(0.5, min(2.0, rate)))
        player.enableRate = true
        player.rate = clamped
      }
      result(true)

    case "getPositionMs":
      if let player = audioPlayer {
        result([
          "positionMs": max(0, Int(player.currentTime * 1000)),
          "durationMs": max(0, Int(player.duration * 1000)),
          "isPlaying": player.isPlaying,
        ])
      } else if let recorder = audioRecorder {
        result([
          "positionMs": max(0, Int(recorder.currentTime * 1000)),
          "durationMs": 0,
          "isPlaying": false,
        ])
      } else {
        result([
          "positionMs": 0,
          "durationMs": 0,
          "isPlaying": false,
        ])
      }

    case "transcribeAudio":
      guard let path = args?["path"] as? String, !path.isEmpty else {
        result(["supported": false, "reason": "invalid_path"])
        return
      }
      let locale = (args?["locale"] as? String) ?? "ru-RU"
      transcribeAudioFile(path: path, localeIdentifier: locale, result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func requestMicPermission(completion: @escaping (Bool) -> Void) {
    if #available(iOS 17.0, *) {
      AVAudioApplication.requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    } else {
      AVAudioSession.sharedInstance().requestRecordPermission { granted in
        DispatchQueue.main.async {
          completion(granted)
        }
      }
    }
  }

  private func startAudioRecording(
    to path: String,
    result: @escaping FlutterResult
  ) {
    requestMicPermission { [weak self] granted in
      guard let self = self else { return }
      guard granted else {
        result(
          FlutterError(
            code: "PERMISSION_DENIED",
            message: "Microphone permission denied",
            details: nil
          )
        )
        return
      }

      do {
        self.audioPlayer?.stop()
        self.audioPlayer = nil
        self.audioRecorder?.stop()
        self.audioRecorder = nil

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
          .playAndRecord,
          mode: .default,
          options: [.defaultToSpeaker, .allowBluetoothA2DP]
        )
        try session.setActive(true)

        let url = URL(fileURLWithPath: path)
        let settings: [String: Any] = [
          AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
          AVSampleRateKey: 44100.0,
          AVNumberOfChannelsKey: 1,
          AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.prepareToRecord()
        guard recorder.record() else {
          result(
            FlutterError(
              code: "RECORD_START_FAILED",
              message: "AVAudioRecorder failed to start",
              details: nil
            )
          )
          return
        }
        self.audioRecorder = recorder
        self.recordingFilePath = path
        result(true)
      } catch {
        result(
          FlutterError(
            code: "RECORD_ERROR",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }

  private func playAudioFile(
    path: String,
    positionMs: Int,
    rate: Double,
    result: @escaping FlutterResult
  ) {
    do {
      audioPlayer?.stop()
      audioPlayer = nil

      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .spokenAudio, options: [])
      try session.setActive(true)

      let url = URL(fileURLWithPath: path)
      let player = try AVAudioPlayer(contentsOf: url)
      player.enableRate = true
      player.prepareToPlay()
      let clampedRate = Float(max(0.5, min(2.0, rate)))
      player.rate = clampedRate
      let targetSec = max(0.0, Double(positionMs) / 1000.0)
      player.currentTime = min(targetSec, max(0.0, player.duration))
      player.play()
      audioPlayer = player
      result(["durationMs": max(0, Int(player.duration * 1000))])
    } catch {
      result(
        FlutterError(
          code: "PLAYBACK_ERROR",
          message: error.localizedDescription,
          details: nil
        )
      )
    }
  }

  private func transcribeAudioFile(
    path: String,
    localeIdentifier: String,
    result: @escaping FlutterResult
  ) {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else {
      result(["supported": false, "reason": "file_not_found"])
      return
    }

    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      DispatchQueue.main.async {
        guard let self = self else { return }
        guard status == .authorized else {
          result(["supported": false, "reason": "speech_permission_denied"])
          return
        }

        let primaryRecognizer = SFSpeechRecognizer(
          locale: Locale(identifier: localeIdentifier)
        )
        let fallbackRecognizer = SFSpeechRecognizer(
          locale: Locale(identifier: "en-US")
        )
        guard let recognizer = primaryRecognizer ?? fallbackRecognizer,
              recognizer.isAvailable else {
          result(["supported": false, "reason": "speech_recognizer_unavailable"])
          return
        }

        self.activeRecognitionTask?.cancel()
        self.activeRecognitionTask = nil

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false

        var didReply = false
        self.activeRecognitionTask = recognizer.recognitionTask(with: request) {
          [weak self] recognitionResult, error in
          DispatchQueue.main.async {
            if didReply { return }
            if let error = error {
              didReply = true
              self?.activeRecognitionTask = nil
              result([
                "supported": false,
                "reason": error.localizedDescription,
              ])
              return
            }
            guard let recognitionResult = recognitionResult,
                  recognitionResult.isFinal else {
              return
            }
            didReply = true
            self?.activeRecognitionTask = nil
            let grouped = Self.groupTranscriptionSegments(
              recognitionResult.bestTranscription
            )
            if grouped.isEmpty {
              result(["supported": false, "reason": "empty_transcript"])
            } else {
              result(["supported": true, "segments": grouped])
            }
          }
        }
      }
    }
  }

  private static func groupTranscriptionSegments(
    _ transcription: SFTranscription
  ) -> [[String: Any]] {
    let rawSegments = transcription.segments
    if rawSegments.isEmpty {
      let trimmed = transcription.formattedString.trimmingCharacters(
        in: .whitespacesAndNewlines
      )
      guard !trimmed.isEmpty else { return [] }
      return [["startMs": 0, "endMs": 0, "text": trimmed]]
    }

    var grouped: [[String: Any]] = []
    var currentWords: [String] = []
    var currentStartSec: TimeInterval = rawSegments[0].timestamp
    var currentEndSec: TimeInterval =
      rawSegments[0].timestamp + rawSegments[0].duration

    func flushGroup() {
      let text = currentWords.joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty {
        grouped.append([
          "startMs": max(0, Int(currentStartSec * 1000)),
          "endMs": max(0, Int(currentEndSec * 1000)),
          "text": text,
        ])
      }
      currentWords.removeAll(keepingCapacity: true)
    }

    for seg in rawSegments {
      let word = seg.substring.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !word.isEmpty else { continue }
      let pauseGap = seg.timestamp - currentEndSec
      if !currentWords.isEmpty && (pauseGap > 1.2 || currentWords.count >= 14) {
        flushGroup()
        currentStartSec = seg.timestamp
      } else if currentWords.isEmpty {
        currentStartSec = seg.timestamp
      }
      currentWords.append(word)
      currentEndSec = max(currentEndSec, seg.timestamp + seg.duration)
    }
    flushGroup()
    return grouped
  }

  private func recognizeText(from data: Data, completion: @escaping FlutterResult) {
    ocrQueue.async {
      guard let image = UIImage(data: data), let cgImage = image.cgImage else {
        DispatchQueue.main.async {
          completion(nil)
        }
        return
      }

      let request = VNRecognizeTextRequest()
      request.recognitionLanguages = ["ru-RU", "en-US"]
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true

      let orientation = Self.cgImageOrientation(from: image.imageOrientation)
      let handler = VNImageRequestHandler(
        cgImage: cgImage,
        orientation: orientation,
        options: [:]
      )

      do {
        try handler.perform([request])
        let observations = request.results ?? []
        let lines = observations.compactMap { observation -> String? in
          let candidate = observation.topCandidates(1).first?.string
            .trimmingCharacters(in: .whitespacesAndNewlines)
          return (candidate?.isEmpty == false) ? candidate : nil
        }
        let joined = lines.joined(separator: "\n")
        DispatchQueue.main.async {
          completion(joined.isEmpty ? nil : joined)
        }
      } catch {
        DispatchQueue.main.async {
          completion(nil)
        }
      }
    }
  }

  private static func cgImageOrientation(
    from uiOrientation: UIImage.Orientation
  ) -> CGImagePropertyOrientation {
    switch uiOrientation {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }
}
