import Foundation
import Testing
@testable import TelegramSticker

@MainActor
struct LibraryTests {
    private func fixture() throws -> (LibraryReader, [LocalStickerInput]) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let inputs = try Sticker.all.map {
            LocalStickerInput(id: $0.id, name: $0.name, url: try #require($0.fileURL()))
        }
        return (LibraryReader(root: root), inputs)
    }

    @Test func installPublishesWholePackAndRestartReadsSameRevision() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader, publish: { data, url in
            // Files have moved into place, but the reader must still see an empty library.
            #expect(try reader.snapshot().packs.isEmpty)
            try data.write(to: url, options: .atomic)
        })
        try await writer.install(id: "first", title: "첫 팩", stickers: inputs)
        let result = try reader.snapshot()
        #expect(result.packs.count == 1)
        #expect(result.packs[0].stickers.count == 3)
        for (record, input) in zip(result.packs[0].stickers, inputs) {
            #expect(try Data(contentsOf: reader.file(record.pngPath)) == Data(contentsOf: input.url))
            #expect(try PNGValidation.isValid(Data(contentsOf: reader.file(record.thumbnailPath))))
            #expect(record.sha256.count == 64)
        }
        let restarted = LibraryReader(root: reader.root)
        #expect(try restarted.snapshot().revision == result.revision)
    }

    @Test func failedPublicationAndInvalidPNGPreserveExistingLibrary() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "first", title: "첫 팩", stickers: inputs)
        let before = try Data(contentsOf: reader.file("index.json"))
        let failing = LibraryWriter(reader: reader, publish: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        await #expect(throws: CocoaError.self) { try await failing.install(id: "second", title: "실패", stickers: inputs) }
        let invalid = reader.root.appendingPathComponent("broken.png")
        try Data("broken".utf8).write(to: invalid)
        await #expect(throws: LibraryError.self) {
            try await writer.install(id: "broken", title: "손상", stickers: [.init(id: "bad", name: "손상", url: invalid)])
        }
        #expect(try Data(contentsOf: reader.file("index.json")) == before)
        #expect(try reader.snapshot().packs.map(\.id) == ["first"])
    }

    @Test func fullLibraryRejectsAnotherPackAndStaysReadable() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "first", title: "첫 팩", stickers: inputs)
        var index = try reader.index()
        for number in 1..<LibraryReader.maximumPacks {
            index.packs.append(PackReference(id: "pack-\(number)", manifestPath: "packs/pack-\(number)/revision/manifest.json"))
        }
        try JSONEncoder().encode(index).write(to: reader.file("index.json"), options: .atomic)
        await #expect(throws: LibraryError.tooManyPacks) { try await writer.install(id: "extra", title: "초과", stickers: inputs) }
        #expect(try reader.index().packs.count == LibraryReader.maximumPacks)
        // One pack can be read or changed without touching the unreadable others.
        #expect(try reader.pack(id: "first")?.title == "첫 팩")
        #expect(try reader.pack(id: "extra") == nil)
        #expect(throws: LibraryError.self) { try reader.pack(id: "pack-1") }
    }

    @Test func duplicateConcurrentInstallCannotCreateTwoPacks() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        async let first: Void? = try? writer.install(id: "same", title: "하나", stickers: inputs)
        async let second: Void? = try? writer.install(id: "same", title: "하나", stickers: inputs)
        _ = await (first, second)
        #expect(try reader.snapshot().packs.count == 1)
    }

    @Test func retryPublicationPreservesOldRevisionOnFailureAndPackPositionOnSuccess() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        let id = "telegram-testpack"
        try await writer.install(id: id, title: "일부 설치", stickers: Array(inputs.prefix(1)), originalCount: 3,
            telegramName: "testpack", pendingStickerIDs: Array(inputs.dropFirst().map(\.id)))
        try await writer.install(id: "other", title: "다른 팩", stickers: inputs)
        try await writer.reorder(ids: ["other", id])
        let previous = try #require(reader.snapshot().packs.first { $0.id == id })
        let index = try Data(contentsOf: reader.file("index.json"))
        let failing = LibraryWriter(reader: reader, publish: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        await #expect(throws: CocoaError.self) {
            try await failing.install(id: id, title: "완료", stickers: inputs, originalCount: 3,
                telegramName: "testpack", pendingStickerIDs: [], replacingRevision: previous.revision)
        }
        #expect(try Data(contentsOf: reader.file("index.json")) == index)
        #expect(try reader.snapshot().packs.last?.pendingStickerIDs?.count == 2)
        await #expect(throws: LibraryError.self) {
            try await writer.install(id: id, title: "잘못된 변경", stickers: inputs, originalCount: 3,
                telegramName: "testpack", pendingStickerIDs: [], replacingRevision: "stale")
        }
        try await writer.install(id: id, title: "완료", stickers: inputs, originalCount: 3,
            telegramName: "testpack", pendingStickerIDs: [], replacingRevision: previous.revision)
        #expect(try reader.snapshot().packs.map(\.id) == ["other", id])
        #expect(try reader.snapshot().packs.last?.stickers.count == 3)
        #expect(try reader.snapshot().packs.last?.pendingStickerIDs == [])
        #expect(FileManager.default.fileExists(atPath: try reader.file(previous.stickers[0].pngPath).path))
        try await writer.delete(id: id)
        await #expect(throws: LibraryError.self) {
            try await writer.install(id: id, title: "삭제 후 재시도", stickers: inputs, originalCount: 3,
                telegramName: "testpack", pendingStickerIDs: [], replacingRevision: previous.revision)
        }
        #expect(try reader.snapshot().packs.map(\.id) == ["other"])
    }

    @Test func reorderDeleteAndStaleOrder() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        try await writer.reorder(ids: ["two", "one"])
        #expect(try reader.snapshot().packs.map(\.id) == ["two", "one"])
        let oldPath = try #require(reader.snapshot().packs.first?.stickers.first?.pngPath)
        try await writer.delete(id: "two")
        #expect(!FileManager.default.fileExists(atPath: try reader.file(oldPath).path))
        #expect(try reader.snapshot().packs.map(\.id) == ["one"])
        await #expect(throws: LibraryError.self) { try await writer.reorder(ids: ["two", "one"]) }
        try await writer.delete(id: "one")
        #expect(try reader.snapshot().packs.isEmpty)
    }

    /// Changes are exclusive in the whole process, and another test may be making one.
    private func libraryIsFree() async throws {
        while LibraryActivity.shared.isBusy { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// The list reloads after every change, which used to wipe the reason before anyone could read it.
    @Test func failedDeletionAndReorderReportTheReasonAndChangeNothing() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let model = LibraryModel(reader: reader, writer: LibraryWriter(reader: reader, publish: { _, _ in
            throw CocoaError(.fileWriteOutOfSpace)
        }))
        try await libraryIsFree()
        #expect(await model.delete(ids: ["one"]) != nil)
        try await libraryIsFree()
        let saving = model.move(from: [0], to: 2)
        #expect(model.packs.map(\.id) == ["two", "one"], "The dropped row must not wait for the file.")
        #expect(await saving?.value != nil)
        #expect(model.packs.map(\.id) == ["one", "two"])
        #expect(!model.isBusy)
    }

    /// The file still has the old order until the new one is saved, and the list may reload meanwhile.
    @Test func reloadWhileReorderingKeepsTheDroppedRow() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let model = LibraryModel(reader: reader, writer: LibraryWriter(reader: reader, publish: { data, url in
            Thread.sleep(forTimeInterval: 0.5)
            try data.write(to: url, options: .atomic)
        }))
        try await libraryIsFree()
        let saving = model.move(from: [0], to: 2)
        await model.refresh()
        #expect(model.packs.map(\.id) == ["two", "one"])
        #expect(await saving?.value == nil)
        #expect(model.packs.map(\.id) == ["two", "one"])
        #expect(try reader.snapshot().packs.map(\.id) == ["two", "one"])
    }

    /// A suggestion about downloaded stickers must not outlive them.
    @Test func modelKnowsWhichStickersAreStillInstalled() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let model = LibraryModel(reader: reader, writer: writer)
        let downloaded = Set(inputs.map { "one." + $0.id })
        #expect(model.hasStickers(downloaded))
        try await libraryIsFree()
        #expect(await model.delete(ids: ["one"]) == nil)
        #expect(!model.hasStickers(downloaded))
        #expect(model.hasStickers(["two." + inputs[0].id]))
    }

    /// Zooming keeps the sticker under the fingers in place, so it has to find the right one.
    @Test func gridFindsTheStickerAtAPoint() {
        let grid = StickerGridMetrics(columns: 4, cell: 98, spacing: 8, count: 58)
        let fifteenRows: CGFloat = 15 * 98 + 14 * 8
        #expect(grid.height == fifteenRows)
        #expect(grid.top(of: 3) == 0 && grid.top(of: 57) == 14 * 106)
        #expect(grid.index(nearest: CGPoint(x: 10, y: 10)) == 0)
        #expect(grid.index(nearest: CGPoint(x: 330, y: 110)) == 7)
        #expect(grid.index(nearest: CGPoint(x: 230, y: 14 * 106 + 5)) == 57)
        // Above, beside and below the stickers.
        #expect(grid.index(nearest: CGPoint(x: -20, y: -300)) == 0)
        #expect(grid.index(nearest: CGPoint(x: 500, y: 10)) == 3)
        #expect(grid.index(nearest: CGPoint(x: 10, y: 9_000)) == 57)
        #expect(StickerGridMetrics(columns: 4, cell: 98, spacing: 8, count: 0).index(nearest: CGPoint(x: 0, y: 0)) == nil)
    }

    @Test func malformedIndexAndNewSchemaDoNotEraseFiles() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "one", title: "하나", stickers: inputs)
        let image = try reader.file(#require(reader.snapshot().packs.first?.stickers.first?.pngPath))
        let validIndex = try reader.index()
        try Data("invalid json".utf8).write(to: reader.file("index.json"))
        #expect(throws: LibraryError.self) { try reader.snapshot() }
        await #expect(throws: LibraryError.self) { try await writer.recover() }
        #expect(FileManager.default.fileExists(atPath: image.path))
        var future = validIndex
        future.schemaVersion = 999
        try JSONEncoder().encode(future).write(to: reader.file("index.json"))
        #expect(throws: LibraryError.self) { try reader.snapshot() }
        await #expect(throws: LibraryError.self) { try await writer.delete(id: "one") }
        #expect(FileManager.default.fileExists(atPath: image.path))
    }

    @Test func unsafePathsAndSymlinksAreRejected() throws {
        let (reader, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        for path in ["../escape", "/absolute", "packs//image", "packs/./image", "packs/../../escape", "packs/evil\\name", "packs/null\0name"] {
            #expect(throws: LibraryError.self) { try reader.file(path) }
        }
        try FileManager.default.createSymbolicLink(at: reader.root.appendingPathComponent("linked"),
                                                  withDestinationURL: reader.root.deletingLastPathComponent())
        #expect(throws: LibraryError.self) { try reader.file("linked/image.png") }
    }

    @Test func symlinkedFilesAreRejectedAlsoAfterTheirFolderWasChecked() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "one", title: "하나", stickers: inputs)
        let pack = try #require(reader.snapshot().packs.first)
        let path = try #require(pack.stickers.last?.pngPath)
        let leaf = try reader.file(path)
        try FileManager.default.removeItem(at: leaf)
        try FileManager.default.createSymbolicLink(at: leaf, withDestinationURL: inputs[0].url)
        var checked = Set<String>()
        _ = try reader.file(pack.stickers[0].pngPath, checkedDirectories: &checked)
        #expect(throws: LibraryError.self) { try reader.file(path, checkedDirectories: &checked) }
        #expect(try LibraryContents(reader: reader, snapshot: reader.snapshot()).stickers["one"]?.last?.imageURL == nil)
        // The index names the manifests, so a link there stops the whole read.
        let manifest = try reader.file("packs/one/\(pack.revision)/manifest.json")
        let moved = reader.root.appendingPathComponent("moved.json")
        try FileManager.default.moveItem(at: manifest, to: moved)
        try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: moved)
        #expect(throws: LibraryError.self) { try reader.snapshot() }
    }

    @Test func missingManifestIsIsolatedAndMissingPNGDoesNotCrashReader() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let index = try reader.index()
        try FileManager.default.removeItem(at: reader.file(index.packs[0].manifestPath))
        let snapshot = try reader.snapshot()
        #expect(snapshot.packs.map(\.id) == ["two"])
        #expect(snapshot.warnings.count == 1)
        let path = try #require(snapshot.packs.first?.stickers.first?.pngPath)
        try FileManager.default.removeItem(at: reader.file(path))
        #expect(try reader.snapshot().packs.count == 1)
        #expect(StickerCopyService().copyPNG(at: try reader.file(path), isAllowed: true) == .fileUnavailable)
    }

    @Test func interruptedStagingAndOldOrphansAreCollectedWithoutDeletingPublishedPack() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "one", title: "하나", stickers: inputs)
        let stage = try reader.file("staging/interrupted")
        let orphan = try reader.file("packs/one/orphan")
        for url in [stage, orphan] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try await writer.recover(now: Date().addingTimeInterval(90_000))
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        let published = try #require(reader.snapshot().packs.first?.stickers.first?.pngPath)
        #expect(FileManager.default.fileExists(atPath: try reader.file(published).path))
    }

    @Test func clearingTheCacheWithoutAnIndexKeepsEveryPack() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        try await writer.install(id: "one", title: "하나", stickers: inputs)
        let image = try reader.file(#require(reader.snapshot().packs.first?.stickers.first?.pngPath))
        let stage = try reader.file("staging/interrupted")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: reader.file("index.json"))
        try await writer.clearDisposableData()
        try await writer.recover(now: .distantFuture)
        #expect(FileManager.default.fileExists(atPath: image.path))
        #expect(!FileManager.default.fileExists(atPath: stage.path))
        #expect(try reader.publishedIndex() == nil, "An empty index would make every pack look unused")
    }

    @Test func clearingTheCacheBeforeTheFirstInstallSucceeds() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try await LibraryWriter(reader: LibraryReader(root: root)).clearDisposableData()
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func clearingTheCacheKeepsADamagedPackAndRemovesUnusedRevisions() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["good", "damaged"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let before = try reader.index()
        let damaged = try reader.file(before.packs[1].manifestPath)
        try Data("broken".utf8).write(to: damaged)
        let unused = try reader.file("packs/good/unused")
        try FileManager.default.createDirectory(at: unused, withIntermediateDirectories: true)
        try await writer.clearDisposableData()
        #expect(!FileManager.default.fileExists(atPath: unused.path))
        #expect(FileManager.default.fileExists(atPath: damaged.path))
        let after = try reader.index()
        #expect(after.libraryRevision == before.libraryRevision && after.cacheGeneration != before.cacheGeneration)
        #expect(try reader.snapshot().packs.map(\.id) == ["good"])
    }

    @Test func deletingStickersFreesTheirSpaceAtOnce() async throws {
        let (reader, inputs) = try fixture()
        defer { try? FileManager.default.removeItem(at: reader.root) }
        let writer = LibraryWriter(reader: reader)
        for id in ["one", "two"] { try await writer.install(id: id, title: id, stickers: inputs) }
        let packs = try reader.snapshot().packs
        try await writer.deleteStickers(packID: "one", revision: packs[0].revision, ids: [inputs[0].id])
        let revisions = try FileManager.default.contentsOfDirectory(atPath: reader.file("packs/one").path)
        let current = try #require(reader.snapshot().packs.first)
        #expect(revisions == [current.revision] && current.revision != packs[0].revision)
        #expect(current.stickers.map(\.id) == inputs.dropFirst().map(\.id))
        for record in current.stickers {
            #expect(try PNGValidation.isValid(Data(contentsOf: reader.file(record.pngPath))))
        }
        #expect(try reader.snapshot().packs.last?.revision == packs[1].revision)
        #expect(FileManager.default.fileExists(atPath: try reader.file(packs[1].stickers[0].pngPath).path))
    }
}
