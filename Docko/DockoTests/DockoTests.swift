//
//  DockoTests.swift
//  DockoTests
//
//  Created by Janice Wong on 12/25/26.
//

import AppKit
import Foundation
import Testing
@testable import Docko

@MainActor
struct DockoTests {
    private func makeTestEnvironment() throws -> (UserDefaults, URL, [StickerItem]) {
        let suiteName = "DockoTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let items = (0..<3).map { index in
            StickerItem(
                id: UUID(),
                fileName: "sticker-\(index).png",
                createdAt: Date().addingTimeInterval(TimeInterval(index))
            )
        }

        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()

        let tiff = image.tiffRepresentation!
        let bitmap = NSBitmapImageRep(data: tiff)!
        let png = bitmap.representation(using: .png, properties: [:])!

        for item in items {
            try png.write(to: tempDir.appendingPathComponent(item.fileName))
        }

        let metadata = try JSONEncoder().encode(items)
        try metadata.write(to: tempDir.appendingPathComponent("stickers.json"))

        return (defaults, tempDir, items)
    }

    @Test func schedulerSettingsPersist() throws {
        let (defaults, tempDir, _) = try makeTestEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StickerStore(userDefaults: defaults, storageDirectory: tempDir)
        #expect(store.isSchedulerEnabled == false)
        #expect(store.scheduleMode == .sequential)
        #expect(store.scheduleInterval == .fifteenMinutes)

        store.isSchedulerEnabled = true
        store.scheduleMode = .random
        store.scheduleInterval = .fiveMinutes

        let reloaded = StickerStore(userDefaults: defaults, storageDirectory: tempDir)
        #expect(reloaded.isSchedulerEnabled == true)
        #expect(reloaded.scheduleMode == .random)
        #expect(reloaded.scheduleInterval == .fiveMinutes)
    }

    @Test func sequentialSchedulerRotatesThroughStickers() throws {
        let (defaults, tempDir, items) = try makeTestEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StickerStore(userDefaults: defaults, storageDirectory: tempDir)
        store.scheduleMode = .sequential
        store.select(items[0])

        store.advanceScheduledSticker()
        #expect(store.selectedStickerID == items[1].id)

        store.advanceScheduledSticker()
        #expect(store.selectedStickerID == items[2].id)

        store.advanceScheduledSticker()
        #expect(store.selectedStickerID == items[0].id)
    }

    @Test func randomSchedulerSelectsDifferentSticker() throws {
        let (defaults, tempDir, items) = try makeTestEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StickerStore(userDefaults: defaults, storageDirectory: tempDir)
        store.scheduleMode = .random
        store.select(items[0])

        for _ in 0..<10 {
            let previous = store.selectedStickerID
            store.advanceScheduledSticker()
            #expect(store.selectedStickerID != nil)
            #expect(store.selectedStickerID != previous)
        }
    }

    @Test func schedulerNoOpsWithSingleSticker() throws {
        let (defaults, tempDir, items) = try makeTestEnvironment()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = StickerStore(userDefaults: defaults, storageDirectory: tempDir)
        store.delete(items[1])
        store.delete(items[2])
        store.select(items[0])

        store.scheduleMode = .random
        store.advanceScheduledSticker()
        #expect(store.selectedStickerID == items[0].id)
    }
}
