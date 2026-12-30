import AppKit
import SwiftUI
import VPNCore

/// The VPN panel, compact: a line per imported profile with its state and Connect or
/// Disconnect. The chevron opens the rest: each connection's address, time and traffic, the
/// server, Import… and the log. A problem or a sign-in waiting shows either way.
struct VPNPanel: View {
    @ObservedObject var vpn: VPNStore
    var now: Double
    @State private var showsLog = false
    /// The details are open; remembered.
    @AppStorage("vpn.panelDetails") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 8) {
                    content
                    if let working = vpn.working { Text(working).font(Typo.subtitle()).foregroundStyle(Palette.ink3) }
                    if let note = vpn.note {
                        Text(note).font(Typo.subtitle()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                NotchChevron(key: "vpn", open: expanded, help: expanded ? "Fewer details" : "Details, Import… and the log",
                             spoken: expanded ? "Fewer VPN details" : "More VPN details") {
                    withAnimation(Motion.reshape) {
                        expanded.toggle()
                        if !expanded { showsLog = false }
                    }
                }
                .padding(.vertical, 2)
            }
            if expanded, vpn.helper == .running {
                HStack(spacing: 8) {
                    if !vpn.profiles.isEmpty {
                        PanelButton(showsLog ? "Hide log" : "Log") {
                            showsLog.toggle()
                            if showsLog { vpn.loadLog() }
                        }
                    }
                    PanelButton("Import…") { vpn.importProfile() }
                    InfoMark(text: Self.about)
                }
                if showsLog { logView }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch vpn.helper {
        case .unknown:
            Text("—").font(Typo.title()).foregroundStyle(Palette.ink3)
        case .notInstalled:
            HStack(spacing: 8) {
                Text("The VPN helper is not installed. Setup installs it with your admin password, once.")
                    .font(Typo.subtitle()).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                PanelButton("Setup…") { SetupWindowController.shared.show(page: .vpn) }
            }
        case .notRunning:
            Text("The VPN helper does not answer. It restarts by itself; if it stays this way, Setup → VPN can install it again.")
                .font(Typo.subtitle()).foregroundStyle(Palette.waiting).fixedSize(horizontal: false, vertical: true)
        case .running:
            if let error = vpn.helperError {
                Text(error).font(Typo.subtitle()).foregroundStyle(Palette.failed)
            }
            if vpn.needsUpdate {
                HStack(spacing: 8) {
                    Text("A newer VPN helper comes with this version of AI Notch.").font(Typo.subtitle()).foregroundStyle(Palette.waiting)
                    Spacer(minLength: 6)
                    PanelButton("Update…") { vpn.install() }
                }
            }
            if vpn.status?.engine == false {
                Text("OpenVPN is missing beside the helper. Setup → VPN can install it again.").font(Typo.subtitle()).foregroundStyle(Palette.failed)
            }
            if vpn.profiles.isEmpty {
                HStack(spacing: 8) {
                    Text("No profiles yet.").font(Typo.title()).foregroundStyle(Palette.ink3)
                    Spacer(minLength: 6)
                    PanelButton("Import…") { vpn.importProfile() }
                }
            } else {
                VStack(alignment: .leading, spacing: expanded ? 4 : 0) {
                    ForEach(vpn.profiles) { profile in row(profile) }
                }
            }
            if vpn.session == nil, let end = vpn.status?.lastEnd, !end.byUser, let reason = end.reason {
                Text("\(vpn.profile(end.profileId)?.name ?? "VPN"): \(reason)")
                    .font(Typo.subtitle()).foregroundStyle(Palette.failed).lineLimit(expanded ? 3 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(reason)
            }
        }
    }

    private func row(_ profile: VPNProfileInfo) -> some View {
        let session = vpn.session?.profileId == profile.id ? vpn.session : nil
        // Closed, the second line only for what needs you: a problem, a sign-in.
        let showsDetail = expanded || session?.problem != nil || session?.prompt != nil
        return HStack(spacing: 8) {
            Image(systemName: session?.phase == .connected ? "lock.shield.fill" : "network")
                .font(Typo.subtitle()).frame(width: NotchSize.mark)
                .foregroundStyle(session.map { $0.phase == .connected ? Palette.done : Palette.waiting } ?? Palette.ink2)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(profile.name).font(Typo.title(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    if !showsDetail, let session {
                        Text(short(session)).font(Typo.subtitle(digits: true)).foregroundStyle(Palette.ink3).lineLimit(1)
                    }
                }
                if showsDetail {
                    Text(detail(profile, session)).font(Typo.subtitle(digits: true))
                        .foregroundStyle(session?.problem != nil ? Palette.failed : Palette.ink3)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 6)
            button(profile, session)
        }
        .frame(minHeight: 28)
        .help(session.map { detail(profile, $0) } ?? profile.servers.joined(separator: ", "))
    }

    /// Beside the name while the details are closed: how long it has been up, or its state.
    private func short(_ session: VPNSession) -> String {
        if session.phase == .connected, let since = session.connectedAt { return elapsed(now - since) }
        return session.phase.label + "…"
    }

    /// Under the name: the server when idle; the state, or address, time and traffic once connected.
    private func detail(_ profile: VPNProfileInfo, _ session: VPNSession?) -> String {
        guard let session else {
            let first = profile.servers.first ?? ""
            return profile.servers.count > 1 ? "\(first) +\(profile.servers.count - 1)" : first
        }
        if session.phase == .connected, let since = session.connectedAt {
            let address = session.localIP ?? session.localIPv6 ?? ""
            return [address, elapsed(now - since), "↓ \(VPNStore.bytes(session.bytesIn)) ↑ \(VPNStore.bytes(session.bytesOut))"]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let problem = session.problem { return problem }
        if let prompt = session.prompt {
            return prompt.kind == .webAuth ? "Finish signing in in your browser" : "Waiting for your sign-in"
        }
        return session.phase.label + "…"
    }

    @ViewBuilder private func button(_ profile: VPNProfileInfo, _ session: VPNSession?) -> some View {
        if let session {
            HStack(spacing: 6) {
                if let prompt = session.prompt {
                    PanelButton(prompt.kind == .webAuth ? "Open page" : "Sign in…") {
                        if prompt.kind == .webAuth, let text = prompt.url {
                            SafeLink.open(URL(string: text), for: .vpnSignIn)
                        } else {
                            VPNSignInController.shared.show(prompt: prompt, profile: profile, store: vpn)
                        }
                    }
                }
                PanelButton(session.phase == .exiting ? "Disconnecting…" : session.phase == .connected ? "Disconnect" : "Cancel", urgent: session.phase == .connected) {
                    vpn.disconnect()
                }
                .disabled(session.phase == .exiting)
            }
        } else {
            PanelButton("Connect") { vpn.connect(profile.id) }
                .disabled(vpn.status?.engine != true)
        }
    }

    private var logView: some View {
        ScrollView(.vertical) {
            Text(vpn.log.suffix(40).joined(separator: "\n"))
                .font(Typo.label(mono: true)).foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .frame(maxHeight: 120)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: NotchSize.control, style: .continuous).fill(Palette.inset))
    }

    static let about = "OpenVPN, run by AI Notch's helper (a launch daemon installed once with your admin password). Profiles are .ovpn files; each is checked when imported: nothing that runs a program, loads code or reads a file by path as root is let through, and certificates must be inline. Passwords are asked in a small window (the notch never takes typing) and, if you choose, kept in your login Keychain. Disconnect takes the routes and DNS back. A connection keeps running when the notch closes or AI Notch quits."
}
