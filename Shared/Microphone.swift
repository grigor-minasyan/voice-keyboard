import AVFAudio
import Foundation

/// Each tap callback converts its own input before the engine can reuse that buffer.
private final class PCMEncoder {
    let converter: AVAudioConverter
    let output: AVAudioFormat

    init(input: AVAudioFormat) throws {
        guard input.channelCount > 0, input.sampleRate > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(TranscriptionTurn.sampleRate),
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output) else {
            throw AppIssue("No usable microphone input is available.")
        }
        self.converter = converter
        self.output = output
    }

    func encode(_ input: AVAudioPCMBuffer) throws -> Data {
        let frames = ceil(Double(input.frameLength) * output.sampleRate / input.format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(frames) + 32) else {
            throw AppIssue("Unable to allocate an audio buffer.")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: buffer, error: &error) { _, result in
            guard !supplied else {
                result.pointee = .noDataNow
                return nil
            }
            supplied = true
            result.pointee = .haveData
            return input
        }
        if let error { throw error }
        guard status != .error, let samples = buffer.int16ChannelData else {
            throw AppIssue("Unable to convert microphone audio.")
        }
        return Data(bytes: samples[0], count: Int(buffer.frameLength) * 2)
    }
}

@MainActor
final class Microphone {
    private let engine = AVAudioEngine()
    private var installed = false
    private var activated = false
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?

    func start() throws -> AsyncThrowingStream<Data, Error> {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            activated = true
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            let encoder = try PCMEncoder(input: format)
            let (stream, sink) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(64))
            continuation = sink
            // AVAudioEngine invokes this closure on its audio thread.
            node.installTap(onBus: 0, bufferSize: 2048, format: format,
                            block: Self.tap(encoder: encoder, sink: sink))
            installed = true
            try engine.start()
            return stream
        } catch {
            stop()
            throw AppIssue("Microphone capture could not start here (\((error as NSError).code)). Check microphone access in Voice Keyboard. iOS can restrict recording in keyboard extensions.")
        }
    }

    private nonisolated static func tap(encoder: PCMEncoder,
                                        sink: AsyncThrowingStream<Data, Error>.Continuation) -> AVAudioNodeTapBlock {
        { buffer, _ in
            do {
                let pcm = try encoder.encode(buffer)
                guard !pcm.isEmpty else { return }
                if case .dropped = sink.yield(pcm) {
                    sink.finish(throwing: AppIssue("The connection fell behind. Please try again."))
                }
            } catch {
                sink.finish(throwing: error)
            }
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        continuation?.finish()
        continuation = nil
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
    }
}
