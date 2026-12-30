import Foundation
import NotchCore

/// Which commit is live on production, from Bitbucket's deployments API.
public enum BitbucketDeploys {
    /// `environments` is `GET .../environments/`, `deployments` is `GET .../deployments/?sort=-state.started_on`.
    /// The newest successful deployment to an environment of type Production gives the commit; nil when there is none.
    public static func productionCommit(environments: Data, deployments: Data) -> String? {
        productionDeploy(environments: environments, deployments: deployments)?.commit
    }

    /// The same deployment with when it finished (else started), in seconds; nil `at` when the answer carries no time.
    public static func productionDeploy(environments: Data, deployments: Data) -> (commit: String, at: Double?)? {
        guard let envs = (try? JSONSerialization.jsonObject(with: environments)) as? [String: Any],
              let envList = envs["values"] as? [[String: Any]] else { return nil }
        let production = Set(envList.compactMap { env -> String? in
            guard let type = (env["environment_type"] as? [String: Any])?["name"] as? String, type.lowercased() == "production" else { return nil }
            return env["uuid"] as? String
        })
        guard !production.isEmpty,
              let deps = (try? JSONSerialization.jsonObject(with: deployments)) as? [String: Any],
              let list = deps["values"] as? [[String: Any]] else { return nil }
        for dep in list {
            guard let env = (dep["environment"] as? [String: Any])?["uuid"] as? String, production.contains(env) else { continue }
            let state = dep["state"] as? [String: Any]
            let status = ((state?["status"] as? [String: Any])?["name"] as? String)?.uppercased()
            guard state?["name"] as? String == "COMPLETED", status == "SUCCESSFUL" else { continue }
            if let hash = ((dep["release"] as? [String: Any])?["commit"] as? [String: Any])?["hash"] as? String {
                return (hash, time((state?["completed_on"] as? String) ?? (state?["started_on"] as? String)))
            }
        }
        return nil
    }
}

private func time(_ text: String?) -> Double? { ISODate.seconds(text) }

/// What the app's production marker is: the newest of the latest production build's commit and the
/// latest update on the production channel's commit.
public enum AppMarker {
    public struct Candidate: Equatable, Sendable {
        public var commit: String
        public var at: Double
        public var label: String
        public init(commit: String, at: Double, label: String) { self.commit = commit; self.at = at; self.label = label }
    }
    public static func newest(_ candidates: [Candidate]) -> Candidate? { candidates.max { $0.at < $1.at } }
}
