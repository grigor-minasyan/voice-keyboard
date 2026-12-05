// Adapted from stephancill/ios-keyboard-dictation (MIT License).
// Copyright (c) 2026 Stephan Cilliers.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import AVFAudio
import UIKit
import WebKit

@MainActor
final class WebAudioCapture: NSObject, AudioCapture {
    static let sampleRate = Double(TranscriptionTurn.sampleRate)

    var onReady: (() -> Void)?

    private(set) var isReady = false
    private var isCapturing: Bool { activeAttemptID != nil }

    private let webView: WKWebView
    private var continuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var activeAttemptID: String?
    private var heartbeat: Timer?
    private var startupTimeout: Task<Void, Never>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        super.init()
        configuration.userContentController.add(WeakCaptureMessageHandler(self), name: "capture")
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.alpha = 0.01
        webView.isOpaque = false
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
    }

    func attach(to view: UIView) {
        guard webView.superview !== view else { return }
        view.addSubview(webView)
        view.sendSubviewToBack(webView)
        loadPage()
    }

    func start() throws -> AsyncThrowingStream<Data, Error> {
        guard isReady, !isCapturing else {
            throw AppIssue("The keyboard microphone is still getting ready. Please try again.")
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            throw AppIssue("Allow microphone access in Voice Keyboard, then try again.")
        }

        let attemptID = UUID().uuidString
        activeAttemptID = attemptID
        let (stream, sink) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: TranscriptionTurn.captureBufferPolicy)
        continuation = sink
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeAttemptID == attemptID else { return }
                self.webView.evaluateJavaScript("captureHeartbeat('\(attemptID)')", completionHandler: nil)
            }
        }
        startupTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.finish("Microphone startup timed out.", attemptID: attemptID)
        }
        webView.evaluateJavaScript("startCapture('\(attemptID)'); 0") { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in self?.finish("Microphone startup failed: \(error.localizedDescription)", attemptID: attemptID) }
        }
        return stream
    }

    func stop() {
        guard let attemptID = activeAttemptID else { return }
        finish(nil, attemptID: attemptID)
    }

    func tearDown() {
        stop()
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "capture")
        webView.removeFromSuperview()
        isReady = false
    }

    private func finish(_ error: String?, attemptID: String) {
        guard activeAttemptID == attemptID else { return }
        activeAttemptID = nil
        heartbeat?.invalidate()
        heartbeat = nil
        startupTimeout?.cancel()
        startupTimeout = nil
        if isReady {
            webView.evaluateJavaScript("stopCapture('\(attemptID)'); 0", completionHandler: nil)
        }
        if let error {
            continuation?.finish(throwing: AppIssue(error))
        } else {
            continuation?.finish()
        }
        continuation = nil
    }

    private func loadPage() {
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://voice-keyboard-capture.invalid/"))
    }

    fileprivate func handle(_ body: Any) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else { return }
        if type == "ready" {
            isReady = true
            onReady?()
            return
        }
        guard let attemptID = message["attemptID"] as? String, activeAttemptID == attemptID else { return }
        switch type {
        case "started":
            startupTimeout?.cancel()
            startupTimeout = nil
        case "audio":
            guard let base64 = message["data"] as? String, let data = Data(base64Encoded: base64) else { return }
            if case .dropped = continuation?.yield(data) {
                finish("The transcription connection fell behind. Please try again.", attemptID: attemptID)
            }
        case "interrupted", "failed":
            let reason = message["reason"] as? String ?? "unknown"
            finish("Microphone capture ended: \(reason).", attemptID: attemptID)
        default:
            break
        }
    }

    private static let page = """
    <!doctype html><html><body><script>
    const targetRate = \(Int(sampleRate));
    const post = message => window.webkit.messageHandlers.capture.postMessage(message);
    const encode = samples => {
      const bytes = new Uint8Array(samples.buffer, 0, samples.length * 2);
      let binary = '';
      for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
      return btoa(binary);
    };
    let activeCapture;
    window.captureHeartbeat = attemptID => {
      if (activeCapture?.attemptID === attemptID) activeCapture.lastHeartbeat = performance.now();
    };
    window.stopCapture = attemptID => {
      if (activeCapture?.attemptID === attemptID) activeCapture.stop();
    };
    window.startCapture = async attemptID => {
      activeCapture?.stop();
      let stopping = false, stream, context, source, processor, sink;
      const audioSession = navigator.audioSession;
      const previousType = audioSession?.type ?? 'auto';
      const cleanup = () => {
        if (stopping) return;
        stopping = true;
        activeCapture = undefined;
        clearInterval(watchdog);
        window.onpagehide = null;
        if (processor) { processor.onaudioprocess = null; processor.disconnect(); }
        source?.disconnect();
        sink?.disconnect();
        stream?.getTracks().forEach(track => track.stop());
        context?.close().catch(() => {});
        if (audioSession) {
          audioSession.onstatechange = null;
          try { audioSession.type = previousType; } catch (_) {}
        }
      };
      const interrupted = reason => { if (!stopping) { cleanup(); post({ type: 'interrupted', attemptID, reason }); } };
      const capture = { attemptID, lastHeartbeat: performance.now(), stop: cleanup };
      activeCapture = capture;
      window.onpagehide = () => interrupted('page-hidden');
      const watchdog = setInterval(() => {
        if (performance.now() - capture.lastHeartbeat > 3000) interrupted('native-heartbeat-expired');
      }, 500);
      try {
        try { if (audioSession) audioSession.type = 'play-and-record'; } catch (_) {}
        stream = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
        });
        if (stopping) { stream.getTracks().forEach(track => track.stop()); return; }
        const track = stream.getAudioTracks()[0];
        track.onended = () => interrupted('track-ended');
        context = new AudioContext({ latencyHint: 'interactive' });
        await context.resume();
        if (stopping) return;
        processor = context.createScriptProcessor(1024, 1, 1);
        sink = context.createGain();
        sink.gain.value = 0;
        processor.connect(sink);
        sink.connect(context.destination);
        source = context.createMediaStreamSource(stream);
        source.connect(processor);
        context.onstatechange = () => { if (context.state !== 'running') interrupted('context-' + context.state); };
        if (audioSession) audioSession.onstatechange = () => { if (audioSession.state === 'interrupted') interrupted('audio-session-interrupted'); };
        const step = context.sampleRate / targetRate;
        let position = 0, sum = 0, count = 0;
        processor.onaudioprocess = event => {
          const input = event.inputBuffer.getChannelData(0);
          const output = new Int16Array(Math.ceil(input.length / step) + 1);
          let written = 0, energy = 0;
          for (const sample of input) {
            energy += sample * sample; sum += sample; count += 1; position += 1;
            if (position >= step) {
              position -= step;
              output[written++] = Math.max(-1, Math.min(1, sum / count)) * 32767;
              sum = 0; count = 0;
            }
          }
          if (written > 0) post({ type: 'audio', attemptID, data: encode(output.subarray(0, written)), rms: Math.sqrt(energy / input.length) });
        };
        post({ type: 'started', attemptID, sampleRate: context.sampleRate });
      } catch (error) {
        if (stopping) return;
        cleanup();
        post({ type: 'failed', attemptID, reason: error.name + ': ' + error.message });
      }
    };
    post({ type: 'ready' });
    </script></body></html>
    """
}

extension WebAudioCapture: WKUIDelegate, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        if let attemptID = activeAttemptID {
            finish("Microphone capture process ended. Please try again.", attemptID: attemptID)
        }
        loadPage()
    }
}

@MainActor
private final class WeakCaptureMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebAudioCapture?

    init(_ target: WebAudioCapture) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message.body)
    }
}
