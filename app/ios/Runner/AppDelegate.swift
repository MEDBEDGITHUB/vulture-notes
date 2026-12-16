import UIKit
import Flutter
import ImageIO
import Vision

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  private let ocrQueue = DispatchQueue(
    label: "ru.tgrk.vulturenotes.ocr",
    qos: .userInitiated
  )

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
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
