import AppKit
import Testing
import UniformTypeIdentifiers
@testable import Beacon

@MainActor
struct VaultFileTests {

    @Test func imagesAndVideosAreReadWithAThumbnail() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let png = try ClipboardFixture.image(width: 400, height: 300)
        let image = try await VaultFile.read(fixture.makeFile(named: "Cat.party.png", containing: png))
        #expect(image.name == "Cat.party")
        #expect(image.type == .png)
        #expect(image.data == png)
        #expect(NSImage(data: try #require(image.thumbnail)) != nil)

        let video = try await VaultFile.read(fixture.makeVideo(named: "Dance.mp4"))
        #expect(video.type == .mpeg4Movie)
        #expect(NSImage(data: try #require(video.thumbnail)) != nil)

        let audio = try await VaultFile.read(fixture.makeFile(named: "Song.mp3"))
        #expect(audio.type == .mp3)
        #expect(audio.thumbnail == nil)
    }

    @Test func onlyRegularMediaFilesAreAccepted() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let image = try fixture.makeFile(named: "Image.png")
        let link = fixture.directory.appending(path: "Link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        let folder = fixture.directory.appending(path: "Folder.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = try fixture.makeFile(named: "Text.txt")

        #expect(VaultFile.isMedia(image))
        for url in [link, folder, text] {
            #expect(!VaultFile.isMedia(url))
            await #expect(throws: VaultFile.Failure.notMedia) { try await VaultFile.read(url) }
        }
        #expect(!VaultFile.isMedia(fixture.directory.appending(path: "Missing.png")))
    }

    @Test func filesOverTheSizeLimitAreRejected() async throws {
        let fixture = try VaultFixture()
        defer { fixture.cleanUp() }
        let url = try fixture.makeFile(named: "Film.mov")
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(VaultFile.maximumByteCount))
        #expect(try await VaultFile.read(url).data.count == VaultFile.maximumByteCount)
        try handle.truncate(atOffset: UInt64(VaultFile.maximumByteCount + 1))
        try handle.close()
        let oversizedURL = URL(filePath: url.path)
        #expect(VaultFile.isMedia(oversizedURL))
        await #expect(throws: VaultFile.Failure.tooLarge) { try await VaultFile.read(oversizedURL) }
    }
}
