import AppKit
import Darwin
import Foundation
import XCTest

@testable import SystemPulse

final class BugFixRegressionTests: XCTestCase {
    // MARK: - Models & Formatting

    func testMemoryBreakdownZeroTotalIsNormalAndUnavailable() {
        let empty = MemoryBreakdown(app: 0, wired: 0, compressed: 0, cached: 0, free: 0, total: 0)
        XCTAssertFalse(empty.hasReading)
        XCTAssertEqual(empty.pressure, .normal)
        XCTAssertEqual(empty.usedPercent, 0)
        XCTAssertEqual(empty.used, 0)
    }

    func testByteFormatterBinaryDecimalAndSafeExtremes() {
        XCTAssertEqual(ByteFormatter.format(1_073_741_824), "1.00 GiB")
        XCTAssertEqual(ByteFormatter.formatStorage(1_000_000_000), "1.00 GB")
        XCTAssertEqual(ByteFormatter.formatBytes(.nan), "—")
        XCTAssertEqual(ByteFormatter.formatBytes(.infinity), "—")
        XCTAssertEqual(ByteFormatter.formatBytes(-.infinity), "—")
        XCTAssertEqual(ByteFormatter.formatBytes(-500), "—")
        XCTAssertEqual(ByteFormatter.formatRate(.nan), "0 B/s")
        XCTAssertEqual(ByteFormatter.formatRate(.infinity), "0 B/s")
        XCTAssertEqual(ByteFormatter.formatUptime(.nan), "0m")
        XCTAssertEqual(ByteFormatter.formatUptime(.infinity), "0m")
        XCTAssertEqual(ByteFormatter.formatUptime(-10), "0m")
    }

    func testProcessStatEqualityComparesAllFields() {
        let a = ProcessStat(
            id: 100, name: "App", executablePath: "/Applications/App.app/Contents/MacOS/App",
            bundlePath: "/Applications/App.app", bundleIdentifier: "com.example.app",
            cpu: 5.0, memory: 1024, threadCount: 2, iconKey: "k", startTime: 1000)
        let b = ProcessStat(
            id: 100, name: "App", executablePath: "/Applications/App.app/Contents/MacOS/App",
            bundlePath: "/Applications/App.app", bundleIdentifier: "com.example.app",
            cpu: 25.0, memory: 2048, threadCount: 2, iconKey: "k", startTime: 1000)
        XCTAssertNotEqual(a, b)
    }

    // MARK: - Process Identity & Metadata

    @MainActor
    func testProcessIdentityPreventsSignalingRecycledPID() {
        var signalCalls = 0
        let actions = ProcessActions(
            applicationRequest: { _, _ in nil },
            signalRequest: { _, _ in
                signalCalls += 1
                return 0
            },
            ownPID: 42,
            verifyIdentity: { identity in
                identity.startTime == 1_000
            })
        let stale = ProcessIdentity(pid: 200, startTime: 500)
        if case .failure(let error) = actions.request(identity: stale, force: true) {
            XCTAssertEqual(error, .staleTarget)
        } else {
            XCTFail("Expected staleTarget failure for mismatched process start time")
        }
        XCTAssertEqual(signalCalls, 0)

        let live = ProcessIdentity(pid: 200, startTime: 1_000)
        if case .failure(let error) = actions.request(identity: live, force: false) {
            XCTFail("Expected success for matching process identity, got \(error)")
        }
        XCTAssertEqual(signalCalls, 1)
    }

    func testNestedHelperAppBundleGroupsUnderOutermostApp() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemPulse-BundleTest-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let outerApp = root.appendingPathComponent("Browser.app", isDirectory: true)
        let helperApp = outerApp.appendingPathComponent(
            "Contents/Frameworks/Browser Helper (Renderer).app", isDirectory: true)
        let helperBin = helperApp.appendingPathComponent("Contents/MacOS/Browser Helper (Renderer)")
        try FileManager.default.createDirectory(
            at: helperBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: outerApp.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
        try Data().write(to: helperBin)

        let outerPlist: [String: Any] = [
            "CFBundleDisplayName": "Browser",
            "CFBundleIdentifier": "com.example.browser",
        ]
        try PropertyListSerialization.data(fromPropertyList: outerPlist, format: .xml, options: 0)
            .write(to: outerApp.appendingPathComponent("Contents/Info.plist"))

        let resolved = ProcessMetadataProvider.resolveBundleInfo(for: helperBin.path)
        XCTAssertEqual(resolved.bundlePath, outerApp.path)
        XCTAssertEqual(resolved.bundleIdentifier, "com.example.browser")
        XCTAssertEqual(resolved.displayName, "Browser")
    }

    // MARK: - Counter Rate Tracker & Disk I/O Per-Driver Accounting

    func testCounterRateTrackerMarksMeasuredIntervalOnlyAfterMatchedKey() {
        var tracker = CounterRateTracker()
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(tracker.apply(["en0": ByteCounters(first: 100, second: 50)], at: t0))
        XCTAssertFalse(tracker.hasMeasuredInterval)
        XCTAssertEqual(tracker.firstTotal, 0)

        // Unmatched key establishes a baseline without claiming a measured interval.
        XCTAssertFalse(tracker.apply(["en1": ByteCounters(first: 200, second: 100)], at: t0.addingTimeInterval(2)))
        XCTAssertFalse(tracker.hasMeasuredInterval)
        XCTAssertEqual(tracker.firstTotal, 0)

        XCTAssertTrue(tracker.apply(["en1": ByteCounters(first: 400, second: 200)], at: t0.addingTimeInterval(4)))
        XCTAssertTrue(tracker.hasMeasuredInterval)
        XCTAssertEqual(tracker.firstTotal, 200)
        XCTAssertEqual(tracker.firstRate, 100, accuracy: 1e-9)
    }

    @MainActor
    func testDiskIOPerDriverTrackingHandlesHotplugWithoutZeroingOrSpiking() throws {
        let fixture = try SettingsPreferencesFixture()
        let store = MonitorStore(startPolling: false, preferences: fixture.makePreferences())
        let t0 = Date(timeIntervalSince1970: 2_000)

        let snap1 = DiskIOSnapshot(
            bytesRead: 1000, bytesWritten: 500, timestamp: t0,
            driverCounters: [
                "d1": ByteCounters(first: 600, second: 300),
                "d2": ByteCounters(first: 400, second: 200),
            ],
            isAvailable: true)
        store.applyDiskIO(snap1)
        XCTAssertFalse(store.hasMeasuredDiskIOInterval)

        // Drive d2 disconnects; aggregate drops from 1000 to 900, but d1 grew by 300!
        let snap2 = DiskIOSnapshot(
            bytesRead: 900, bytesWritten: 450, timestamp: t0.addingTimeInterval(2),
            driverCounters: [
                "d1": ByteCounters(first: 900, second: 450)
            ],
            isAvailable: true)
        store.applyDiskIO(snap2)
        XCTAssertTrue(store.hasMeasuredDiskIOInterval)
        XCTAssertEqual(store.diskReadRate, 150, accuracy: 1e-9)
        XCTAssertEqual(store.diskWriteRate, 75, accuracy: 1e-9)
        XCTAssertEqual(store.sessionBytesRead, 300)
        XCTAssertEqual(store.sessionBytesWritten, 150)

        // Unavailable snapshot clears measured interval without fabricating zero rate into timeline.
        let snapUnavailable = DiskIOSnapshot(timestamp: t0.addingTimeInterval(4), isAvailable: false)
        store.applyDiskIO(snapUnavailable)
        XCTAssertFalse(store.hasMeasuredDiskIOInterval)
        XCTAssertEqual(store.diskReadTimeline.latestTimestamp, t0.addingTimeInterval(2))
    }

    // MARK: - Alerts, Clock Rollback & AppDelegate Delivery Gate

    func testAlertEngineCriticalThermalTitleAndClockRollbackClearsFutureCooldown() {
        let thermalCritical = AlertEvent(
            kind: .thermal, timestamp: Date(timeIntervalSince1970: 1_000), value: 3, threshold: 2, duration: 30)
        XCTAssertEqual(thermalCritical.title, "Critical thermal state")
        let thermalSerious = AlertEvent(
            kind: .thermal, timestamp: Date(timeIntervalSince1970: 1_000), value: 2, threshold: 2, duration: 30)
        XCTAssertEqual(thermalSerious.title, "Serious thermal state")

        let diskEvent = AlertEvent(
            kind: .diskAvailable, timestamp: Date(timeIntervalSince1970: 1_000),
            value: 5_000_000_000, threshold: 10_000_000_000, duration: 30)
        XCTAssertTrue(diskEvent.message.contains("5.0 GB"))
        XCTAssertTrue(diskEvent.message.contains("10.0 GB"))

        var engine = AlertEngine()
        let rule = AlertRule(kind: .cpuUsage, enabled: true, threshold: 80, duration: 30, cooldown: 900)
        let t0 = Date(timeIntervalSince1970: 10_000)
        var fired: [AlertEvent] = []
        for step in stride(from: 0, through: 30, by: 5) {
            fired.append(
                contentsOf: engine.evaluate(
                    [.cpuUsage: 90], at: t0.addingTimeInterval(Double(step)), rules: [rule], enabled: true))
        }
        XCTAssertEqual(fired.count, 1)

        // Recover at t0 + 35, then simulate a 1-hour wall-clock rollback.
        // The first sample at rolledBack rebases the clock and clears future cooldowns,
        // so the new 30-second window starts at +5s and completes at +35s.
        _ = engine.evaluate([.cpuUsage: 10], at: t0.addingTimeInterval(35), rules: [rule], enabled: true)
        let rolledBack = t0.addingTimeInterval(-3_600)
        var afterRollback: [AlertEvent] = []
        for step in stride(from: 0, through: 35, by: 5) {
            afterRollback.append(
                contentsOf: engine.evaluate(
                    [.cpuUsage: 95], at: rolledBack.addingTimeInterval(Double(step)), rules: [rule], enabled: true))
        }
        XCTAssertEqual(afterRollback.count, 1, "Future lastFired must not wedge alerts after clock rollback")
    }

    @MainActor
    func testAppDelegateAlertDeliveryPolicyRejectsSuspendedOrRevokedOrMutatedRules() throws {
        let fixture = try SettingsPreferencesFixture()
        let preferences = fixture.makePreferences()
        preferences.alertsEnabled = true
        let token = preferences.alertConfigurationToken(for: .cpuUsage)

        XCTAssertTrue(
            AppDelegate.shouldDeliverAlert(
                kind: .cpuUsage, preferences: preferences, expectedConfigToken: token,
                currentPermissionRevision: 1, expectedPermissionRevision: 1,
                currentNotificationRevision: 2, expectedNotificationRevision: 2))
        XCTAssertFalse(
            AppDelegate.shouldDeliverAlert(
                kind: .cpuUsage, preferences: preferences, expectedConfigToken: token,
                currentPermissionRevision: 2, expectedPermissionRevision: 1,
                currentNotificationRevision: 2, expectedNotificationRevision: 2))
        XCTAssertFalse(
            AppDelegate.shouldDeliverAlert(
                kind: .cpuUsage, preferences: preferences, expectedConfigToken: token,
                currentPermissionRevision: 1, expectedPermissionRevision: 1,
                currentNotificationRevision: 3, expectedNotificationRevision: 2))

        var rules = preferences.alertRules
        rules[0].threshold = 99
        preferences.alertRules = rules
        XCTAssertFalse(
            AppDelegate.shouldDeliverAlert(
                kind: .cpuUsage, preferences: preferences, expectedConfigToken: token,
                currentPermissionRevision: 1, expectedPermissionRevision: 1,
                currentNotificationRevision: 2, expectedNotificationRevision: 2))
    }

    // MARK: - Folder Inventory Relative Search

    func testFolderInventorySearchMatchesRelativePathsNotAncestorFolders() {
        let root = URL(fileURLWithPath: "/Users/alice/Projects/SpecialName")
        let entry = FolderInventoryEntry(
            url: root.appendingPathComponent("sub/notes.txt"),
            isDirectory: false, logicalBytes: 512, allocatedBytes: 4096, fileCount: 1)
        let inventory = FolderInventory(
            root: root, largestFiles: [entry], directories: [],
            observedFileCount: 1, omittedDirectoryCount: 0)
        XCTAssertEqual(inventory.rows(search: "sub/notes", filter: .all).count, 1)
        XCTAssertTrue(
            inventory.rows(search: "SpecialName", filter: .all).isEmpty,
            "Parent path components above the scanned root must not match every row")
    }

    // MARK: - Disk Scanner & FileIdentity TOCTOU Guard

    func testOrdinaryFileInCachesDoesNotBlockCleanupAndReplacementFailsFileIdentity() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemPulse-DiskTest-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }

        let caches = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let cacheDir = caches.appendingPathComponent("com.example.cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 8192).write(to: cacheDir.appendingPathComponent("blob.bin"))
        // Ordinary regular file sitting in ~/Library/Caches (like .DS_Store) must not be counted as skipped.
        try Data("meta".utf8).write(to: caches.appendingPathComponent(".DS_Store"))

        final class UpdateBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: DiskScanner.ScanUpdate?
            func set(_ update: DiskScanner.ScanUpdate) { lock.withLock { value = update } }
            func get() -> DiskScanner.ScanUpdate? { lock.withLock { value } }
        }
        let box = UpdateBox()
        DiskScanner.scan(home: home) { update in box.set(update) }

        let result = try XCTUnwrap(box.get())
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.skippedLocationCount, 0)
        let scannedItem = try XCTUnwrap(result.categories.flatMap(\.items).first { $0.path == cacheDir.path })
        XCTAssertNotNil(scannedItem.fileIdentity)
        XCTAssertTrue(DiskScanner.canDelete(scannedItem, home: home))

        // Replace directory at the same path with a newly created directory (new inode) -> must be rejected.
        try FileManager.default.removeItem(at: cacheDir)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        XCTAssertFalse(DiskScanner.canDelete(scannedItem, home: home))
    }

    @MainActor
    func testProductionSingleItemTrashRunsOffMainActorAndCallsCompletion() async throws {
        let fixture = try SettingsPreferencesFixture()
        let item = DiskItem(
            id: "/fixture/cache", name: "Fixture Cache", path: "/fixture/cache",
            bytes: 4096, fileCount: 2, isDirectory: true, categoryName: "Caches",
            safeToDelete: true, safetyNote: "Quit app before clearing.")
        let store = MonitorStore(
            startPolling: false,
            preferences: fixture.makePreferences(),
            cleanupTrashClient: .init(move: { _ in .movedToTrash }),
            cleanupEligibility: { $0.safeToDelete })
        store.lastScanComplete = true
        store.diskCategories = [
            DiskCategory(id: "caches", name: "Caches", icon: "folder", bytes: 4096, items: [item])
        ]
        let review = try XCTUnwrap(store.prepareDiskTrashReview(item))
        var completedResult: Bool?
        XCTAssertTrue(store.deleteDiskItem(review) { completedResult = $0 })
        await store.waitForCleanup()
        XCTAssertEqual(completedResult, true)
        XCTAssertTrue(store.diskCategories.isEmpty)
        XCTAssertFalse(store.isPerformingCleanup)
    }

    // MARK: - IconCache O(1) LRU Eviction

    func testIconCacheEvictsLeastRecentlyUsedAndPromotesHits() {
        let cache = IconCache(capacity: 2)
        let img1 = NSImage(size: NSSize(width: 16, height: 16))
        let img2 = NSImage(size: NSSize(width: 16, height: 16))
        let img3 = NSImage(size: NSSize(width: 16, height: 16))

        cache.set(img1, for: "a")
        cache.set(img2, for: "b")
        // Touch "a" so "b" becomes LRU.
        XCTAssertTrue(cache.get("a") === img1)
        // Insert "c" -> should evict "b", retaining "a".
        cache.set(img3, for: "c")

        XCTAssertEqual(cache.count, 2)
        XCTAssertTrue(cache.get("a") === img1)
        XCTAssertNil(cache.get("b"))
        XCTAssertTrue(cache.get("c") === img3)
    }
}
