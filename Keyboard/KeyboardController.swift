import AVFAudio
import Combine
import UIKit

final class KeyboardController: UIInputViewController {
    private let language = UIButton(type: .system)
    private let globe = UIButton(type: .system)
    private let record = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let hint = UILabel()
    private let capture = WebAudioCapture()
    private lazy var dictation = Dictation(capture: capture)
    private var subscriptions: Set<AnyCancellable> = []
    private var visible = false

    override func viewDidLoad() {
        super.viewDidLoad()
        hasDictationKey = true
        language.showsMenuAsPrimaryAction = true
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.accessibilityLabel = "Next keyboard"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)

        record.backgroundColor = .systemBlue
        record.tintColor = .white
        record.layer.cornerRadius = 32
        record.addTarget(self, action: #selector(toggleDictation), for: .touchUpInside)
        NSLayoutConstraint.activate([
            record.widthAnchor.constraint(equalToConstant: 64),
            record.heightAnchor.constraint(equalToConstant: 64)
        ])

        cancel.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        cancel.accessibilityLabel = "Cancel dictation"
        cancel.tintColor = .secondaryLabel
        cancel.addTarget(self, action: #selector(cancelDictation), for: .touchUpInside)

        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textAlignment = .center
        hint.numberOfLines = 2
        hint.adjustsFontSizeToFitWidth = true

        let controls = UIStackView(arrangedSubviews: [globe, language])
        controls.spacing = 16
        let stack = UIStackView(arrangedSubviews: [hint, record, controls, cancel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        let height = view.heightAnchor.constraint(equalToConstant: 236)
        height.priority = .init(999)
        height.isActive = true

        capture.attach(to: view)
        capture.onReady = { [weak self] in self?.render() }
        dictation.insert = { [weak self] text in
            guard let self, visible else { return }
            textDocumentProxy.insertText(text)
        }
        dictation.$phase.combineLatest(dictation.$message)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &subscriptions)
        updateLanguages()
        render()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visible = true
        globe.isHidden = !needsInputModeSwitchKey
        updateLanguages()
        render()
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        dictation.cancel()
        super.viewWillDisappear(animated)
    }

    deinit {
        MainActor.assumeIsolated { capture.tearDown() }
    }

    @objc private func toggleDictation() {
        if dictation.phase == .recording {
            dictation.finish()
        } else {
            dictation.start(language: Storage.selected)
        }
    }

    @objc private func cancelDictation() {
        dictation.cancel()
    }

    private func render() {
        let recording = dictation.phase == .recording
        let image = UIImage(systemName: recording ? "stop.fill" : "mic.fill",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 25, weight: .semibold))
        record.setImage(image, for: .normal)
        record.backgroundColor = recording ? .systemRed : .systemBlue
        record.accessibilityLabel = recording ? "Finish dictation" : "Start dictation"
        record.isEnabled = hasFullAccess && capture.isReady && (dictation.phase == .idle || recording)
        cancel.isHidden = dictation.phase == .idle
        language.isEnabled = hasFullAccess && dictation.phase == .idle

        if !hasFullAccess {
            hint.text = "Turn on Allow Full Access for Voice Keyboard in Keyboard Settings."
        } else if AVAudioApplication.shared.recordPermission != .granted {
            hint.text = "Open Voice Keyboard and allow microphone access first."
        } else if !capture.isReady {
            hint.text = "Preparing microphone…"
        } else if !dictation.message.isEmpty {
            hint.text = dictation.message
        } else {
            hint.text = "Tap the microphone, speak, then tap stop."
        }
    }

    private func updateLanguages() {
        let selected = Storage.selected
        language.setTitle("OpenAI language · " + (selected.map(Storage.languageName) ?? "Auto") + " ▾", for: .normal)
        language.accessibilityLabel = "OpenAI language"
        language.accessibilityValue = selected.map(Storage.languageName) ?? "Auto"
        let choices: [String?] = [nil] + Storage.favorites.map { Optional($0) }
        language.menu = UIMenu(children: choices.map { code in
            UIAction(title: code.map(Storage.languageName) ?? "Auto",
                     state: selected == code ? .on : .off) { [weak self] _ in
                Storage.selected = code
                self?.updateLanguages()
            }
        })
    }
}
