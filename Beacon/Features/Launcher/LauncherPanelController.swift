import AppKit
import SwiftUI

extension Notification.Name {
    static let beaconDidShow = Notification.Name("Beacon.didShow")
}

@MainActor
final class LauncherPanelController: NSWindowController, NSWindowDelegate {
    private let model: LauncherModel
    private let appearance: AppearanceSettings

    var onHide: (() -> Void)?

    init(model: LauncherModel, appearance: AppearanceSettings) {
        self.model = model
        self.appearance = appearance

        let launcherView = NSHostingView(rootView: LauncherView(model: model, appearance: appearance))
        let dropView = VaultDropView()
        let contentView = NSView(frame: NSRect(origin: .zero, size: LauncherView.size))
        for view in [launcherView, dropView] {
            view.frame = contentView.bounds
            view.autoresizingMask = [.width, .height]
            contentView.addSubview(view)
        }

        let panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: LauncherView.size))
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.contentView = contentView
        panel.setFrameAutosaveName("BeaconLauncherPanel")

        super.init(window: panel)
        panel.delegate = self
        dropView.onHoverChange = { [weak self] in self?.setReceivingMedia($0) }
        dropView.onDrop = { model.addToVault($0) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func toggle() {
        if window?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    func show() {
        guard let panel = window else { return }
        model.prepareForPresentation()
        panel.appearance = appearance.theme.appearance

        if !panel.isVisible {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .beaconDidShow, object: nil)
    }

    func hide() {
        window?.orderOut(nil)
        model.closeImagePreview()
        model.isReceivingMedia = false
        onHide?()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !model.isReceivingMedia else { return }
        hide()
    }

    /// The application that the media comes from can take the keyboard while it is dragged, which must not hide the
    /// panel before the drop.
    private func setReceivingMedia(_ isReceivingMedia: Bool) {
        guard isReceivingMedia != model.isReceivingMedia else { return }
        model.isReceivingMedia = isReceivingMedia
        if !isReceivingMedia {
            window?.makeKey()
        }
    }
}
