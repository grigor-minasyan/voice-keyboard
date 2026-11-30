# Voice Keyboard

A personal iPhone dictation keyboard with a companion app for your OpenAI key, language favorites, and usage. Tap **Dictate**, speak when **Listening…** appears, then tap **Done** to insert the transcript. The globe switches back to your usual keyboard.

## Install on your iPhone

1. Open `VoiceKeyboard.xcodeproj` on a Mac with an Xcode version that supports the iOS installed on your phone. The deployment target is iOS 17. Select the **VoiceKeyboard** scheme and your connected iPhone.
2. In **Signing & Capabilities**, choose the same development team for **VoiceKeyboard** and **VoiceKeyboardExtension**. Both provisioning profiles must support App Groups and Keychain Sharing. If the default identifiers are unavailable, change the project-level **VOICE_BUNDLE_ID** setting to a unique reverse-domain name. Both bundle IDs, the app group, and the shared Keychain group derive from it. If provisioning asks for an App Group, register or select `group.<your VOICE_BUNDLE_ID>` for both targets.
3. Enable Developer Mode on the phone if Xcode requests it. Build and run the app. Enter your own OpenAI API key, tap **Save key**, and grant microphone permission. Choose **Add language** to pin any languages you use.
4. In iPhone **Settings → General → Keyboard → Keyboards → Add New Keyboard**, select **Voice Keyboard**. Select its entry and enable **Allow Full Access** for network access and shared storage.

## First device test

**In-keyboard capture is experimental.** This build asks iOS to activate a native audio session on a mic tap. Apple documents a microphone restriction for keyboard extensions. Granting Full Access and microphone permission during setup does not establish that iOS will supply audio to the extension. The app includes a foreground **Microphone test** that exercises the same recorder, WebSocket, and usage code to help isolate that restriction. Both paths send audio to OpenAI and count completed turns in Usage. [Apple keyboard extension guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html)

- Close the companion app. In Notes, select Voice Keyboard using the globe, leave the language on **Auto**, and dictate a short phrase. Check that the mic releases on Done and the phrase appears once at the cursor. Reopen Voice Keyboard and check the usage entry.
- Repeat in Messages with a favorite language. Remove that favorite in settings and reopen the keyboard. The selector should return to Auto.
- Cancel during speech, dismiss the keyboard, switch fields while waiting, and try a dropped connection. Check that recording ends and that no late result lands in another field. Retry in the original field after connectivity returns.
- If the keyboard reports a capture failure, run **Microphone test** in the companion app. If that succeeds, record the iOS version and the exact keyboard message. The test transcript appears in the companion app. The keyboard does not launch the companion app as a fallback.

## Transcription and usage

Each dictation opens an authenticated transcription WebSocket directly to OpenAI, streams mono 24 kHz PCM, and commits one turn when recording ends. The keyboard inserts only the completion event. Auto omits the language hint. A favorite sends one entry in `languages`. [OpenAI committed-turn transcription guide](https://developers.openai.com/api/docs/guides/realtime-transcription)

The app stores your key in the shared Keychain with unlocked, device-only accessibility. On-device usage records contain a UUID, completion time, model, duration, rate, and any reported token count. The app retains neither audio nor transcript history. Estimated spend uses the rate saved with each turn, initially **USD 0.0045 per minute**. If OpenAI omits duration, an asterisk identifies totals that include locally measured audio. Today and This Week use the device calendar. Turns interrupted after submission may incur charges without a completion record. [OpenAI model pricing](https://developers.openai.com/api/docs/models/gpt-transcribe)

To check the project on a Mac without device signing, run:

```sh
xcodebuild -project VoiceKeyboard.xcodeproj -scheme VoiceKeyboard \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

The keyboard-in-Notes check requires a physical iPhone.
