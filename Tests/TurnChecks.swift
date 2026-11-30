import Foundation

// Run alongside Shared/TranscriptionTurn.swift using swiftc, then execute the binary.
@main
struct TurnChecks {
    static func main() throws {
        for hint in [nil, "hy", "en"] as [String?] {
            let bytes = try JSONSerialization.data(withJSONObject: TranscriptionTurn.configure(language: hint))
            let event = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            let session = event["session"] as! [String: Any]
            let audio = session["audio"] as! [String: Any]
            let input = audio["input"] as! [String: Any]
            let model = input["transcription"] as! [String: Any]
            precondition(event["type"] as? String == "session.update")
            precondition(session["type"] as? String == "transcription")
            precondition(input["turn_detection"] is NSNull)
            precondition(model["model"] as? String == "gpt-transcribe")
            precondition(model["languages"] as? [String] == hint.map { [$0] })
        }
        let local = TranscriptionTurn.Meter(usage: nil, pcmBytes: 2_880_000)
        precondition(local.estimated && local.seconds == 60 && local.tokens == nil)
        let reported = TranscriptionTurn.Meter(usage: ["seconds": 27.5], pcmBytes: 48000)
        precondition(!reported.estimated && reported.seconds == 27.5)
        let tokenUsage = TranscriptionTurn.Meter(usage: ["total_tokens": 42], pcmBytes: 24000)
        precondition(tokenUsage.tokens == 42 && tokenUsage.estimated && tokenUsage.seconds == 0.5)
        print("Transcription configuration and usage checks passed.")
    }
}
