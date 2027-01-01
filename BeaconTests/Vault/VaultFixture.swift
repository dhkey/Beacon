import AVFoundation
import AppKit
import Testing
@testable import Beacon

@MainActor
struct VaultFixture {
    let vault: Vault
    let pasteboard = NSPasteboard.withUniqueName()
    let keychain = InMemoryEncryptionKeychain()
    let directory: URL

    init() throws {
        directory = try temporaryDirectory()
        vault = .isolated(directory: directory, keychain: keychain, pasteboard: pasteboard)
    }

    func reopenedVault() -> Vault {
        .isolated(directory: directory, keychain: keychain, pasteboard: pasteboard)
    }

    func cleanUp() {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    func makeLauncher(named name: String = #function, workspace: Workspace = WorkspaceSpy()) -> LauncherModel {
        LauncherModel(defaults: isolatedDefaults(named: name), vault: vault, workspace: workspace)
    }

    func makeFile(named name: String, containing data: Data = Data("media".utf8)) throws -> URL {
        let url = directory.appending(path: name)
        try data.write(to: url)
        return url
    }

    func addFiles(named names: String...) async throws {
        for name in names {
            try await vault.add(makeFile(named: name, containing: Data(name.utf8)))
        }
    }

    func makeVideo(named name: String) async throws -> URL {
        let url = directory.appending(path: name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let size = (width: 160, height: 120)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var frame: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, nil, &frame)
        #expect(adaptor.append(try #require(frame), withPresentationTime: .zero))
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}

extension VaultFixture {
    var storeDirectory: URL {
        directory.appending(path: "Vault")
    }

    var savedFiles: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: storeDirectory, includingPropertiesForKeys: nil)) ?? []
    }

    var savedContents: [String: Data] {
        get throws {
            try Dictionary(
                uniqueKeysWithValues: savedFiles.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
    }

    var pastedFile: URL? {
        DraggedFiles.urls(on: pasteboard).first
    }
}
