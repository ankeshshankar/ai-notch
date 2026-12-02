import BoardCore
import Foundation

/// `AINotch --release-board-selfcheck`: the key round trip (a throwaway Keychain item), the two actions as
/// dry runs (nothing is sent), their confirm text, and the board's own sources without keys. Exits 1 on a failure.
enum ReleaseBoardSelfCheck {
    static func runIfAsked(_ arguments: [String]) {
        guard arguments.contains("--release-board-selfcheck") else { return }
        // The Keychain helpers run a process, which is not allowed on the main thread.
        let done = DispatchSemaphore(value: 0)
        Thread { run(); done.signal() }.start()
        done.wait()
    }

    private static func run() {
        var failures = 0, checks = 0
        func expect(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }

        let service = "ai-notch.selfcheck-\(UUID().uuidString.prefix(8))"
        expect(!ReleaseBoardStore.saveKey(service: service, secret: "has space"), "a key with a space is refused")
        expect(!ReleaseBoardStore.saveKey(service: service, secret: "has\"quote"), "a key with a quote is refused")
        expect(ReleaseBoardStore.saveKey(service: service, secret: "lin_api_TESTVALUE123"), "key saved")
        expect(KeychainItem.read(service: service)?.secret == "lin_api_TESTVALUE123", "key reads back")
        ReleaseBoardStore.deleteKey(service: service)
        expect(KeychainItem.read(service: service) == nil, "key removed")

        ReleaseBoardStore.forceDryRun = true
        ReleaseBoardStore.sent = []
        let rerun = BoardActions.Rerun(workspace: "ws", repo: "api", branch: "feat/x", custom: "eas-preview")
        let rollback = BoardActions.Rollback(channel: "production", branch: "production", fromGroup: "g2", toGroup: "g1")
        let group = DispatchGroup()
        group.enter()
        Task {
            let a = await ReleaseBoardStore.send(rerun)
            let b = await ReleaseBoardStore.send(rollback)
            if case .success = a {} else { failures += 1; print("FAIL rerun dry run answers success") }
            if case .success = b {} else { failures += 1; print("FAIL rollback dry run answers success") }
            group.leave()
        }
        group.wait()
        checks += 2
        let sent = ReleaseBoardStore.sent
        expect(sent.count == 2, "both dry runs recorded, nothing else (\(sent.count))")
        expect(sent.first?.hasPrefix("POST ") == true && sent.first?.contains("/repositories/ws/api/pipelines") == true, "rerun targets the repo's pipelines")
        expect(sent.first?.contains("feat\\/x") == true && sent.first?.contains("eas-preview") == true, "rerun names branch and custom pipeline")
        expect(sent.last?.contains("update:republish") == true && sent.last?.contains("g1") == true, "rollback republishes the previous group")
        expect(rerun.summary.contains("api") && rerun.summary.contains("feat/x"), "confirm text names repo and branch")
        expect(rollback.summary.contains("production") && rollback.summary.contains("g1"), "confirm text names channel and group")
        ReleaseBoardStore.forceDryRun = false

        let config = ReleaseBoardStore.config()
        expect(config.cluster.offFrom == "21:30" || !config.cluster.offFrom.isEmpty, "dev cluster config has a schedule")
        expect(ReleaseBoardStore.guessKind("/nonexistent") == .api, "a folder with no package.json is a backend")

        // Prod shows and rolls back production only, even when a dev update is newer.
        func eg(_ id: String, _ branch: String, _ at: Double, rollback: Bool = false) -> EASUpdateGroup {
            EASUpdateGroup(group: id, branch: branch, message: id, runtimeVersion: "1.8.0", platforms: ["ios"], createdAt: at, commit: nil, isRollback: rollback)
        }
        let mixed = [eg("dev-new", "development", 900), eg("p3", "production", 800), eg("pre", "preview", 700), eg("p2", "production", 500), eg("p1", "production", 100)]
        let channels = ["production": "production", "development": "development"]
        expect(ProductionUpdates.list(mixed, channels: channels).map(\.group) == ["p3", "p2", "p1"], "production list holds production updates only")
        expect(ProductionUpdates.latest(mixed, channels: channels)?.group == "p3", "latest production update skips a newer dev update")
        let target = ProductionUpdates.rollback(mixed, channels: channels)
        expect(target?.fromGroup == "p3" && target?.toGroup == "p2" && target?.channel == "production", "rollback goes from latest production to the one before")
        expect(ProductionUpdates.isLatest(mixed[1], in: mixed, channels: channels) && !ProductionUpdates.isLatest(mixed[0], in: mixed, channels: channels), "only the latest production row is marked latest")
        expect(ProductionUpdates.rollback([eg("dev-new", "development", 900), eg("dev-old", "development", 100)], channels: channels) == nil, "no production update, no rollback")
        expect(ProductionUpdates.rollback([eg("only", "production", 100)], channels: channels) == nil, "a single production update has nothing to go back to")


                expect(!ProductionUpdates.canRollBack(mixed[0], updates: mixed, channels: channels), "a dev update is never rolled back")
        expect(!ProductionUpdates.canRollBack(mixed[3], updates: mixed, channels: channels), "an older production update is not rolled back from")
        expect(ProductionUpdates.canRollBack(mixed[1], updates: mixed, channels: channels), "the latest production update can be rolled back")

        // The deploy verdict reads as a word, never as a dumped struct.
        let stats = VersionStats(hits: 500, errors: 2, p95: 0.2, minutes: 10)
        let same = DeployVerdict.make(version: "2", previous: "1", new: stats, old: stats)
        expect(DeployVerdictText.word(same, note: nil) == "Healthy", "an unchanged deploy reads Healthy (\(DeployVerdictText.word(same, note: nil)))")
        expect(DeployVerdictText.word(DeployVerdict.make(version: "2", previous: "1", new: VersionStats(hits: 1, errors: 0, p95: nil, minutes: 10), old: nil), note: nil) == "Checking", "too few requests reads Checking")
        expect(DeployVerdictText.word(nil, note: "no version tag") == "no version tag", "no verdict shows its note")
        expect(!DeployVerdictText.word(same, note: nil).contains("DeployVerdict"), "the verdict is not a struct dump")

        // The dev cluster is read from the probe; the clock only explains it.
        var cfg = DevClusterConfig(); cfg.enabled = true
        let noon = Date(timeIntervalSince1970: 1_765_000_000)
        expect(DevClusterReading.read(config: cfg, reachable: nil, at: noon).word == .unknown, "an unprobed cluster reads unknown")
        expect(DevClusterReading.read(config: cfg, reachable: true, at: noon).word == .on, "an answering cluster reads on")
        expect(DevClusterReading.read(config: cfg, reachable: false, at: noon).word == .off, "a silent cluster reads off")
        print("release-board-selfcheck: \(checks - failures)/\(checks) passed")
        exit(failures == 0 ? 0 : 1)
    }
}
