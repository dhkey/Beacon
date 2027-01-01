import AppKit
import Testing
@testable import Beacon

@MainActor
struct VaultDropTests {
    private nonisolated static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    /// Replaces the address with the legacy type when it is read, as some applications do.
    private final class ReplacingProvider: NSObject, NSPasteboardItemDataProvider {
        let paths: [String]

        init(paths: [String]) {
            self.paths = paths
        }

        func pasteboard(
            _ pasteboard: NSPasteboard?,
            item: NSPasteboardItem,
            provideDataForType type: NSPasteboard.PasteboardType
        ) {
            pasteboard?.declareTypes([filenames], owner: nil)
            pasteboard?.setPropertyList(paths, forType: filenames)
        }
    }

    private final class DragStub: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        let draggingDestinationWindow: NSWindow? = nil
        let draggingSourceOperationMask = NSDragOperation.copy
        let draggingLocation = NSPoint.zero
        let draggedImageLocation = NSPoint.zero
        let draggedImage: NSImage? = nil
        let draggingSource: Any? = nil
        let draggingSequenceNumber = 0
        let springLoadingHighlight = NSSpringLoadingHighlight.none
        var draggingFormation = NSDraggingFormation.default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1

        @MainActor
        init(_ pasteboard: NSPasteboard) {
            draggingPasteboard = pasteboard
        }

        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(
            options: NSDraggingItemEnumerationOptions,
            for view: NSView?,
            classes: [AnyClass],
            searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}
    }

    @Test func filesAreReadFromBothKindsOfPasteboards() throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let file = URL(filePath: "/tmp/Cat party.mp4")
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([file as NSURL])
        #expect(DraggedFiles.urls(on: fixture.pasteboard) == [file])

        fixture.pasteboard.declareTypes([Self.filenames], owner: nil)
        fixture.pasteboard.setPropertyList([file.path], forType: Self.filenames)
        #expect(DraggedFiles.urls(on: fixture.pasteboard) == [file])

        let item = NSPasteboardItem()
        let provider = ReplacingProvider(paths: [file.path])
        item.setDataProvider(provider, forTypes: [.fileURL])
        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([item])
        #expect(DraggedFiles.urls(on: fixture.pasteboard) == [file])

        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([try #require(NSURL(string: "https://example.com/cat.png"))])
        #expect(DraggedFiles.urls(on: fixture.pasteboard).isEmpty)
    }

    @Test func onlyDragsWithMediaAreAccepted() throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let view = VaultDropView()
        var hoverChanges: [Bool] = []
        var droppedFiles: [URL] = []
        view.onHoverChange = { hoverChanges.append($0) }
        view.onDrop = { droppedFiles = $0 }
        let text = try fixture.makeFile(named: "Text.txt")
        let image = try fixture.makeFile(named: "Cat.png")
        let drag = DragStub(fixture.pasteboard)

        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([text as NSURL])
        #expect(view.draggingEntered(drag) == [])
        #expect(!view.performDragOperation(drag))
        #expect(hoverChanges.isEmpty)

        fixture.pasteboard.clearContents()
        fixture.pasteboard.writeObjects([text as NSURL, image as NSURL])
        #expect(view.draggingEntered(drag) == .copy)
        #expect(view.performDragOperation(drag))
        view.draggingEnded(drag)
        #expect(droppedFiles.map(\.lastPathComponent) == ["Text.txt", "Cat.png"])
        #expect(hoverChanges == [true, false])

        fixture.pasteboard.declareTypes([.fileURL], owner: nil)
        #expect(view.draggingEntered(drag) == .copy)
        #expect(!view.performDragOperation(drag))
    }

    @Test func panelTakesDropsAboveEverythingAndStaysOpenDuringThem() throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let model = fixture.makeLauncher()
        let controller = LauncherPanelController(
            model: model, appearance: AppearanceSettings(defaults: isolatedDefaults(named: #function)))
        var hideCount = 0
        controller.onHide = { hideCount += 1 }
        let content = try #require(controller.window?.contentView)
        let dropView = try #require(content.subviews.last as? VaultDropView)
        #expect(dropView.frame == content.bounds)
        #expect(content.hitTest(NSPoint(x: 100, y: 100)) !== dropView)
        #expect(content.hitTest(NSPoint(x: 100, y: 100)) != nil)

        dropView.onHoverChange?(true)
        #expect(model.isReceivingMedia)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(hideCount == 0)
        dropView.onHoverChange?(false)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        #expect(hideCount == 1)

        dropView.onHoverChange?(true)
        controller.hide()
        #expect(!model.isReceivingMedia)
    }

    @Test func panelControllerIsFreedAfterADrop() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let file = try fixture.makeFile(named: "Cat.png")
        weak var controller: LauncherPanelController?
        do {
            let temporary = LauncherPanelController(
                model: fixture.makeLauncher(),
                appearance: AppearanceSettings(defaults: isolatedDefaults(named: #function)))
            controller = temporary
            let dropView = try #require(temporary.window?.contentView?.subviews.last as? VaultDropView)
            dropView.onHoverChange?(true)
            dropView.onDrop?([file])
            dropView.onHoverChange?(false)
            try await waitUntil { fixture.vault.items.count == 1 }
            temporary.hide()
        }
        try await waitUntil { controller == nil }
    }

    /// Without the panel, because AppKit keeps the views of a closed one, and with them the model, for a while.
    @Test func launcherAndVaultAreFreedAfterADrop() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "Cat.png")
        try Data("media".utf8).write(to: file)
        weak var launcher: LauncherModel?
        weak var vault: Vault?
        do {
            let temporaryVault = Vault.isolated(directory: directory)
            let temporaryLauncher = LauncherModel(
                defaults: isolatedDefaults(named: #function), vault: temporaryVault)
            (vault, launcher) = (temporaryVault, temporaryLauncher)
            temporaryLauncher.addToVault([file])
            try await waitUntil { temporaryVault.items.count == 1 }
        }
        try await waitUntil { launcher == nil && vault == nil }
    }
}
