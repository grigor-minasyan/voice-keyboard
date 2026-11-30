import AVFAudio
import Combine
import Foundation

@MainActor
protocol AudioCapture: AnyObject {
    func start() throws -> AsyncThrowingStream<Data, Error>
    func stop()
}

@MainActor
final class Dictation: ObservableObject {
    enum Phase { case idle, connecting, recording, transcribing }
    @Published private(set) var phase = Phase.idle
    @Published var message = ""
    var insert: ((String) -> Void)?

    private var current: UUID?
    private var connection: URLSessionWebSocketTask?
    private var runner: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private let capture: AudioCapture
    private var interruption: NSObjectProtocol?

    init(capture: AudioCapture? = nil) {
        self.capture = capture ?? Microphone()
    }

    func start(language: String?) {
        guard current == nil else { return }
        do {
            guard let key = try Credential.read(), !key.isEmpty else {
                throw AppIssue("Save your API key in Voice Keyboard first.")
            }
            var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            let socket = URLSession.shared.webSocketTask(with: request)
            let id = UUID()
            current = id
            connection = socket
            phase = .connecting
            message = "Connecting…"
            socket.resume()
            setDeadline(seconds: 15, message: "OpenAI did not connect in time.")
            runner = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.run(id: id, socket: socket, language: language)
                } catch {
                    guard self.current == id else { return }
                    let status = (socket.response as? HTTPURLResponse)?.statusCode
                    let detail = status.map { " (HTTP \($0))" } ?? ""
                    self.cancel(error is AppIssue ? error.localizedDescription : "Connection failed\(detail). Check your network, key, and API access.")
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func run(id: UUID, socket: URLSessionWebSocketTask, language: String?) async throws {
        try await send(TranscriptionTurn.configure(language: language), to: socket)
        while true {
            let event = try await receive(from: socket)
            if event["type"] as? String == "session.updated" { break }
        }
        try requireCurrent(id)
        let chunks = try capture.start()
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if self?.current == id { self?.cancel("Recording interrupted.") }
            }
        }
        phase = .recording
        message = "Listening…"
        setDeadline(seconds: 5, message: "No microphone audio arrived. Check microphone access and try again.")
        var bytes = 0
        for try await data in chunks {
            try requireCurrent(id)
            if bytes == 0, phase == .recording { deadline?.cancel() }
            try await send(["type": "input_audio_buffer.append", "audio": data.base64EncodedString()], to: socket)
            bytes += data.count
        }
        try requireCurrent(id)
        guard phase == .transcribing, bytes >= 4800 else {
            throw AppIssue("Recording was too short. Try a short phrase.")
        }
        try await send(["type": "input_audio_buffer.commit"], to: socket)
        while true {
            let event = try await receive(from: socket)
            try requireCurrent(id)
            guard event["type"] as? String == "conversation.item.input_audio_transcription.completed" else { continue }
            guard let transcript = event["transcript"] as? String else {
                throw AppIssue("OpenAI returned an incomplete transcription.")
            }
            let usage = event["usage"] as? [String: Any]
            let meter = TranscriptionTurn.Meter(usage: usage, pcmBytes: bytes)
            let row = Usage(id: id, date: Date(), model: TranscriptionTurn.model,
                            seconds: meter.seconds, estimatedDuration: meter.estimated,
                            pricePerMinute: TranscriptionTurn.pricePerMinute, tokens: meter.tokens)
            var notice = transcript.isEmpty ? "No speech detected." : ""
            do { try row.save() } catch { notice = "Usage could not be saved on this device." }
            cancel(notice)
            if !transcript.isEmpty { insert?(transcript) }
            return
        }
    }

    func finish() {
        guard phase == .recording else { return }
        phase = .transcribing
        message = "Transcribing…"
        capture.stop()
        setDeadline(seconds: 45, message: "Transcription timed out. Please try again.")
    }

    func cancel(_ notice: String = "") {
        current = nil
        deadline?.cancel()
        runner?.cancel()
        connection?.cancel(with: .goingAway, reason: nil)
        capture.stop()
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        connection = nil
        runner = nil
        phase = .idle
        message = notice
    }

    private func requireCurrent(_ id: UUID) throws {
        guard current == id else { throw CancellationError() }
        try Task.checkCancellation()
    }

    private func setDeadline(seconds: UInt64, message: String) {
        deadline?.cancel()
        let id = current
        deadline = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            guard let self, self.current == id else { return }
            self.cancel(message)
        }
    }

    private func send(_ event: [String: Any], to socket: URLSessionWebSocketTask) async throws {
        let payload = try JSONSerialization.data(withJSONObject: event)
        try await socket.send(.string(String(decoding: payload, as: UTF8.self)))
    }

    private func receive(from socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        let data: Data
        switch try await socket.receive() {
        case .data(let bytes): data = bytes
        case .string(let text): data = Data(text.utf8)
        @unknown default: throw AppIssue("OpenAI returned an unreadable event.")
        }
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppIssue("OpenAI returned an invalid event.")
        }
        if let type = event["type"] as? String, type == "error" || type.hasSuffix(".failed") {
            let code = (event["error"] as? [String: Any])?["code"] as? String ?? "unknown"
            throw AppIssue("OpenAI could not transcribe (\(code)). Check your key, billing, and connection.")
        }
        return event
    }
}
