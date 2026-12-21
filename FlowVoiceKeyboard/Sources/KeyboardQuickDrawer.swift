import UIKit
import FlowVoiceCore

final class KeyboardQuickDrawer: UIView {
    var onClose: (() -> Void)?
    var selectedText: (() -> String?)?
    var replaceSelection: ((String, String) -> Void)?
    private let rewriteButton = UIButton(type: .system)
    private var preview: (source: String, result: String)?
    private var lastSummary = ""
    private var lastStatus = ""
    var onMode: ((WritingMode) -> Void)?
    private let modeButton = UIButton(type: .system)
    var onTone: ((ToneStyle) -> Void)?
    var onEngine: ((SpeechEnginePreference) -> Void)?
    var onSettings: (() -> Void)?

    private let closeButton = UIButton(type: .system)
    private let toneButton = UIButton(type: .system)
    private let engineButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let summaryLabel = UITextView()
    private let statusLabel = UILabel()
    private var settings = FlowVoiceSettings.default
    private var theme = KeyboardTheme.dark

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) { nil }

    func apply(settings: FlowVoiceSettings, theme: KeyboardTheme, status: String, engineSummary: String) {
        self.settings = settings
        self.theme = theme
        backgroundColor = theme.drawer
        styleCircle(closeButton, fill: theme.closeFill, icon: "xmark", tint: theme.text)
        styleCircle(settingsButton, fill: theme.closeFill, icon: "gearshape", tint: theme.text)
        stylePill(modeButton, title: "Mode · " + settings.writingMode.rawValue + "  ▾")
        modeButton.showsMenuAsPrimaryAction = true
        modeButton.menu = UIMenu(children: WritingMode.allCases.map { mode in
            UIAction(title: mode.rawValue, state: mode == settings.writingMode ? .on : .off) { [weak self] _ in
                self?.onMode?(mode)
            }
        })
        stylePill(toneButton, title: settings.defaultTone.displayName)
        stylePill(engineButton, title: settings.speechEngine.shortName)
        lastSummary = engineSummary
        lastStatus = status
        stylePill(rewriteButton, title: preview == nil ? "Rewrite" : "Replace")
        rewriteButton.showsMenuAsPrimaryAction = preview == nil
        rewriteButton.menu = preview == nil ? UIMenu(children: WritingMode.allCases.filter { $0 != .verbatim }.map { mode in
            UIAction(title: mode.rawValue) { [weak self] _ in self?.previewSelection(mode) }
        }) : nil
        summaryLabel.font = .systemFont(ofSize: preview == nil ? 21 : 17)
        let display = preview?.result ?? engineSummary
        if summaryLabel.text != display {
            summaryLabel.text = display
            summaryLabel.setContentOffset(.zero, animated: false)
        }
        summaryLabel.textColor = theme.text
        statusLabel.text = preview == nil ? status : "On-device preview · Close to discard"
        statusLabel.textColor = theme.secondary
    }

    private func configure() {
        [rewriteButton, modeButton, closeButton, toneButton, engineButton, settingsButton, summaryLabel, statusLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        rewriteButton.addTarget(self, action: #selector(replaceTapped), for: .touchUpInside)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        toneButton.addTarget(self, action: #selector(toneTapped), for: .touchUpInside)
        engineButton.addTarget(self, action: #selector(engineTapped), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)

        summaryLabel.font = .systemFont(ofSize: 22, weight: .regular)
        summaryLabel.textAlignment = .center
        summaryLabel.isEditable = false
        summaryLabel.isSelectable = false
        summaryLabel.backgroundColor = .clear
        summaryLabel.isScrollEnabled = true
        statusLabel.font = .systemFont(ofSize: 15, weight: .regular)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2

        NSLayoutConstraint.activate([
            modeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            rewriteButton.leadingAnchor.constraint(equalTo: modeButton.trailingAnchor, constant: 10),
            rewriteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rewriteButton.centerYAnchor.constraint(equalTo: modeButton.centerYAnchor),
            rewriteButton.heightAnchor.constraint(equalToConstant: 38),
            modeButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            modeButton.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.55),
            modeButton.heightAnchor.constraint(equalToConstant: 38),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            closeButton.widthAnchor.constraint(equalToConstant: 36),
            closeButton.heightAnchor.constraint(equalToConstant: 36),
            settingsButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            settingsButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            settingsButton.widthAnchor.constraint(equalToConstant: 36),
            settingsButton.heightAnchor.constraint(equalToConstant: 36),
            toneButton.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 10),
            toneButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            toneButton.heightAnchor.constraint(equalToConstant: 36),
            engineButton.leadingAnchor.constraint(equalTo: toneButton.trailingAnchor, constant: 8),
            engineButton.trailingAnchor.constraint(equalTo: settingsButton.leadingAnchor, constant: -10),
            engineButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            engineButton.heightAnchor.constraint(equalToConstant: 36),
            toneButton.widthAnchor.constraint(equalTo: engineButton.widthAnchor),
            summaryLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            summaryLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            summaryLabel.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 10),
            summaryLabel.bottomAnchor.constraint(equalTo: modeButton.topAnchor, constant: -54),
            statusLabel.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
    }

    private func styleCircle(_ button: UIButton, fill: UIColor, icon: String, tint: UIColor) {
        button.backgroundColor = fill
        button.tintColor = tint
        button.setImage(UIImage(systemName: icon), for: .normal)
        button.layer.cornerRadius = 18
    }

    private func stylePill(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(theme.pillText, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.backgroundColor = theme.pillFill
        button.layer.cornerRadius = 18
    }

    func discardPreview() {
        preview = nil
        summaryLabel.text = lastSummary
        statusLabel.text = lastStatus
    }

    private func previewSelection(_ mode: WritingMode) {
        guard let source = selectedText?(), !source.isEmpty else {
            statusLabel.text = "Select text in the current app first."
            return
        }
        guard source.count <= 2000 else {
            statusLabel.text = "Select up to 2,000 characters."
            return
        }
        let plan = WritingPlan(source, mode: mode, commands: false, tone: settings.defaultTone, context: settings.defaultContext)
        let request = plan.request(dictionary: [], snippets: [], language: settings.languageCode)
        let result = plan.finish(LocalCleanupEngine().cleanup(request).text)
        guard result != source else { statusLabel.text = "No changes for this style."; return }
        preview = (source, result)
        apply(settings: settings, theme: theme, status: lastStatus, engineSummary: lastSummary)
    }

    @objc private func replaceTapped() {
        guard let pair = preview else { return }
        guard selectedText?() == pair.source else {
            discardPreview()
            apply(settings: settings, theme: theme, status: "Selection changed. Try again.", engineSummary: lastSummary)
            return
        }
        replaceSelection?(pair.source, pair.result)
        closeTapped()
    }

    @objc private func closeTapped() { discardPreview(); onClose?() }
    @objc private func settingsTapped() { onSettings?() }

    @objc private func toneTapped() {
        let all = ToneStyle.allCases
        let index = all.firstIndex(of: settings.defaultTone) ?? 0
        let next = all[(index + 1) % all.count]
        onTone?(next)
    }

    @objc private func engineTapped() {
        let next: SpeechEnginePreference = settings.speechEngine == .elevenLabs ? .onDevice : .elevenLabs
        onEngine?(next)
    }
}
