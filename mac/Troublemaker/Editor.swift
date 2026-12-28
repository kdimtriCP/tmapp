import AppKit
import PaperKit
import PencilKit
import TroublemakerReport

struct Draft {
    let text: String
    let image: Data
    let files: [Report.File]
}

@MainActor final class Editor: NSObject, NSWindowDelegate, NSTextViewDelegate, NSToolbarDelegate {
    private enum Phase { case editing, sending, unclear }

    private static let tools = NSToolbarItem.Identifier("tools")
    private static let progress = NSToolbarItem.Identifier("progress")
    private static let done = NSToolbarItem.Identifier("done")

    private let image: CGImage
    private let size: CGSize
    private let deliver: (Draft, Bool) async throws -> Void
    private let closed: () -> Void

    private let window: PanelWindow
    private let paper: PaperMarkupViewController
    private let toolbar: MarkupToolbarViewController
    private let input = InputView(frame: NSRect(x: 0, y: 0, width: 600, height: 40))
    private let chips = NSStackView()
    private let chipScroll = NSScrollView()
    private let clipButton = NSButton()
    private let failure = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let doneItem = NSToolbarItem(itemIdentifier: Editor.done)
    private var inputHeight: NSLayoutConstraint!

    private var attachments = Attachments()
    private var phase = Phase.editing { didSet { showPhase() } }
    private var sending: Task<Void, Never>?
    private var fitted: CGFloat?
    private var draft: Draft?

    init(capture: Capture, deliver: @escaping (Draft, Bool) async throws -> Void, closed: @escaping () -> Void) {
        image = capture.image
        size = capture.size
        self.deliver = deliver
        self.closed = closed
        let features = FeatureSet.latest
        paper = PaperMarkupViewController(markup: PaperMarkup(bounds: CGRect(origin: .zero, size: size)), supportedFeatureSet: features)
        toolbar = MarkupToolbarViewController(supportedFeatureSet: features)
        window = PanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        prepareCanvas()
        prepareWindow()
        prepareInput()
        layOut()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(input)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            paper.view.layer?.backgroundColor = nil
            fit()
        }
    }

    static func flatten(_ image: CGImage, size: CGSize, markup: PaperMarkup) async -> Data? {
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: height))
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: CGFloat(image.width) / size.width, y: -height / size.height)
        await markup.draw(in: context, frame: CGRect(origin: .zero, size: size))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private func prepareCanvas() {
        let picture = NSImageView(frame: CGRect(origin: .zero, size: size))
        picture.image = NSImage(cgImage: image, size: size)
        picture.imageScaling = .scaleAxesIndependently
        paper.contentView = picture
        paper.zoomRange = 0.05...8
        toolbar.delegate = paper
        let pen = PKInkingTool(.pen, color: .systemRed, width: 5)
        toolbar.selectedDrawingTool = pen
        paper.drawingTool = pen
        toolbar.selectedIndirectPointerTouchMode = .drawing
        paper.indirectPointerTouchMode = .drawing
        paper.view.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(canvasResized), name: NSView.frameDidChangeNotification, object: paper.view)
    }

    @objc private func canvasResized() {
        if let fitted, abs(paper.scrollConfiguration.zoomScale - fitted) > 0.001 { return }
        fit()
    }

    private func fit() {
        let view = paper.view.bounds.size
        guard view.width > 0, view.height > 0 else { return }
        paper.scrollConfiguration.zoomScale = min(view.width / size.width, view.height / size.height)
        paper.setContentVisibleFrame(CGRect(origin: .zero, size: size), animated: false)
        fitted = paper.scrollConfiguration.zoomScale
    }

    private func prepareWindow() {
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 560)
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.paste = { [unowned self] in paste() }
        window.submit = { [unowned self] in submit() }
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        doneItem.title = "Done"
        doneItem.isBordered = true
        doneItem.style = .prominent
        doneItem.target = self
        doneItem.action = #selector(submit)
        doneItem.autovalidates = false
    }

    private func prepareInput() {
        input.delegate = self
        input.isRichText = false
        input.allowsUndo = true
        input.drawsBackground = false
        input.font = .systemFont(ofSize: 14)
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.textContainerInset = NSSize(width: 0, height: 4)
        clipButton.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Прикрепить файл")
        clipButton.symbolConfiguration = .init(pointSize: 16, weight: .regular)
        clipButton.isBordered = false
        clipButton.target = self
        clipButton.action = #selector(pick)
        chips.orientation = .horizontal
        chips.spacing = 10
        failure.textColor = .systemRed
        failure.isHidden = true
    }

    private func layOut() {
        let background = DropView()
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        background.dropped = { [unowned self] in add($0) }
        let root = NSViewController()
        root.view = background
        root.addChild(paper)
        root.addChild(toolbar)

        let shadow = NSView()
        shadow.wantsLayer = true
        shadow.shadow = NSShadow()
        shadow.shadow?.shadowBlurRadius = 14
        shadow.shadow?.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadow?.shadowColor = .black.withAlphaComponent(0.28)
        let rounded = NSView()
        rounded.wantsLayer = true
        rounded.layer?.cornerRadius = 10
        rounded.layer?.masksToBounds = true
        let area = NSView()

        let composer = NSBox()
        composer.boxType = .custom
        composer.titlePosition = .noTitle
        composer.cornerRadius = 12
        composer.borderWidth = 0.5
        composer.borderColor = .separatorColor
        composer.fillColor = .quaternarySystemFill
        composer.contentViewMargins = .zero

        let textScroll = NSScrollView()
        textScroll.documentView = input
        textScroll.drawsBackground = false
        textScroll.hasVerticalScroller = true
        textScroll.autohidesScrollers = true
        chipScroll.documentView = chips
        chipScroll.drawsBackground = false
        chipScroll.hasHorizontalScroller = true
        chipScroll.autohidesScrollers = true
        chipScroll.isHidden = true
        let column = NSStackView(views: [chipScroll, textScroll])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 6
        let row = NSStackView(views: [clipButton, column])
        row.spacing = 10
        let bottom = NSStackView(views: [failure, composer])
        bottom.orientation = .vertical
        bottom.alignment = .leading
        bottom.spacing = 8

        let content = composer.contentView!
        for (view, parent) in [(area, background), (bottom, background), (shadow, area), (rounded, shadow), (paper.view, rounded), (row, content)] as [(NSView, NSView)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(view)
        }
        chips.translatesAutoresizingMaskIntoConstraints = false
        let fillWidth = shadow.widthAnchor.constraint(equalTo: area.widthAnchor)
        let fillHeight = shadow.heightAnchor.constraint(equalTo: area.heightAnchor)
        fillWidth.priority = .init(490)
        fillHeight.priority = .init(490)
        inputHeight = textScroll.heightAnchor.constraint(equalToConstant: 44)
        NSLayoutConstraint.activate([
            background.widthAnchor.constraint(greaterThanOrEqualToConstant: 720),
            background.heightAnchor.constraint(greaterThanOrEqualToConstant: 560),
            area.topAnchor.constraint(equalTo: background.safeAreaLayoutGuide.topAnchor, constant: 12),
            area.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            area.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            bottom.topAnchor.constraint(equalTo: area.bottomAnchor, constant: 12),
            bottom.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
            composer.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            shadow.centerXAnchor.constraint(equalTo: area.centerXAnchor),
            shadow.centerYAnchor.constraint(equalTo: area.centerYAnchor),
            shadow.widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor),
            shadow.heightAnchor.constraint(lessThanOrEqualTo: area.heightAnchor),
            shadow.widthAnchor.constraint(equalTo: shadow.heightAnchor, multiplier: size.width / size.height),
            fillWidth, fillHeight,
            row.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
            textScroll.widthAnchor.constraint(equalTo: column.widthAnchor),
            chipScroll.widthAnchor.constraint(equalTo: column.widthAnchor),
            chipScroll.heightAnchor.constraint(equalToConstant: 50),
            chips.heightAnchor.constraint(equalTo: chipScroll.contentView.heightAnchor),
            chips.leadingAnchor.constraint(equalTo: chipScroll.contentView.leadingAnchor),
            chips.topAnchor.constraint(equalTo: chipScroll.contentView.topAnchor),
            inputHeight,
        ])
        for (view, parent) in [(rounded, shadow), (paper.view, rounded)] as [(NSView, NSView)] {
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: parent.topAnchor), view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: parent.leadingAnchor), view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            ])
        }

        window.contentViewController = root
        let bar = NSToolbar(identifier: "editor")
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.centeredItemIdentifiers = [Self.tools]
        window.toolbar = bar
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let scale = min(1, (screen.width * 0.8 - 32) / size.width, (screen.height * 0.8 - 170) / size.height)
        window.setContentSize(NSSize(width: max(720, size.width * scale + 32), height: max(560, size.height * scale + 170)))
        window.center()
    }

    private func paste() -> Bool {
        switch Attachments.paste(from: .general) {
        case .text, .nothing: return false
        case .files(let urls): add(urls)
        case .image(let png):
            guard phase == .editing else { return true }
            attachments.add(png: png)
            showChips()
        }
        return true
    }

    private func add(_ urls: [URL]) {
        guard phase == .editing else { return }
        var refusals: [String] = []
        for url in urls {
            do { try attachments.add(url) } catch { refusals.append(error.text) }
        }
        showChips()
        showFailure(refusals.joined(separator: "\n"))
    }

    private func showChips() {
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, file) in attachments.files.enumerated() {
            chips.addArrangedSubview(ChipView(file: file, index: index, target: self, action: #selector(removeChip)))
        }
        chipScroll.isHidden = attachments.files.isEmpty
    }

    @objc private func removeChip(_ button: NSButton) {
        guard phase == .editing else { return }
        attachments.remove(at: button.tag)
        showChips()
    }

    @objc private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] answer in
            if answer == .OK { self?.add(panel.urls) }
        }
    }

    @objc private func submit() {
        guard phase != .sending, window.attachedSheet == nil else { return }
        let recheck = phase == .unclear
        phase = .sending
        showFailure("")
        let text = input.string
        let files = attachments.files
        sending = Task {
            do {
                let current: Draft
                if recheck, let draft {
                    current = draft
                } else {
                    guard let markup = paper.markup, let png = await Self.flatten(image, size: size, markup: markup) else {
                        phase = .editing
                        showFailure("Снимок с пометками не собрался")
                        return
                    }
                    current = Draft(text: text, image: png, files: files)
                    draft = current
                }
                try await deliver(current, recheck)
                if !Task.isCancelled {
                    if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
                    finish()
                }
            } catch {
                if Task.isCancelled { return }
                fail(error, recheck: recheck)
            }
        }
    }

    private func fail(_ error: Error, recheck: Bool) {
        switch error as? Sender.Failure {
        case .tooLarge(let size, let limit):
            phase = .editing
            let format = ByteCountFormatStyle(style: .binary)
            showFailure("Репорт занимает \(Int64(size).formatted(format)), можно \(Int64(limit).formatted(format))")
        case .rejected(let code, let text):
            phase = .editing
            showFailure("Сервер отказал: \(code) \(text)")
        case .unclear(let text):
            phase = .unclear
            showFailure("Неизвестно, принят ли репорт (\(text)). Done проверит и при необходимости отправит еще раз.")
        case nil:
            phase = recheck ? .unclear : .editing
            showFailure(error.localizedDescription)
        }
    }

    private func showPhase() {
        let editable = phase == .editing
        if editable { draft = nil }
        input.isEditable = editable
        paper.isEditable = editable
        clipButton.isEnabled = editable
        window.locked = !editable
        doneItem.isEnabled = phase != .sending
        if phase == .sending { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func showFailure(_ text: String) {
        failure.stringValue = text
        failure.isHidden = text.isEmpty
    }

    private var isEmpty: Bool {
        input.string.isEmpty && attachments.files.isEmpty && (paper.markup?.subelements.isEmpty ?? true)
    }

    private func finish() {
        sending?.cancel()
        window.orderOut(nil)
        closed()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if window.attachedSheet != nil { return false }
        if isEmpty, phase == .editing {
            finish()
            return false
        }
        let alert = NSAlert()
        alert.messageText = "Отменить репорт?"
        alert.informativeText = phase == .editing ? "Снимок, пометки, текст и вложения пропадут." : "Сервер мог уже принять репорт, тогда issue появится без уведомления."
        alert.addButton(withTitle: "Отменить репорт").hasDestructiveAction = true
        alert.addButton(withTitle: "Продолжить").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] answer in
            if answer == .alertFirstButtonReturn { self?.finish() }
        }
        return false
    }

    func textDidChange(_ notification: Notification) {
        guard let manager = input.layoutManager, let container = input.textContainer else { return }
        manager.ensureLayout(for: container)
        inputHeight.constant = min(140, max(44, manager.usedRect(for: container).height + 8))
    }

    func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else { submit() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            window.performClose(nil)
            return true
        default:
            return false
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.tools, .flexibleSpace, Self.progress, Self.done]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ bar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if identifier == Self.done { return doneItem }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.view = identifier == Self.tools ? toolbar.view : spinner
        item.isBordered = false
        return item
    }
}

final class PanelWindow: NSWindow {
    var paste: () -> Bool = { false }
    var submit: () -> Void = {}
    var locked = false

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if locked, event.keyCode == 6, event.modifierFlags.intersection([.command, .option, .control]) == .command { return true }
        if attachedSheet == nil, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            if event.keyCode == 9, paste() { return true }
            if event.keyCode == 36 || event.keyCode == 76 {
                submit()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

final class InputView: NSTextView {
    override func updateDragTypeRegistration() {
        unregisterDraggedTypes()
    }
}

final class DropView: NSVisualEffectView {
    var dropped: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard case .files(let urls) = Attachments.paste(from: sender.draggingPasteboard) else { return false }
        dropped(urls)
        return true
    }
}

final class ChipView: NSView {
    init(file: Report.File, index: Int, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        let preview = NSImage(data: file.data)
        let icon = NSImageView(image: preview ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!)
        icon.imageScaling = .scaleProportionallyUpOrDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] { icon.setContentCompressionResistancePriority(.defaultLow, for: axis) }
        let label = NSTextField(labelWithString: file.name)
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        let body = NSStackView(views: preview == nil ? [icon, label] : [icon])
        body.spacing = 6
        body.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        body.wantsLayer = true
        body.layer?.cornerRadius = 8
        body.layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        body.toolTip = file.name
        let remove = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Убрать \(file.name)")!, target: target, action: action)
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.tag = index
        for view in [body, remove] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: preview == nil ? 18 : 48),
            icon.heightAnchor.constraint(equalToConstant: 30),
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 180),
            body.topAnchor.constraint(equalTo: topAnchor, constant: 6), body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor), body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            remove.topAnchor.constraint(equalTo: topAnchor), remove.trailingAnchor.constraint(equalTo: trailingAnchor),
            remove.widthAnchor.constraint(equalToConstant: 16), remove.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    required init?(coder: NSCoder) { nil }
}
