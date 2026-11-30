import Combine
import UIKit

final class KeyboardController: UIInputViewController {
    private let dictation = Dictation()
    private let language = UIButton(type: .system)
    private let microphone = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private let globe = UIButton(type: .system)
    private let status = UILabel()
    private var subscriptions = Set<AnyCancellable>()
    private var destination: UUID?

    override func viewDidLoad() {
        super.viewDidLoad()
        hasDictationKey = true
        language.showsMenuAsPrimaryAction = true
        microphone.configuration = .filled()
        microphone.addTarget(self, action: #selector(tapMic), for: .touchUpInside)
        cancel.setTitle("Cancel", for: .normal)
        cancel.addTarget(self, action: #selector(cancelTurn), for: .touchUpInside)
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.accessibilityLabel = "Next keyboard"
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        status.numberOfLines = 3
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textAlignment = .center
        status.textColor = .secondaryLabel

        let controls = UIStackView(arrangedSubviews: [globe, language, cancel])
        controls.distribution = .equalSpacing
        let stack = UIStackView(arrangedSubviews: [controls, microphone, status])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            microphone.heightAnchor.constraint(equalToConstant: 54),
            status.heightAnchor.constraint(greaterThanOrEqualToConstant: 38)
        ])
        let height = view.heightAnchor.constraint(equalToConstant: 192)
        height.priority = .defaultHigh
        height.isActive = true

        dictation.$phase.sink { [weak self] in self?.render($0) }.store(in: &subscriptions)
        dictation.$message.sink { [weak self] in self?.status.text = $0 }.store(in: &subscriptions)
        dictation.insert = { [weak self] text in
            guard let self, self.viewIfLoaded?.window != nil,
                  self.destination == self.textDocumentProxy.documentIdentifier else { return }
            self.destination = nil
            self.textDocumentProxy.insertText(text)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        globe.isHidden = !needsInputModeSwitchKey
        updateLanguages()
    }

    override func viewWillDisappear(_ animated: Bool) {
        cancelTurn()
        super.viewWillDisappear(animated)
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        if let destination, destination != textDocumentProxy.documentIdentifier { cancelTurn() }
    }

    private func updateLanguages() {
        let selected = Storage.selected
        language.setTitle((selected.map(Storage.languageName) ?? "Auto") + " ▾", for: .normal)
        language.accessibilityLabel = "Dictation language"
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

    private func render(_ phase: Dictation.Phase) {
        let recording = phase == .recording
        microphone.configuration?.title = recording ? "Done" : "Dictate"
        microphone.configuration?.image = UIImage(systemName: recording ? "stop.fill" : "mic.fill")
        microphone.configuration?.imagePadding = 8
        microphone.tintColor = recording ? .systemRed : .systemBlue
        microphone.isEnabled = phase == .idle || recording
        language.isEnabled = phase == .idle
        cancel.isHidden = phase == .idle
    }

    @objc private func tapMic() {
        if dictation.phase == .recording {
            dictation.finish()
        } else if hasFullAccess {
            destination = textDocumentProxy.documentIdentifier
            dictation.start(language: Storage.selected)
        } else {
            status.text = "Enable Allow Full Access in keyboard settings to connect to OpenAI."
        }
    }

    @objc private func cancelTurn() {
        destination = nil
        dictation.cancel()
    }
}
