import UIKit
import FlowVoiceCore

final class KeyboardQuickDrawer: UIView {
    var onClose: (() -> Void)?
    var onTone: ((ToneStyle) -> Void)?
    var onEngine: ((SpeechEnginePreference) -> Void)?
    var onSettings: (() -> Void)?

    private let closeButton = UIButton(type: .system)
    private let toneButton = UIButton(type: .system)
    private let engineButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let summaryLabel = UILabel()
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
        stylePill(toneButton, title: settings.defaultTone.displayName)
        stylePill(engineButton, title: settings.speechEngine.shortName)
        summaryLabel.text = engineSummary
        summaryLabel.textColor = theme.text
        statusLabel.text = status
        statusLabel.textColor = theme.secondary
    }

    private func configure() {
        [closeButton, toneButton, engineButton, settingsButton, summaryLabel, statusLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        toneButton.addTarget(self, action: #selector(toneTapped), for: .touchUpInside)
        engineButton.addTarget(self, action: #selector(engineTapped), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)

        summaryLabel.font = .systemFont(ofSize: 22, weight: .regular)
        summaryLabel.textAlignment = .center
        summaryLabel.numberOfLines = 2
        statusLabel.font = .systemFont(ofSize: 15, weight: .regular)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2

        NSLayoutConstraint.activate([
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
            summaryLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -8),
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

    @objc private func closeTapped() { onClose?() }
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
