#if os(iOS)
import TroublemakerReport
import UIKit

@MainActor
enum ResultBanner {
    static func show(_ outcome: Sender.Outcome, in scene: UIWindowScene) {
        guard let window = scene.keyWindow ?? scene.windows.first else { return }
        var configuration = UIButton.Configuration.filled()
        var link: URL?
        switch outcome {
        case .created(let url):
            configuration.title = "Issue создан"
            configuration.subtitle = url.absoluteString
            link = url
        case .failed(let text):
            configuration.title = "Репорт не обработан"
            configuration.subtitle = text
            configuration.baseBackgroundColor = .systemRed
        case .unknown:
            configuration.title = "Итог репорта неизвестен"
            configuration.baseBackgroundColor = .systemGray
        }
        let button = UIButton(configuration: configuration)
        button.addAction(
            UIAction { [weak button] _ in
                if let link { UIApplication.shared.open(link) }
                button?.removeFromSuperview()
            }, for: .touchUpInside)
        button.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(button)
        let guide = window.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            button.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            button.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
        ])
        Task {
            try? await Task.sleep(for: .seconds(8))
            button.removeFromSuperview()
        }
    }
}
#endif
