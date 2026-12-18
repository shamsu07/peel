import AVFoundation
import Flutter

/// Turns part of an audio file, or a video's sound track, into the Opus
/// packets of a WhatsApp sticker sound: mono, 48 kHz, about 32 kbps, at most
/// 9.9 seconds. Dart wraps the packets in an Ogg file
/// (lib/sticker_engine/sticker_sound.dart).
enum StickerSoundEncoder {
  static let sampleRate = 48000.0
  static let maxMs: Int64 = 9900

  static func encode(path: String, startMs: Int64, durationMs: Int64) async throws -> OpusClip? {
    guard durationMs > 0 else { return nil }
    guard var samples = try await readMono(path: path, startMs: startMs, durationMs: min(durationMs, maxMs)),
      !samples.isEmpty
    else { return nil }
    normalize(&samples)
    return try encodeOpus(samples)
  }

  /// The sound as mono 48 kHz floats. Null when the file has no sound.
  private static func readMono(path: String, startMs: Int64, durationMs: Int64) async throws -> [Float]? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(value: max(0, startMs), timescale: 1000),
      duration: CMTime(value: durationMs, timescale: 1000))
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? PeelNativeError.message("Can't read the sound")
    }
    defer { reader.cancelReading() }
    let limit = Int(durationMs) * Int(sampleRate) / 1000
    let stride = MemoryLayout<Float>.stride
    var samples: [Float] = []
    while samples.count < limit, let buffer = output.copyNextSampleBuffer() {
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      let length = CMBlockBufferGetDataLength(block)
      guard length > 0 else { continue }
      guard length.isMultiple(of: stride) else { throw PeelNativeError.message("Incomplete PCM sample") }
      var chunk = [Float](repeating: 0, count: min(length / stride, limit - samples.count))
      try chunk.withUnsafeMutableBytes { bytes in
        guard let destination = bytes.baseAddress,
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: bytes.count, destination: destination) == noErr
        else { throw PeelNativeError.message("Can't read the sound") }
      }
      samples.append(contentsOf: chunk)
    }
    if reader.status == .failed {
      throw reader.error ?? PeelNativeError.message("Can't read the sound")
    }
    return samples
  }

  /// Lifts quiet sounds so stickers play at a similar level: the loudest
  /// peak goes to about -1 dB, with at most 4× (12 dB) of gain. Never
  /// makes anything quieter.
  static func normalize(_ samples: inout [Float]) {
    let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
    guard peak > 0.001 else { return }
    let gain = min(0.89 / peak, 4)
    guard gain > 1.01 else { return }
    for i in samples.indices { samples[i] *= gain }
  }

  private static func encodeOpus(_ samples: [Float]) throws -> OpusClip {
    guard
      let pcmFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
      let input = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(samples.count))
    else { throw PeelNativeError.message("Can't set up the sound") }
    input.frameLength = AVAudioFrameCount(samples.count)
    try samples.withUnsafeBufferPointer {
      guard let source = $0.baseAddress, let channels = input.floatChannelData else {
        throw PeelNativeError.message("No audio samples")
      }
      channels[0].update(from: source, count: samples.count)
    }

    var description = AudioStreamBasicDescription(
      mSampleRate: sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
      mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0,
      mReserved: 0)
    guard let opusFormat = AVAudioFormat(streamDescription: &description),
      let converter = AVAudioConverter(from: pcmFormat, to: opusFormat)
    else { throw PeelNativeError.message("This phone has no Opus encoder") }
    converter.bitRate = 32000
    let leading = Int64(converter.primeInfo.leadingFrames)
    let preSkip = leading > 0 ? leading : 312

    var packets: [FlutterStandardTypedData] = []
    var given = false
    let maxPacket = max(converter.maximumOutputPacketSize, 1500)
    while true {
      let out = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 16, maximumPacketSize: maxPacket)
      var error: NSError?
      let status = converter.convert(to: out, error: &error) { _, inputStatus in
        if given {
          inputStatus.pointee = .endOfStream
          return nil
        }
        given = true
        inputStatus.pointee = .haveData
        return input
      }
      if status == .error {
        throw error ?? PeelNativeError.message("Opus encoding failed")
      }
      for i in 0..<Int(out.packetCount) {
        guard let packet = out.packetDescriptions?[i] else { continue }
        let bytes = Data(
          bytes: out.data.advanced(by: Int(packet.mStartOffset)), count: Int(packet.mDataByteSize))
        packets.append(FlutterStandardTypedData(bytes: bytes))
      }
      if status == .endOfStream || out.packetCount == 0 { break }
    }
    guard !packets.isEmpty else { throw PeelNativeError.message("Opus encoding made nothing") }
    return OpusClip(preSkip: preSkip, sampleCount: Int64(samples.count), packets: packets)
  }
}
