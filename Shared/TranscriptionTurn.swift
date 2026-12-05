import Foundation

enum TranscriptionTurn {
    static let model = "gpt-transcribe"
    static let sampleRate = 24_000
    // Cover the 15-second handshake even at 192 kHz input and 1024 frames per callback.
    static let captureBufferPolicy: AsyncThrowingStream<Data, Error>.Continuation.BufferingPolicy = .bufferingOldest(4096)
    static let pricePerMinute = 0.0045

    static func configure(language: String?) -> [String: Any] {
        var transcription: [String: Any] = ["model": model]
        if let language { transcription["languages"] = [language] }
        let input: [String: Any] = [
            "transcription": transcription,
            "turn_detection": NSNull(),
            "format": ["type": "audio/pcm", "rate": sampleRate] as [String: Any]
        ]
        let session: [String: Any] = ["type": "transcription", "audio": ["input": input]]
        return ["type": "session.update", "session": session]
    }

    struct Meter {
        let seconds: Double
        let estimated: Bool
        let tokens: Int?

        init(usage: [String: Any]?, pcmBytes: Int) {
            if let reported = usage?["seconds"] as? Double, reported >= 0, reported.isFinite {
                seconds = reported
                estimated = false
            } else {
                seconds = Double(pcmBytes) / Double(2 * sampleRate)
                estimated = true
            }
            tokens = usage?["total_tokens"] as? Int
        }
    }
}
