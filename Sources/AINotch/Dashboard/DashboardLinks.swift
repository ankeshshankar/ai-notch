import AppKit

/// The "Open in" menu: each source's own web page, from the config the app already reads. A
/// source with no configuration has no entry (no dead control).
enum DashboardLinks {
    struct Item: Identifiable {
        let title: String
        let url: URL
        let source: LinkSource
        var id: String { title }
    }

    @MainActor static var items: [Item] {
        var out: [Item] = []
        if let site = BuildsConfig.current?.datadog?.site, let url = URL(string: "https://\(DatadogConfig.webHost(site))/monitors/manage") {
            out.append(Item(title: "Datadog", url: url, source: .datadog))
        }
        if let eas = EASConfig.settings,
           let url = URL(string: "https://expo.dev/accounts/\(SafeLink.segment(eas.account))/projects/\(SafeLink.segment(eas.slug))") {
            out.append(Item(title: "EAS", url: url, source: .expo))
        }
        if let ws = BuildsConfig.current?.bitbucket?.workspace, let url = URL(string: "https://bitbucket.org/\(SafeLink.segment(ws))/workspace/pull-requests") {
            out.append(Item(title: "Bitbucket", url: url, source: .bitbucket))
        }
        let cfg = ReleaseBoardStore.config()
        if !cfg.posthogProd.isEmpty, let url = URL(string: "\(cfg.posthogHost)/project/\(SafeLink.segment(cfg.posthogProd))") {
            out.append(Item(title: "PostHog", url: url, source: .posthog))
        }
        return out
    }

    @MainActor static func open(_ item: Item) { SafeLink.open(item.url, for: item.source) }
}
