import BoardCore
import Foundation

/// Dev check, never the app: `AINotch --renewal-race <datadog|posthog|linear> <sign-out|sign-in|nothing> <folder>`.
/// Signs in, starts a renewal, and while the server holds the answer back signs out, signs in again or does nothing;
/// then the answer comes. Runs only against the stub of scripts/dev/test-renewal-race.py, which holds a renewal until
/// `<folder>/go` exists and says so with `<folder>/held`. Prints states in words, never a token.
enum RenewalRaceDev {
    private struct Subject {
        var signIn: () async -> Void
        var signOut: () async -> Void
        /// Any request's way to a token: renews first, as the token ends soon. True when it got one.
        var use: () async -> Bool
        var reload: () async -> Void
        var describe: () async -> String
    }

    static func runIfAsked(_ arguments: [String]) {
        guard let index = arguments.firstIndex(of: "--renewal-race") else { return }
        let rest = Array(arguments[(index + 1)...])
        guard rest.count == 3, let subject = subject(rest[0]), ["sign-out", "sign-in", "nothing"].contains(rest[1]) else {
            FileHandle.standardError.write(Data("usage: AINotch --renewal-race datadog|posthog|linear sign-out|sign-in|nothing <folder> (only with that service's stub)\n".utf8))
            exit(2)
        }
        let folder = URL(fileURLWithPath: rest[2])
        Task.detached {
            await subject.signIn()
            say("signed in: \(await subject.describe())")
            let renewal = Task { await subject.use() }
            await waitFor(folder.appendingPathComponent("held"))
            switch rest[1] {
            case "sign-out": await subject.signOut()
            case "sign-in": await subject.signIn()
            default: break
            }
            say("meanwhile: \(await subject.describe())")
            FileManager.default.createFile(atPath: folder.appendingPathComponent("go").path, contents: nil)
            say("the request got a token: \(await renewal.value)")
            say("after: \(await subject.describe())")
            await subject.reload()
            say("after a restart: \(await subject.describe())")
            exit(0)
        }
        RunLoop.main.run()
    }

    private static func subject(_ name: String) -> Subject? {
        switch name {
        case "datadog":
            guard DatadogOAuth.testDir != nil else { return nil }
            let auth = DatadogAuth.shared, site = DatadogConfig.domain("us3")
            return Subject(signIn: { await auth.signIn(site: site); while await auth.isSigningIn { try? await Task.sleep(for: .milliseconds(30)) } },
                           signOut: { await auth.signOut() },
                           use: { if case .bearer = await auth.credential(site: site) { true } else { false } },
                           reload: { await auth.reload() }, describe: { await auth.describe() })
        case "posthog":
            guard let host = PostHogEndpoint.stub, PostHogEndpoint.testDir != nil, let url = URL(string: host + "/api/users/@me/") else { return nil }
            let auth = PostHogAuth.shared
            return Subject(signIn: { await auth.signIn(host: host); while await auth.isSigningIn { try? await Task.sleep(for: .milliseconds(30)) } },
                           signOut: { await auth.signOut() }, use: { await auth.send(URLRequest(url: url), host: host).data != nil },
                           reload: { await auth.reload() }, describe: { await auth.describe() })
        case "linear":
            guard let host = LinearEndpoint.stub, LinearEndpoint.testDir != nil, let url = URL(string: host + "/mcp") else { return nil }
            let auth = LinearAuth.shared
            return Subject(signIn: { await auth.signIn(host: host); while await auth.isSigningIn { try? await Task.sleep(for: .milliseconds(30)) } },
                           signOut: { await auth.signOut() }, use: { await auth.send(URLRequest(url: url), host: host).data != nil },
                           reload: { await auth.reload() }, describe: { await auth.describe() })
        default: return nil
        }
    }

    private static func waitFor(_ file: URL) async {
        for _ in 0 ..< 400 where !FileManager.default.fileExists(atPath: file.path) { try? await Task.sleep(for: .milliseconds(25)) }
    }

    private static func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
}
