# Voice Keyboard

Voice Keyboard streams microphone audio to OpenAI and inserts the transcript directly into the current text field. Dictation works inside the keyboard extension without opening or switching back to the companion app. The companion app saves the API key, manages languages, displays usage, and provides a microphone test.

## Install on your iPhone

1. Open `VoiceKeyboard.xcodeproj` in Xcode, select the **VoiceKeyboard** scheme and your iPhone, then build and run. Use the same signing team for the app and keyboard. If you change `VOICE_BUNDLE_ID`, update the literal App Group identifier in `Shared/VoiceKeyboard.entitlements` as well.
2. Open Voice Keyboard, save your API key and grant microphone access. An in-place update uses your existing Keychain item.
3. Under **Settings → General → Keyboard → Keyboards**, add Voice Keyboard and enable **Allow Full Access**. Full Access is required for the shared App Group, Keychain, and OpenAI connection.
4. In Messages, Notes, or another text field, switch to Voice Keyboard. Tap its microphone, speak, and tap stop. The transcript is inserted into the field; tapping X cancels instead. Leaving the keyboard cancels the current turn and releases the microphone.

## In-keyboard microphone capture

Native `AVAudioEngine` capture is unavailable or unreliable inside iOS keyboard extensions. The keyboard instead hosts an invisible, non-interactive `WKWebView` and captures through WebKit's public `getUserMedia` API. WebKit returns mono 24 kHz Int16 PCM to the extension, which uses the same OpenAI streaming pipeline as the companion app. Capture technique adapted from [stephancill/ios-keyboard-dictation](https://github.com/stephancill/ios-keyboard-dictation) (MIT).

The containing app must grant microphone permission once because the keyboard cannot present the initial system prompt. Both targets declare `NSMicrophoneUsageDescription`. The web view uses a nonpersistent data store and an unused HTTPS origin. A native heartbeat makes WebKit release the microphone if the keyboard is dismissed, suspended, or terminated. No audio is persisted.

## Transcription and usage

Tapping the microphone starts capture while an authenticated WebSocket connects directly to OpenAI. Audio waits in memory until OpenAI confirms the session configuration. The keyboard then sends the queued mono 24 kHz PCM chunks in capture order and continues streaming. You can tap stop while connecting. The keyboard sends the captured phrase and commits the turn after the final chunk. Auto omits the language hint. A favorite sends one entry in `languages`. [OpenAI committed-turn transcription guide](https://developers.openai.com/api/docs/guides/realtime-transcription)

The app stores your key in the shared Keychain with unlocked, device-only accessibility. On-device usage records contain a UUID, completion time, model, duration, rate, and any reported token count. The app retains neither audio nor transcript history. Estimated spend uses the rate saved with each turn, initially **USD 0.0045 per minute**. If OpenAI omits duration, an asterisk identifies totals that include locally measured audio. Today and This Week use the device calendar. Turns interrupted after submission may incur charges without a completion record. [OpenAI model pricing](https://developers.openai.com/api/docs/models/gpt-transcribe)

To check the project on a Mac without device signing, run:

```sh
xcodebuild -project VoiceKeyboard.xcodeproj -scheme VoiceKeyboard \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

Microphone capture must be checked on a physical iPhone; Simulator behavior does not establish that WebKit capture works in a keyboard hosted by another app.
