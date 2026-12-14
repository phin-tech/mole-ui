import XCTest
@testable import MoleKit

final class MoleKitTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json")))
    }

    func testDecodesRealOutput() throws {
        XCTAssertNotNil(try decodeMole(SystemStatus.self, from: fixture("status")).cpu?.usage)
        XCTAssertFalse(try decodeMole(History.self, from: fixture("history")).sessions.isEmpty)
        XCTAssertEqual(try decodeMole([InstalledApp].self, from: fixture("apps")).count, 2)
        XCTAssertFalse(try XCTUnwrap(decodeMole(DiskScan.self, from: fixture("analyze")).entries).isEmpty)
        XCTAssertEqual(try decodeMole(DiskScan.self, from: fixture("overview")).overview, true)
    }

    func testReport() {
        let report = Report(text: """
        Clean Your Mac
        ◎ System caches need sudo
        ➤ Browsers
          → Brave cache · 1.25GB dry
            ~/a · 1KB
          ✓ Nothing to clean
        ======
        Potential space: 1GB
        ======
        """)
        XCTAssertEqual(report.notes, ["System caches need sudo"])
        XCTAssertEqual(report.sections.map(\.title), ["Browsers"])
        XCTAssertEqual(report.sections[0].items[0].text, "Brave cache · 1.25GB")
        XCTAssertEqual(report.sections[0].items[0].details, ["~/a · 1KB"])
        XCTAssertEqual(report.summary, ["Potential space: 1GB"])
    }

    func testPurgePreview() {
        let items = PurgePreview.parse("✓ [DRY RUN] ~/a/build, 493.0MB\n✓ [DRY RUN] [cloud] ~/b, c/dist, 2KB\n◎ Could not inspect x; kept")
        XCTAssertEqual(items.map(\.path), ["~/a/build", "~/b, c/dist"])
        XCTAssertEqual(items.map(\.isCloud), [false, true])
    }

    func testUninstallRefusesTheWrongTwin() throws {
        let apps = try decodeMole([InstalledApp].self, from: fixture("apps"))
        let preview = "◎ Matched 1 app(s):\n1. Pages\n\nFiles to be removed:\n\n◎ Pages , 1MB\n  ✓ /Applications/Pages.app , 1MB\n"
        XCTAssertNoThrow(try UninstallPreview.verify(preview, apps: [apps[1]]))
        XCTAssertThrowsError(try UninstallPreview.verify(preview, apps: [apps[0]]))
        XCTAssertThrowsError(try UninstallPreview.verify(preview, apps: apps))
    }

    func testInstallerKeys() {
        XCTAssertEqual(InstallerDriver.keys(selecting: [0, 2]), [" ", "\u{1B}[B", "\u{1B}[B", " ", "\n"])
        XCTAssertEqual(InstallerDriver.keys(selecting: []), ["q"])
    }

    /// A stand-in `mo` that logs what it was told at the confirmation prompt.
    private func stub(listing: String) throws -> (mo: String, log: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let mo = dir.appendingPathComponent("mo"), log = dir.appendingPathComponent("answer")
        try """
        #!/bin/bash
        echo "Space Select | Enter Confirm | Q Quit"
        IFS= read -r -s -n1 a; IFS= read -r -s -n1 b
        echo "Files to be removed:"
        echo "  ✓ \(listing) , 1MB"
        echo
        printf "Delete 1 installers  Enter confirm, ESC cancel: "
        IFS= read -r -s -n1 c
        printf '%s' "${c:-ENTER}" > "\(log.path)"
        """.write(to: mo, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mo.path)
        return (mo.path, log)
    }

    func testInstallerConfirmsOnlyAMatchingList() async throws {
        let scanned = [RemovalEntry(name: "a.dmg", size: "1MB")]
        let good = try stub(listing: "a.dmg")
        _ = try await InstallerDriver.remove([0], from: scanned, mo: good.mo)
        XCTAssertEqual(try String(contentsOf: good.log), "ENTER")

        let changed = try stub(listing: "other.dmg")
        do {
            _ = try await InstallerDriver.remove([0], from: scanned, mo: changed.mo)
            XCTFail("expected a refusal")
        } catch {}
        XCTAssertEqual(try String(contentsOf: changed.log), "q")
    }
}

final class SizeTests: XCTestCase {
    func testSizes() {
        XCTAssertEqual(SizeText.bytes(in: "70 items, 9.09GB"), 9_090_000_000)
        XCTAssertEqual(SizeText.bytes(in: "0B"), 0)
        XCTAssertNil(SizeText.bytes(in: "N/A (Steam-managed)"))
        XCTAssertNil(SizeText.bytes(in: "would clean"))
    }

    func testDryRunsFreeNothing() throws {
        let json = #"{"sessions":[{"command":"clean-dry-run","size":"15GB"},{"command":"clean","size":"2GB"}]}"#
        let history = try decodeMole(History.self, from: Data(json.utf8))
        XCTAssertEqual(history.sessions.map(\.freedBytes), [0, 2_000_000_000])
    }

    func testLargestActions() {
        let report = Report(text: "➤ A\n  → small · 24KB dry\n  → Python cache · repo · 21 dirs, 4.5MB dry\n  → npm cache · would clean\n  ⊙ Docker · 14GB")
        XCTAssertEqual(report.largestActions.map(\.name), ["Python cache · repo", "small"])
    }
}

final class PurgeAndDockerTests: XCTestCase {
    func testPurgeKeysAndPaths() {
        XCTAssertEqual(PurgeDriver.keys(selecting: [1]), ["a", "i", "\u{1B}[B", " ", "\r"])
        let text = "Selected paths:\n  ~/a/build\n  [cloud] ~/b c/dist\n\n➤ Remove 2 artifacts  Enter confirm, ESC cancel: "
        XCTAssertEqual(PurgeDriver.selectedPaths(text), ["~/a/build", "~/b c/dist"])
    }

    func testDockerParsing() throws {
        let snapshot = try Docker.parse(detail: Data(#"""
        {"Images":[{"ID":"sha256:aa","Repository":"app","Tag":"dev","Size":"1.5GB","Containers":"1"},
                   {"ID":"sha256:bb","Repository":"<none>","Tag":"<none>","Size":"10kB","Containers":"0"}],
         "Containers":[{"ID":"c1","Names":"web","Image":"sha256:aa","State":"exited","Status":"Exited","Size":"2MB"},
                       {"ID":"c2","Names":"db","Image":"x","State":"paused","Status":"Paused","Size":"1MB"}],
         "Volumes":[{"Name":"pg","Links":"1","Size":"40MB"},{"Name":"old-db","Links":"0","Size":"30MB","Labels":"com.docker.compose.project=x"},
                    {"Name":"f00","Links":"0","Size":"1MB","Labels":"com.docker.volume.anonymous="}],"BuildCache":[]}
        """#.utf8))
        XCTAssertEqual(snapshot.items[.images]?.map(\.id), ["app:dev", "sha256:bb"])
        XCTAssertEqual(snapshot.items[.images]?.map(\.inUse), [true, false])
        XCTAssertEqual(snapshot.items[.containers]?.map(\.inUse), [false, true])
        XCTAssertEqual(snapshot.items[.containers]?.first?.detail, "Exited · app:dev")
        XCTAssertEqual(snapshot.items[.volumes]?.first?.inUse, true)
        XCTAssertEqual(snapshot.items[.volumes]?.filter(\.bulkSelectable).map(\.name), ["f00"])
        XCTAssertEqual(snapshot.items[.images]?.last?.bytes, 10_000)
    }

    func testDockerNeverForcesARemoval() {
        for kind in DockerKind.allCases {
            let arguments = Docker.removalArguments(kind, ids: ["x"], context: "orbstack")
            XCTAssertFalse(arguments.contains("-f") || arguments.contains("--force") || arguments.contains("-v"))
            XCTAssertEqual(arguments.prefix(2), ["--context", "orbstack"])
        }
    }
}

final class PurgeConfirmationTests: XCTestCase {
    func testPurgeConfirmsOnlyAMatchingList() async throws {
        let scanned = [PurgeCandidate(path: "~/a/build", size: "1MB", isCloud: false, isRecent: false)]
        for (listed, expected) in [("~/a/build", "ENTER"), ("~/other/build", "q")] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let mo = dir.appendingPathComponent("mo"), log = dir.appendingPathComponent("answer")
            try """
            #!/bin/bash
            [[ -t 0 ]] || exit 9
            echo "Space | Enter Confirm | Q Quit"
            # The terminal may deliver Enter as a newline, which read returns as empty.
            while IFS= read -r -s -n1 key; do [[ -z "$key" || "$key" == $'\\r' ]] && break; done
            echo "Selected paths:"
            echo "  \(listed)"
            echo
            printf "Remove 1 artifact  Enter confirm, ESC cancel: "
            IFS= read -r -s -n1 c
            [[ -z "$c" || "$c" == $'\\r' ]] && c=ENTER
            printf '%s' "$c" > "\(log.path)"
            """.write(to: mo, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mo.path)
            _ = try? await PurgeDriver.remove([0], from: scanned, mo: mo.path)
            XCTAssertEqual(try String(contentsOf: log), expected)
        }
    }
}

final class StallTests: XCTestCase {
    func testAStalledMoIsKilledAndCanBeCancelled() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let mo = dir.appendingPathComponent("mo")
        try "#!/bin/bash\necho 'Q Quit'\nexec sleep 30\n".write(to: mo, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mo.path)
        let purge = [PurgeCandidate(path: "~/a", size: "1MB", isCloud: false, isRecent: false)]
        let installers = [RemovalEntry(name: "a.dmg", size: "1MB")]
        let started = Date()
        do {
            _ = try await PurgeDriver.remove([0], from: purge, mo: mo.path, promptTimeout: .seconds(1))
            XCTFail("expected a timeout")
        } catch {}
        let task = Task { try await InstallerDriver.remove([0], from: installers, mo: mo.path) }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }
}

final class ProgressTests: XCTestCase {
    func testUnreadableFoldersAreCounted() {
        XCTAssertEqual(PurgeProgress.unreadableCount(in: "Purge\n◎ Could not inspect a; kept\n◎ Could not inspect b; kept\n"), 2)
        XCTAssertEqual(PurgeProgress.unreadableCount(in: "Purge\n"), 0)
    }
}
