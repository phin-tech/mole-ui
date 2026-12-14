import XCTest
@testable import MoleKit

/// Runs against the installed `mo`, dry runs only. Opt in with MOLE_UI_LIVE=1.
final class LiveDryRunTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MOLE_UI_LIVE"] == "1", "set MOLE_UI_LIVE=1")
    }

    func testInstallerSelection() async throws {
        let scanned = try await InstallerDriver.scan()
        try XCTSkipIf(scanned.count < 3, "not enough installers on this Mac")
        let picked: Set<Int> = [1, scanned.count - 1]
        // remove() throws unless mo's confirmation list equals the picked rows.
        let output = try await InstallerDriver.remove(picked, from: scanned, dryRun: true)
        XCTAssertTrue(output.contains("Dry run"), output)
    }

    func testUninstallPreview() async throws {
        let data = try await MoleProcess(["uninstall", "--list"], mergeErrors: false).collect()
        let apps = try decodeMole([InstalledApp].self, from: data)
        let brew = apps.filter { $0.source == "Homebrew" }.prefix(2)
        try XCTSkipIf(brew.count < 2, "needs two Homebrew apps")
        let process = try MoleProcess(["uninstall", "--dry-run"] + brew.map(\.uninstallName))
        let stream = try process.start()
        process.send("y\n\n")
        process.closeInput()
        var out = Data()
        for await chunk in stream { out.append(chunk) }
        try UninstallPreview.verify(String(decoding: out, as: UTF8.self), apps: Array(brew))
    }
}

/// Read-only against the real tools, apart from mo's dry runs.
final class LivePurgeAndDockerTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MOLE_UI_LIVE"] == "1", "set MOLE_UI_LIVE=1")
    }

    func testPurgeSelection() async throws {
        let scanned = try await PurgeDriver.scan()
        try XCTSkipIf(scanned.count < 20, "not enough artifacts on this Mac")
        print("LIVE purge: \(scanned.count) found, \(scanned.filter(\.isRecent).count) recent")
        // One on the first page, one that needs scrolling, and a recent one.
        var picked: Set<Int> = [2, 17]
        if let recent = scanned.firstIndex(where: \.isRecent) { picked.insert(recent) }
        let output = try await PurgeDriver.remove(picked, from: scanned, dryRun: true)
        XCTAssertEqual(PurgeDriver.selectedPaths(output).count, picked.count)
    }

    func testDockerSnapshot() async throws {
        try XCTSkipIf(Docker.locate() == nil, "no docker")
        let context = try await Docker.contexts().current
        let snapshot = try await Docker.snapshot(context: context)
        XCTAssertEqual(snapshot.usage.count, 4)
        print("LIVE docker \(context):", DockerKind.allCases.map { "\($0.rawValue) \(snapshot.items[$0]?.count ?? 0)" })
    }
}
