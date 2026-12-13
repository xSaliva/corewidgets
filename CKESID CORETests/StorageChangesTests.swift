import Foundation
import XCTest

final class StorageChangesTests: XCTestCase {
    func testDailyBaselineLatestPairAndBoundedRetention() throws {
        var history = VolumeChanges()
        let folder = UUID()
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let midnight = Calendar.current.startOfDay(for: time)
        for n in 0..<20 {
            history.append(.init(date: midnight.addingTimeInterval(Double(n)), free: Int64(1000 - n),
                                 folderBytes: [folder: Int64(n)]))
        }
        let daily = try XCTUnwrap(history.comparison(.today, now: midnight.addingTimeInterval(30)))
        XCTAssertEqual(daily.start.free - daily.end.free, 19)
        XCTAssertEqual(daily.end.folderBytes[folder], 19)
        let last = try XCTUnwrap(history.comparison(.last))
        XCTAssertEqual(last.start.free - last.end.free, 1)
        XCTAssertEqual(history.observations.count, 3)
        history.forget(folder)
        XCTAssertTrue(history.observations.allSatisfy { $0.folderBytes[folder] == nil })
        let restored = try JSONDecoder().decode(VolumeChanges.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(restored.observations, history.observations)
        history.append(.init(date: midnight.addingTimeInterval(9 * 86_400), free: 200, folderBytes: [:]))
        XCTAssertEqual(history.observations.count, 1)
        XCTAssertNil(history.comparison(.last))
    }

    func testActualFolderChangesAndScopeBoundaries() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try XCTUnwrap(WatchedFolderMeasure.allocatedBytes(folder))
        XCTAssertEqual(first, 0)
        let content = Data((0..<131_072).map { _ in UInt8.random(in: 0...255) })
        try content.write(to: folder.appending(path: "local.bin"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "alias"), withDestinationURL: folder)
        try content.write(to: folder.appending(path: ".hidden"))
        let second = try XCTUnwrap(WatchedFolderMeasure.allocatedBytes(folder))
        XCTAssertGreaterThan(second, first)
        try FileManager.default.removeItem(at: folder.appending(path: "local.bin"))
        XCTAssertEqual(try WatchedFolderMeasure.allocatedBytes(folder), first)
        XCTAssertNil(try WatchedFolderMeasure.allocatedBytes(folder, limit: 0))
        XCTAssertTrue(WatchedFolderMeasure.overlaps(folder, folder.appending(path: "child")))
        XCTAssertFalse(WatchedFolderMeasure.overlaps(folder, folder.appendingPathExtension("other")))
    }
}
