import XCTest

@testable import SystemPulse

final class CPUUsageLogTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
    // 2026-11-05 10:00:00 UTC
    private let base = Date(timeIntervalSince1970: 1_793_872_800)

    private func stat(_ pid: pid_t, _ name: String, cpu: Double, path: String? = nil) -> ProcessStat {
        ProcessStat(
            id: pid, name: name, executablePath: path ?? "/bin/\(name)", bundlePath: nil, bundleIdentifier: nil,
            cpu: cpu, memory: 0, threadCount: 1, iconKey: name)
    }

    private func group(_ id: String, _ name: String, _ processes: [ProcessStat]) -> ProcessGroup {
        ProcessGroup(id: id, name: name, iconKey: nil, isSystemGroup: id == "system", processes: processes)
    }

    private var sampleGroups: [ProcessGroup] {
        [
            group(
                "/Applications/Browser.app", "Browser",
                [stat(1, "Browser", cpu: 10), stat(2, "Helper", cpu: 20, path: "/Applications/Browser.app/Helper")]),
            group("system", "System", [stat(3, "indexer", cpu: 5), stat(4, "idle", cpu: 0)]),
        ]
    }

    func testAveragesAreShareOfTotalCPUOverLoggedTime() throws {
        var log = CPUUsageLog(calendar: calendar)
        log.record(sampleGroups, interval: 15, at: base, isWarm: false)
        log.record([], interval: 15, at: base.addingTimeInterval(15), isWarm: false)

        let apps = log.summary(.apps, since: base.addingTimeInterval(-3600))
        XCTAssertEqual(apps.loggedSeconds, 30)
        XCTAssertEqual(apps.rows.map(\.name), ["Browser", "System"])
        XCTAssertEqual(try XCTUnwrap(apps.rows.first).averagePercent, 15, accuracy: 1e-9)  // 30% for half the time
        XCTAssertEqual(try XCTUnwrap(apps.rows.first).peakPercent, 30)
        XCTAssertNil(try XCTUnwrap(apps.rows.first).warmAveragePercent)

        let processes = log.summary(.processes, since: base.addingTimeInterval(-3600))
        XCTAssertEqual(processes.rows.map(\.name), ["Helper", "Browser", "indexer"], "idle processes are not logged")
    }

    func testSameExecutableMergesAcrossPIDs() {
        var log = CPUUsageLog(calendar: calendar)
        let helpers = group(
            "/Applications/Browser.app", "Browser",
            [
                stat(10, "Renderer", cpu: 4, path: "/Applications/Browser.app/Renderer"),
                stat(11, "Renderer", cpu: 6, path: "/Applications/Browser.app/Renderer"),
            ])
        log.record([helpers], interval: 10, at: base, isWarm: false)
        let rows = log.summary(.processes, since: base.addingTimeInterval(-60)).rows
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.averagePercent ?? 0, 10, accuracy: 1e-9)
    }

    func testWarmTimeIsTrackedSeparately() throws {
        var log = CPUUsageLog(calendar: calendar)
        log.record(sampleGroups, interval: 10, at: base, isWarm: true)
        log.record(
            [group("system", "System", [stat(3, "indexer", cpu: 50)])], interval: 30,
            at: base.addingTimeInterval(30), isWarm: false)
        let summary = log.summary(.apps, since: base.addingTimeInterval(-60))
        XCTAssertEqual(summary.warmSeconds, 10)
        XCTAssertEqual(summary.warmFraction, 0.25, accuracy: 1e-9)
        let browser = try XCTUnwrap(summary.rows.first { $0.name == "Browser" })
        XCTAssertEqual(try XCTUnwrap(browser.warmAveragePercent), 30, accuracy: 1e-9)
        let system = try XCTUnwrap(summary.rows.first { $0.name == "System" })
        XCTAssertEqual(try XCTUnwrap(system.warmAveragePercent), 5, accuracy: 1e-9)
    }

    func testInvalidIntervalsAreNotCredited() {
        var log = CPUUsageLog(calendar: calendar)
        for interval in [0, -5, CPUUsageLog.maximumSampleInterval + 1, .nan, .infinity] {
            log.record(sampleGroups, interval: interval, at: base, isWarm: false)
        }
        XCTAssertTrue(log.isEmpty)
    }

    func testRangeExcludesOlderHoursAndPruneDropsExpiredDays() {
        var log = CPUUsageLog(calendar: calendar)
        let old = base.addingTimeInterval(-40 * 86_400)
        log.record(sampleGroups, interval: 10, at: old, isWarm: false)
        log.record(sampleGroups, interval: 10, at: base.addingTimeInterval(-3 * 86_400), isWarm: false)
        log.record(sampleGroups, interval: 10, at: base, isWarm: false)
        XCTAssertEqual(log.summary(.apps, since: base.addingTimeInterval(-86_400)).loggedSeconds, 10)
        XCTAssertEqual(log.summary(.apps, since: base.addingTimeInterval(-7 * 86_400)).loggedSeconds, 20)
        let expired = log.prune(now: base)
        XCTAssertEqual(expired, [calendar.startOfDay(for: old)])
        XCTAssertEqual(log.buckets.count, 2)
    }

    func testFinishedHoursAreCompacted() {
        var log = CPUUsageLog(calendar: calendar)
        let many = (0..<(CPUUsageLog.entriesPerBucket + 20)).map {
            group("app\($0)", "App \($0)", [stat(pid_t($0 + 1), "p\($0)", cpu: Double($0 + 1))])
        }
        log.record(many, interval: 10, at: base, isWarm: false)
        XCTAssertEqual(log.buckets[base]?.apps.count, CPUUsageLog.entriesPerBucket + 20)
        log.record([], interval: 10, at: base.addingTimeInterval(3600), isWarm: false)
        XCTAssertEqual(log.buckets[base]?.apps.count, CPUUsageLog.entriesPerBucket)
        XCTAssertNotNil(log.buckets[base]?.apps["app59"], "the heaviest consumers are kept")
        XCTAssertNil(log.buckets[base]?.apps["app0"])
    }

    func testCSVQuotesAndNeutralizesFormulas() {
        XCTAssertEqual(CPUUsageLog.csvField("plain"), "plain")
        XCTAssertEqual(CPUUsageLog.csvField("a,b"), "\"a,b\"")
        XCTAssertEqual(CPUUsageLog.csvField("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CPUUsageLog.csvField("=HYPERLINK()"), "'=HYPERLINK()")
        var log = CPUUsageLog(calendar: calendar)
        log.record(sampleGroups, interval: 10, at: base, isWarm: false)
        let lines = log.csv().components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertTrue(lines[0].hasPrefix("hour_start,kind,name"))
        XCTAssertTrue(
            lines.contains { $0.hasPrefix("2026-11-05T10:00:00Z,app,Browser,/Applications/Browser.app,30.000") })
        XCTAssertTrue(lines.contains { $0.contains(",process,indexer,/bin/indexer,5.000") })
    }

    // MARK: Persistence

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CPUUsageLogTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor
    func testHistorySurvivesRestartAndIsMergedNotOverwritten() throws {
        let directory = try temporaryDirectory()
        let first = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        first.record(sampleGroups, interval: 10, at: base, isWarm: false)
        first.flush(now: base)

        let third = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        XCTAssertEqual(third.log.summary(.apps, since: base.addingTimeInterval(-60)).loggedSeconds, 10)
        third.record(sampleGroups, interval: 10, at: base.addingTimeInterval(30), isWarm: false)
        third.flush(now: base.addingTimeInterval(30))

        let reloaded = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        let summary = reloaded.log.summary(.apps, since: base.addingTimeInterval(-60))
        XCTAssertEqual(summary.loggedSeconds, 20)
        XCTAssertEqual(summary.rows.first?.averagePercent ?? 0, 30, accuracy: 1e-9)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files, ["cpu-usage-2026-11-05.json"])
    }

    @MainActor
    func testRecordingBeforeLoadDoesNotLoseEarlierDataOnFlush() throws {
        let directory = try temporaryDirectory()
        let first = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        first.record(sampleGroups, interval: 10, at: base, isWarm: false)
        first.flush(now: base)

        // A relaunch records before its background load finishes; flushing must keep both.
        let second = CPUUsageRecorder(directory: directory, calendar: calendar)
        XCTAssertFalse(second.isLoaded)
        second.record(sampleGroups, interval: 10, at: base.addingTimeInterval(10), isWarm: false)
        second.flush(now: base.addingTimeInterval(10))
        second.waitForPendingWrites()
        let reloaded = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        XCTAssertEqual(reloaded.log.summary(.apps, since: base.addingTimeInterval(-60)).loggedSeconds, 20)
    }

    @MainActor
    func testClearRemovesFilesAndExpiredDaysAreDeleted() throws {
        let directory = try temporaryDirectory()
        let recorder = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        recorder.record(sampleGroups, interval: 10, at: base.addingTimeInterval(-40 * 86_400), isWarm: false)
        recorder.flush(now: base.addingTimeInterval(-40 * 86_400))
        recorder.record(sampleGroups, interval: 10, at: base, isWarm: false)
        recorder.flush(now: base)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: directory.path), ["cpu-usage-2026-11-05.json"])

        recorder.clear(now: base)
        recorder.waitForPendingWrites()
        XCTAssertTrue(recorder.log.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    @MainActor
    func testCorruptFilesAreSkipped() throws {
        let directory = try temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("cpu-usage-2026-11-04.json"))
        let recorder = CPUUsageRecorder(directory: directory, calendar: calendar, loadImmediately: true)
        XCTAssertTrue(recorder.isLoaded)
        XCTAssertTrue(recorder.log.isEmpty)
    }

    // MARK: Store wiring

    @MainActor
    func testStoreLogsTimeBetweenAcceptedProcessPasses() throws {
        let fixture = try SettingsPreferencesFixture()
        let recorder = CPUUsageRecorder(directory: nil, calendar: calendar)
        let store = MonitorStore(
            usageRecorder: recorder, startPolling: false, preferences: fixture.makePreferences())
        store.applyProcesses(sampleGroups, at: base)
        XCTAssertTrue(recorder.log.isEmpty, "the first pass has no interval to credit")
        store.applyProcesses(sampleGroups, at: base.addingTimeInterval(15))
        let summary = recorder.log.summary(.apps, since: base.addingTimeInterval(-60))
        XCTAssertEqual(summary.loggedSeconds, 15)
        XCTAssertEqual(summary.rows.first?.name, "Browser")
    }

    @MainActor
    func testStoreRespectsPausedCPUHistoryPreference() throws {
        let fixture = try SettingsPreferencesFixture()
        let preferences = fixture.makePreferences()
        preferences.recordCPUHistory = false
        let recorder = CPUUsageRecorder(directory: nil, calendar: calendar)
        let store = MonitorStore(usageRecorder: recorder, startPolling: false, preferences: preferences)
        store.applyProcesses(sampleGroups, at: base)
        store.applyProcesses(sampleGroups, at: base.addingTimeInterval(15))
        XCTAssertTrue(recorder.log.isEmpty)
    }

    func testSameExecutableAcrossMultiplePIDsTracksCombinedPeak() throws {
        var log = CPUUsageLog(calendar: calendar)
        let helpers = group(
            "/Applications/Browser.app", "Browser",
            [
                stat(10, "Renderer", cpu: 14, path: "/Applications/Browser.app/Renderer"),
                stat(11, "Renderer", cpu: 16, path: "/Applications/Browser.app/Renderer"),
            ])
        log.record([helpers], interval: 10, at: base, isWarm: false)
        let row = try XCTUnwrap(log.summary(.processes, since: base.addingTimeInterval(-60)).rows.first)
        XCTAssertEqual(row.averagePercent, 30, accuracy: 1e-9)
        XCTAssertEqual(row.peakPercent, 30, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(row.peakPercent, row.averagePercent)
    }

    func testIntervalStraddlingHourBoundarySplitsProportionally() {
        var log = CPUUsageLog(calendar: calendar)
        // Interval [10:59:50Z, 11:00:05Z] straddles 11:00:00Z: 10s in 10:00 hour, 5s in 11:00 hour.
        let end = base.addingTimeInterval(3605)
        log.record(sampleGroups, interval: 15, at: end, isWarm: false)
        XCTAssertEqual(log.buckets[base]?.loggedSeconds ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(log.buckets[base.addingTimeInterval(3600)]?.loggedSeconds ?? 0, 5, accuracy: 1e-9)
    }

    func testThermalKnownCoverageIsTrackedSeparately() {
        var log = CPUUsageLog(calendar: calendar)
        log.record(sampleGroups, interval: 10, at: base, isWarm: true, thermalKnown: true)
        log.record(sampleGroups, interval: 30, at: base.addingTimeInterval(30), isWarm: false, thermalKnown: false)
        let summary = log.summary(.apps, since: base.addingTimeInterval(-60))
        XCTAssertEqual(summary.loggedSeconds, 40)
        XCTAssertEqual(summary.thermalKnownSeconds, 10)
        XCTAssertEqual(summary.warmSeconds, 10)
        XCTAssertEqual(summary.warmFraction, 0.25, accuracy: 1e-9)
    }

    func testCSVNeutralizesLeadingNewlineAndHandlesZeroLimit() {
        XCTAssertEqual(CPUUsageLog.csvField("\n=CMD()"), "\"'\n=CMD()\"")
        var log = CPUUsageLog(calendar: calendar)
        log.record(sampleGroups, interval: 10, at: base, isWarm: false)
        XCTAssertTrue(log.summary(.apps, since: base.addingTimeInterval(-60), limit: 0).rows.isEmpty)
    }

    @MainActor
    func testTimezoneChangeDoesNotDuplicateBucketsOrLeaveZombieFilesOnClear() throws {
        let directory = try temporaryDirectory()
        var ist = Calendar(identifier: .gregorian)
        ist.timeZone = TimeZone(secondsFromGMT: 19_800)!  // UTC+05:30
        var pdt = Calendar(identifier: .gregorian)
        pdt.timeZone = TimeZone(secondsFromGMT: -25_200)!  // UTC-07:00

        let first = CPUUsageRecorder(directory: directory, calendar: ist, loadImmediately: true)
        first.record(sampleGroups, interval: 15, at: base, isWarm: false)
        first.flush(now: base)

        let second = CPUUsageRecorder(directory: directory, calendar: pdt, loadImmediately: true)
        XCTAssertEqual(second.log.summary(.apps, since: base.addingTimeInterval(-3600)).loggedSeconds, 15)
        second.record(sampleGroups, interval: 15, at: base.addingTimeInterval(30), isWarm: false)
        second.flush(now: base.addingTimeInterval(30))

        let third = CPUUsageRecorder(directory: directory, calendar: ist, loadImmediately: true)
        XCTAssertEqual(third.log.summary(.apps, since: base.addingTimeInterval(-3600)).loggedSeconds, 30)
        let filesBeforeClear = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(filesBeforeClear, ["cpu-usage-2026-11-05.json"])

        let cleared = expectation(description: "clear completes")
        var didSucceed = false
        third.clear(now: base) { ok, _ in
            didSucceed = ok
            cleared.fulfill()
        }
        wait(for: [cleared], timeout: 5)
        XCTAssertTrue(didSucceed)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }
}
