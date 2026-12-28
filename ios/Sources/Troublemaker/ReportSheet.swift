#if os(iOS)
import PaperKit
import PencilKit
import TroublemakerReport
import UIKit

final class ReportSheet: UIViewController {
    private let image: UIImage
    private let deliver: (Data, String, Bool) async throws -> Void
    private let closed: () -> Void
    private let paper: PaperMarkupViewController
    private let picker = PKToolPicker()
    private let text = UITextView()
    private var recheck = false

    init(image: UIImage, deliver: @escaping (Data, String, Bool) async throws -> Void, closed: @escaping () -> Void) {
        self.image = image
        self.deliver = deliver
        self.closed = closed
        paper = PaperMarkupViewController(
            markup: PaperMarkup(bounds: CGRect(origin: .zero, size: image.size)), supportedFeatureSet: .latest)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setSending(false)
        text.font = .preferredFont(forTextStyle: .body)
        text.backgroundColor = .secondarySystemBackground
        text.layer.cornerRadius = 8
        paper.contentView = UIImageView(image: image)
        paper.directTouchMode = .drawing
        paper.directTouchAutomaticallyDraws = true
        paper.zoomRange = 0.2...4
        addChild(paper)
        for subview in [text, paper.view!] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        paper.didMove(toParent: self)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            text.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            text.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
            text.heightAnchor.constraint(equalToConstant: 88),
            paper.view.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 8),
            paper.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            paper.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            paper.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        picker.addObserver(paper)
        picker.accessoryItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [unowned self] _ in insert() })
        paper.pencilKitResponderState.activeToolPicker = picker
        paper.pencilKitResponderState.toolPickerVisibility = .visible
        let touch = UILongPressGestureRecognizer(target: self, action: #selector(touched))
        touch.minimumPressDuration = 0
        touch.cancelsTouchesInView = false
        touch.delegate = self
        paper.view.addGestureRecognizer(touch)
    }

    @objc private func touched() {
        paper.becomeFirstResponder()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        paper.becomeFirstResponder()
        paper.setContentVisibleFrame(CGRect(origin: .zero, size: image.size), animated: false)
    }

    private func insert() {
        let edit = MarkupEditViewController(supportedFeatureSet: .latest)
        edit.delegate = paper
        edit.modalPresentationStyle = .popover
        edit.popoverPresentationController?.barButtonItem = picker.accessoryItem
        present(edit, animated: true)
    }

    private func setSending(_ sending: Bool) {
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [unowned self] _ in closed() })
        cancel.isEnabled = !sending
        navigationItem.leftBarButtonItem = cancel
        if sending {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [unowned self] _ in send() })
        }
    }

    private func send() {
        guard let markup = paper.markup else { return }
        setSending(true)
        Task {
            do {
                guard let png = await Self.flatten(image, markup, traitCollection) else { throw Unflattened() }
                try await deliver(png, text.text, recheck)
                closed()
            } catch {
                if case .unclear = error as? Sender.Failure { recheck = true }
                setSending(false)
                let alert = UIAlertController(title: "Не отправлено", message: Self.describe(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Повторить", style: .default) { _ in self.send() })
                alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
                present(alert, animated: true)
            }
        }
    }

    static func flatten(_ image: UIImage, _ markup: PaperMarkup, _ traits: UITraitCollection) async -> Data? {
        guard let base = image.cgImage,
            let context = CGContext(
                data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        context.translateBy(x: 0, y: CGFloat(base.height))
        context.scaleBy(x: image.scale, y: -image.scale)
        await markup.draw(in: context, frame: CGRect(origin: .zero, size: image.size), options: RenderingOptions(traitCollection: traits))
        return context.makeImage().flatMap { UIImage(cgImage: $0).pngData() }
    }

    static func describe(_ error: Error) -> String {
        switch error as? Sender.Failure {
        case .tooLarge(let size, let limit):
            let format = ByteCountFormatStyle(style: .file)
            return "Репорт занимает \(Int64(size).formatted(format)), можно \(Int64(limit).formatted(format))"
        case .rejected(let code, let text):
            return "Сервер отказал: \(code) \(text)"
        case .unclear(let text):
            return "Неизвестно, принят ли репорт (\(text)). Повтор проверит и при необходимости отправит еще раз."
        case nil:
            return error.localizedDescription
        }
    }
}

extension ReportSheet: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

private struct Unflattened: LocalizedError {
    var errorDescription: String? { "Снимок с пометками не собрался" }
}
#endif
