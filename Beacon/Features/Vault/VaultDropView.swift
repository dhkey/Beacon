import AppKit

/// Lies over the whole panel, because the text view of the search field would take the files as text. macOS looks for
/// the view that gets a drag without `hitTest`, so the views below still get the clicks.
final class VaultDropView: NSView {
    var onHoverChange: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(DraggedFiles.types)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let files = DraggedFiles.urls(on: sender.draggingPasteboard)
        // Some applications can tell the address of the file only once it is dropped.
        guard files.isEmpty || files.contains(where: VaultFile.isMedia) else { return [] }
        onHoverChange?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onHoverChange?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onHoverChange?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = DraggedFiles.urls(on: sender.draggingPasteboard)
        guard files.contains(where: VaultFile.isMedia) else { return false }
        onDrop?(files)
        return true
    }
}
