import AVFoundation

#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Decodes audio files with the codecs of the system.
public class FlutterTinyasrPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(name: "flutter_tinyasr", binaryMessenger: messenger)
    registrar.addMethodCallDelegate(FlutterTinyasrPlugin(), channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: String] ?? [:]
    switch call.method {
    case "decode":
      guard let input = arguments["input"], let output = arguments["output"] else {
        return result(FlutterMethodNotImplemented)
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let answer: Any
        do {
          answer = try Self.decode(URL(fileURLWithPath: input), to: URL(fileURLWithPath: output))
        } catch {
          answer = FlutterError(
            code: "decode", message: "This file could not be decoded: \(error.localizedDescription)", details: nil)
        }
        DispatchQueue.main.async { result(answer) }
      }
    case "excludeFromBackup":
      guard let path = arguments["path"] else { return result(FlutterMethodNotImplemented) }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(nil)
      } catch {
        result(FlutterError(code: "backup", message: error.localizedDescription, details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private struct DecodeError: LocalizedError {
    let errorDescription: String?
  }

  /// Writes the first audio track to a file as 16-bit PCM. The system mixes and resamples it on the way.
  private static func decode(_ input: URL, to output: URL) throws -> [String: Int] {
    let asset = AVURLAsset(url: input)
    guard let track = asset.tracks(withMediaType: .audio).first else {
      throw DecodeError(errorDescription: "it has no audio track that this system can read")
    }
    let reader = try AVAssetReader(asset: asset)
    let samples = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 16000,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ])
    samples.alwaysCopiesSampleData = false
    reader.add(samples)
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let file = try FileHandle(forWritingTo: output)
    defer { try? file.close() }
    guard reader.startReading() else {
      throw reader.error ?? DecodeError(errorDescription: "it could not be read")
    }
    while let buffer = samples.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      try file.write(contentsOf: block.dataBytes())
    }
    if reader.status == .failed {
      throw reader.error ?? DecodeError(errorDescription: "reading stopped early")
    }
    return ["sampleRate": 16000, "channels": 1]
  }
}
