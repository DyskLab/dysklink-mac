import AppKit
import SwiftUI

/// What this app is: its version, updates, ways to support it, and where to report a problem.
struct AboutView: View {
    var scrolls = true

    private static let donationURL = URL(string: "https://buymeacoffee.com/fannydevz")!
    private static let links: [(icon: String, title: String, detail: String, url: String)] = [
        ("person.crop.circle", "Fanny", "Author, fanny.dev", "https://fanny.dev"),
        ("laptopcomputer", "DyskLink for Mac", "Source code and releases", "https://github.com/DyskLab/dysklink-mac"),
        ("iphone.gen3", "DyskLink for Android", "Source code and releases", "https://github.com/DyskLab/dysklink-android"),
        ("pc", "DyskLink for Windows and Linux", "Source code and releases", "https://github.com/DyskLab/dysklink-desktop"),
    ]

    var body: some View {
        OptionalScroll(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 16) {
                identity
                updatesCard
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        actionRow("heart.fill", Theme.Tile.red, "Support DyskLink", "Donations help keep this project going.", "Buy me a coffee") {
                            NSWorkspace.shared.open(Self.donationURL)
                        }
                        Divider().overlay(Theme.stroke).padding(.leading, 58)
                        actionRow("exclamationmark.bubble.fill", Theme.Tile.blue, Support.reportTitle, Support.reportDetail, "Open WhatsApp") {
                            Support.shared.report(connectedPhones: Shared.model.connectedPhoneCount)
                        }
                        if Support.shared.openFailed { ReportFallback().padding(14) }
                    }
                }
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(Self.links.enumerated()), id: \.offset) { index, link in
                            linkRow(link.icon, link.title, link.detail, link.url)
                            if index < Self.links.count - 1 { Divider().overlay(Theme.stroke).padding(.leading, 58) }
                        }
                    }
                }
            }
            .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 28)
        }
    }

    /// The logo, the name, the version, and one line on what the app is, centred.
    private var identity: some View {
        VStack(spacing: 6) {
            LogoMark(size: 84)
            Text("DyskLink").font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.textPrimary).padding(.top, 8)
            Text("Your Android phone and this Mac, on one network.").font(.system(size: 13.5)).foregroundStyle(Theme.textSecondary)
            Text(versionText).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 11).padding(.vertical, 3).background(Theme.panelRaised, in: Capsule()).padding(.top, 4)
            Text("No cloud and no account: devices pair with a code and talk directly. By Fanny.")
                .font(.system(size: 12)).foregroundStyle(Theme.textFaint).multilineTextAlignment(.center).padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
    }

    /// An icon tile, a title and a line, and one button.
    private func actionRow(_ icon: String, _ color: Color, _ title: String, _ detail: String, _ button: String,
                           action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(button, action: action).buttonStyle(SecondaryButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private var versionText: String {
        let version = UpdateChecker.currentVersion ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return "Version \(version)" + (build.map { " (build \($0))" } ?? "")
    }

    private func linkRow(_ icon: String, _ title: String, _ detail: String, _ url: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Theme.Tile.gray, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture { if let link = URL(string: url) { NSWorkspace.shared.open(link) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }

    /// Connected phones whose DyskLink is older than the newest Android release.
    private var phonesBehind: [Peer] {
        Shared.model.peers.filter { $0.isConnected && !$0.isComputer && Shared.updates.isPhoneBehind(Shared.model.phoneAppVersion($0.id)) }
    }

    private func phoneUpdateText(_ peer: Peer) -> String {
        let latest = Shared.updates.latestPhone?.version
        guard let version = Shared.model.phoneAppVersion(peer.id) else {
            return "\(peer.name) has a DyskLink older than 0.2.0. Update it on the phone."
        }
        return "\(peer.name) has DyskLink \(version)" + (latest.map { ", and \($0) is out for the phone." } ?? ".")
    }

    private var updatesCard: some View {
        let updates = Shared.updates
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.mint)
                        .frame(width: 34, height: 34)
                        .background(Theme.mint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check for updates").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        Text("Once a day, reads the list of releases on GitHub and tells you when a new version is out. Nothing is downloaded until you choose Install or Download.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: Bindable(updates).checksAutomatically)
                        .labelsHidden().toggleStyle(.switch).tint(Theme.mint)
                }
                HStack(spacing: 10) {
                    Text("This is version \(UpdateChecker.currentVersion ?? "unknown").")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    if let release = updates.available {
                        Text("\(release.version) is available.").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
                    } else if let status = updates.status {
                        Text(status).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if updates.available != nil {
                        if updates.canInstall {
                            Button(updates.isInstalling ? "Installing…" : "Install and restart") { updates.install() }
                                .buttonStyle(PrimaryButtonStyle()).disabled(updates.isInstalling)
                            Button("Download") { updates.download() }.buttonStyle(SecondaryButtonStyle())
                        } else {
                            Button("Download") { updates.download() }.buttonStyle(PrimaryButtonStyle())
                        }
                        Button("Skip") { updates.skip() }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button(updates.isChecking ? "Checking…" : "Check now") { updates.check(manual: true) }
                        .buttonStyle(SecondaryButtonStyle()).disabled(updates.isChecking)
                }
                ForEach(phonesBehind) { peer in
                    Divider().overlay(Theme.stroke)
                    HStack(spacing: 10) {
                        Image(systemName: "iphone.gen3").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.amber)
                            .frame(width: 18)
                        Text(phoneUpdateText(peer)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Get it") { updates.openPhoneRelease() }.buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
    }
}
