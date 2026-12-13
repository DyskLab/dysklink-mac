import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel
    var animated = true

    private var selected: Peer? { model.peers.first { $0.id == model.selectedPeerId } }

    var body: some View {
        ZStack {
            AuroraBackground()
            HStack(spacing: 0) {
                sidebar
                Rectangle().fill(Theme.stroke).frame(width: 1)
                // The top band holds the window buttons, so pages scroll below it instead of under them.
                VStack(spacing: 0) {
                    Color.clear.frame(height: 8)
                    // On a very wide window the pages stop growing, so lines of text stay readable.
                    detail.frame(maxWidth: 1100, maxHeight: .infinity).frame(maxWidth: .infinity).clipped()
                }
            }
            if let prompt = model.pairingPrompt {
                PairingOverlay(prompt: prompt, model: model)
            }
        }
        .toggleStyle(.dyskSwitch)
        .dyskAppearance()
        .frame(minWidth: 860, minHeight: 600)
        .dropDestination(for: URL.self) { urls, _ in model.sendDroppedFiles(urls) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                LogoMark()
                VStack(alignment: .leading, spacing: 2) {
                    Text("DyskLink").font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    serverStatus
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 16)
            OptionalScroll(enabled: animated) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.peers) { peer in
                        PeerRow(peer: peer, isSelected: peer.id == model.selectedPeerId,
                                alerts: peer.isConnected ? model.phone(peer.id).notifications.count : 0)
                            .onTapGesture {
                                model.selectedPeerId = peer.id
                                leaveTools()
                            }
                    }
                    if model.peers.isEmpty {
                        Text("No devices yet")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.textFaint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2).padding(.leading, 6)
                    }
                    if let peer = selected, peer.isPaired, !peer.isComputer {
                        VStack(spacing: 1) {
                            ForEach(PeerTab.allCases) { tab in
                                NavRow(icon: tab.sidebarIcon, title: tab.title, tile: tab.tile,
                                       isOn: !leavesPeer && model.peerTab == tab,
                                       count: tab == .notifications ? model.phone(peer.id).notifications.count : 0) {
                                    leaveTools()
                                    model.peerTab = tab
                                }
                            }
                        }
                        .padding(.top, 10)
                    }
                }
            }
            Spacer(minLength: 8)
            VStack(spacing: 1) {
                NavRow(icon: "lock.shield.fill", title: "Authenticator", tile: Theme.Tile.orange, isOn: model.showsAuthenticator) {
                    open { model.showsAuthenticator = true }
                }
                NavRow(icon: "sparkles", title: "Mac care", tile: Theme.Tile.teal, isOn: model.showsCare) {
                    open { model.showsCare = true }
                }
                NavRow(icon: "clock.arrow.circlepath", title: "File history", tile: Theme.Tile.gray, isOn: model.showsHistory) {
                    open { model.showsHistory = true }
                }
                NavRow(icon: "slider.horizontal.3", title: "Advanced", tile: Theme.Tile.gray, isOn: model.showsTools) {
                    open { model.showsTools = true }
                    if Shared.tools.isMonitorOn { Shared.tools.monitor.refresh() }
                }
                // A new version, or a phone that is behind, shows as a badge: the About page has the update.
                NavRow(icon: "info.circle.fill", title: "About", tile: Theme.Tile.gray, isOn: model.showsAbout,
                       badge: hasUpdate ? "Update" : nil) {
                    open { model.showsAbout = true }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 14)
        .frame(width: 262)
        .background(Theme.sidebar)
    }

    private var leavesPeer: Bool {
        model.showsTools || model.showsCare || model.showsAuthenticator || model.showsHistory || model.showsAbout
    }

    /// Closes the tool pages, so the device's own pages show again.
    private func leaveTools() {
        model.showsTools = false
        model.showsHistory = false
        model.showsCare = false
        model.showsAuthenticator = false
        model.showsAbout = false
    }

    private func open(_ show: () -> Void) {
        leaveTools()
        show()
    }

    private var hasUpdate: Bool { model.hasUpdateWaiting }

    @ViewBuilder
    private var serverStatus: some View {
        switch model.serverState {
        case .starting: statusLine("Getting ready…", Theme.amber)
        case .listening: statusLine("Ready to connect", Theme.Tile.green)
        case .failed: statusLine("Server failed", Theme.coral)
        }
    }

    private func statusLine(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if model.showsTools {
            AdvancedView(tools: Shared.tools)
        } else if model.showsCare {
            MacCareView(care: Shared.care, scrolls: animated)
        } else if model.showsAuthenticator {
            AuthenticatorView(model: model, form: model.authenticatorForm, scrolls: animated)
        } else if model.showsHistory {
            FileHistoryView(model: model, scrolls: animated)
        } else if model.showsAbout {
            AboutView(scrolls: animated)
        } else if case .failed(let message) = model.serverState {
            ErrorState(message: message)
        } else if let peer = selected {
            if peer.isPaired, peer.isComputer {
                MacPeerDetail(model: model, peer: peer, scrolls: animated, onUnpair: { model.unpair(peer.id) })
            } else if peer.isPaired {
                PeerDetail(model: model, peer: peer, scrolls: animated, onUnpair: { model.unpair(peer.id) })
            } else {
                NewPeerState(peer: peer, onPair: { model.requestPairing(with: peer.id) })
            }
        } else {
            EmptyState(model: model, addresses: model.addresses, animated: animated)
        }
    }
}

extension AppModel {
    /// A new DyskLink for this Mac, or a connected phone that's behind. Both are shown in Advanced > General.
    var hasUpdateWaiting: Bool {
        Shared.updates.available != nil || peers.contains {
            $0.isConnected && !$0.isComputer && Shared.updates.isPhoneBehind(phoneAppVersion($0.id))
        }
    }

    /// Opens the main window at About, where the updates card is.
    func showUpdates() {
        showsHistory = false
        showsCare = false
        showsAuthenticator = false
        showsTools = false
        showsAbout = true
        MainWindow.show()
    }
}

/// ImageRenderer doesn't draw ScrollView content, so snapshots use a plain view.
struct OptionalScroll<Content: View>: View {
    let enabled: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if enabled { ScrollView { content } } else { content.frame(maxHeight: .infinity, alignment: .top) }
    }
}

private struct PeerRow: View {
    let peer: Peer
    let isSelected: Bool
    var alerts = 0

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: peer.isMac ? "laptopcomputer" : peer.isComputer ? "pc" : "iphone.gen3")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(peer.isConnected ? Theme.textPrimary : Theme.textFaint)
                .frame(width: 30, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name).font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.middle)
                // The battery sits in the subtitle so a long name keeps its room next to the badge.
                HStack(spacing: 0) {
                    Text(subtitle).foregroundStyle(Theme.textSecondary)
                    if let percent = peer.info?.batteryPercent, peer.isConnected, peer.isPaired {
                        Text(" · ").foregroundStyle(Theme.textFaint)
                        Text("\(percent)%").fontWeight(.semibold).foregroundStyle(Theme.text(Theme.batteryColor(percent)))
                    }
                }
                .font(.system(size: 11.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if alerts > 0 {
                Text("\(alerts)").font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onSelection)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.Tile.red, in: Capsule())
                    .fixedSize()
                    .help("\(alerts) notifications on \(peer.name)")
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(isSelected ? Theme.selection : Theme.stroke, lineWidth: isSelected ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        if !peer.isPaired { return "Not paired" }
        return peer.isConnected ? "Connected" : "Not connected"
    }
}

/// A sidebar row: a coloured rounded square with a white glyph, then the name. The open page is a blue pill.
private struct NavRow: View {
    let icon: String
    let title: String
    let tile: Color
    let isOn: Bool
    var count = 0
    var badge: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tile, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title).font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isOn ? Theme.onSelection : Theme.textPrimary)
            Spacer(minLength: 0)
            if count > 0 {
                Text("\(count)").font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOn ? Theme.onSelection : Theme.textSecondary)
            }
            if let badge {
                Text(badge).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.onSelection)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(isOn ? Color.white.opacity(0.25) : Theme.selection, in: Capsule())
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(isOn ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

extension PeerTab {
    var sidebarIcon: String {
        switch self {
        case .overview: "house.fill"
        case .notifications: "bell.fill"
        case .messages: "message.fill"
        case .contacts: "person.2.fill"
        case .files: "folder.fill"
        case .gallery: "photo.fill"
        case .screen: "display"
        case .camera: "camera.fill"
        }
    }

    var tile: Color {
        switch self {
        case .overview: Theme.Tile.gray
        case .notifications: Theme.Tile.red
        case .messages: Theme.Tile.green
        case .contacts: Theme.Tile.orange
        case .files: Theme.Tile.blue
        case .gallery: Theme.Tile.purple
        case .screen: Theme.Tile.cyan
        case .camera: Theme.Tile.teal
        }
    }
}

private struct PeerDetail: View {
    let model: AppModel
    let peer: Peer
    let scrolls: Bool
    let onUnpair: () -> Void

    var body: some View {
        if model.peerTab == .messages {
            // The chat fills the window's height instead of scrolling, so it grows and shrinks with it.
            VStack(alignment: .leading, spacing: 14) {
                hero
                MessagesTab(model: model, peer: peer, scrolls: scrolls)
            }
            .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 24)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            scrollingBody
        }
    }

    private var scrollingBody: some View {
        OptionalScroll(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 14) {
                hero
                switch model.peerTab {
                case .overview: overview
                case .notifications: NotificationsTab(model: model, peer: peer)
                case .messages: MessagesTab(model: model, peer: peer, scrolls: scrolls)
                case .contacts: ContactsTab(model: model, peer: peer)
                case .files: FilesTab(model: model, peer: peer)
                case .gallery: GalleryTab(model: model, peer: peer)
                case .screen: ScreenTab(model: model, peer: peer)
                case .camera: ScreenTab(model: model, peer: peer, showsCamera: true)
                }
            }
            .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 24)
        }
    }

    @ViewBuilder
    private var overview: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                let rows = statRows
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    row
                    if index < rows.count - 1 { Divider().overlay(Theme.stroke).padding(.leading, 16) }
                }
            }
        }
        if model.phone(peer.id).features.contains("screentime") {
            SectionLabel("Screen time")
            ScreenTimeCard(model: model, peer: peer)
        }
        FeatureCards(model: model, peer: peer, part: .quick)
        FeatureCards(model: model, peer: peer, part: .more)
        Card {
            HStack(spacing: 12) {
                Image(systemName: "link.badge.plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Theme.Tile.red, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unpair this phone").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text("Removes the pairing. Pair again with a code to reconnect.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button("Unpair", action: onUnpair).buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
            }
        }
        .padding(.top, 6)
    }

    private var statRows: [StatRow] {
        [
            StatRow(icon: "wifi", title: "Network", value: networkText),
            StatRow(icon: "internaldrive", title: "Storage", value: storageText, bar: storageBar),
            StatRow(icon: "phone.fill", title: "Last call", value: lastCallText),
        ]
    }

    @ViewBuilder
    private var hero: some View {
        let data = model.phone(peer.id)
        let ringing = model.ringingPhones.contains(peer.id)
        if model.peerTab == .overview {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(peer.name).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text([peer.info?.model ?? peer.model, peer.info?.osVersion].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    if !peer.isConnected, let lastSeen = peer.lastSeen {
                        Text("Last seen \(lastSeen.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.textFaint)
                    }
                }
                Card(padding: 20) {
                    VStack(spacing: 18) {
                        ConnectionDiagram(macName: model.localName, peer: peer)
                        if peer.isConnected {
                            HStack(spacing: 10) {
                                QuickTile(icon: "arrow.up.doc.fill", title: "Send files") { model.pickFiles(for: peer.id) }
                                QuickTile(icon: ringing ? "speaker.slash.fill" : "speaker.wave.3.fill",
                                          title: ringing ? "Stop ringing" : "Find phone", tint: ringing ? Theme.amber : Theme.mint) {
                                    model.ringPhone(peer.id, !ringing)
                                }
                                if data.features.contains("sms") {
                                    QuickTile(icon: "message.fill", title: "New SMS") { model.composeSms(to: "") }
                                }
                                if data.features.contains("screen") {
                                    QuickTile(icon: "rectangle.on.rectangle", title: "Phone screen") { model.peerTab = .screen }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.peerTab.title).font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Text(peer.name).font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var storageText: String {
        guard let free = peer.info?.storageFreeBytes, let total = peer.info?.storageTotalBytes else { return "No data yet" }
        return "\(Format.bytes(free)) free of \(Format.bytes(total))"
    }

    private var storageBar: (free: Int64, total: Int64)? {
        guard let free = peer.info?.storageFreeBytes, let total = peer.info?.storageTotalBytes else { return nil }
        return (free, total)
    }

    private var callMusicCard: some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: "pause.circle").font(.system(size: 20)).foregroundStyle(Theme.textSecondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pause the Mac during calls").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text("When the phone rings, whatever plays on the Mac pauses, and it plays again when the call ends. Uses the Accessibility permission.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: Bindable(Shared.callPauser).isEnabled).labelsHidden().toggleStyle(.switch).tint(Theme.mint)
            }
        }
    }

    private var networkText: String {
        let network = peer.info?.network ?? "Unknown"
        guard let level = peer.info?.wifiLevel else { return network }
        return "\(network), signal \(level)/4"
    }

    private var cellularText: String {
        let info = peer.info
        var parts = [info?.carrier, info?.cellType].compactMap { $0 }
        if let level = info?.signalLevel { parts.append("signal \(level)/4") }
        return parts.isEmpty ? "Unknown" : parts.joined(separator: ", ")
    }

    private var lastCallText: String {
        let data = model.phone(peer.id)
        guard data.features.contains("calls") else { return "Turned off on the phone" }
        guard let call = data.lastCall else { return "None yet" }
        let name = call.number.map(data.name(for:)) ?? "Unknown number"
        return "\(CallText.label(call.state)): \(name)"
    }

}

private struct EmptyState: View {
    let model: AppModel
    let addresses: [String]
    let animated: Bool

    /// What outside DyskLink can keep phones from finding this Mac, each with where it's fixed.
    private var hints: [(text: String, pane: String)] {
        var list: [(String, String)] = []
        if addresses.isEmpty {
            list.append(("This Mac isn't on a network. Turn on Wi-Fi and join the same network as the phone.", SystemPane.wifi))
        }
        if let problem = model.firewallProblem { list.append((problem.message, SystemPane.firewall)) }
        if model.localNetworkDenied {
            list.append(("Local Network access is off for DyskLink, so it can't find devices nearby. Turn on DyskLink in Privacy & Security › Local Network.", SystemPane.localNetwork))
        }
        return list
    }

    var body: some View {
        VStack(spacing: 12) {
            RadarView(animated: animated)
            Text("Waiting for your phone").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text("Open DyskLink on Android and make sure the phone is on the same Wi-Fi.\nThis Mac will show up on the phone automatically.")
                .font(.system(size: 13.5)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).lineSpacing(3)
            if let address = addresses.first {
                HStack(spacing: 7) {
                    Text("Manual connection").foregroundStyle(Theme.textFaint)
                    Text("\(address):\(String(PhoneLinkProtocol.port))")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.mintText).textSelection(.enabled)
                }
                .font(.system(size: 12.5))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.stroke))
                .padding(.top, 8)
            }
            ForEach(hints, id: \.text) { hint in
                HintRow(text: hint.text) { SystemPane.open(hint.pane) }
                    .padding(12)
                    .frame(maxWidth: 520)
                    .background(Theme.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.top, 4)
        }
        .padding(30)
        .onAppear { model.refreshFirewall() }
    }
}

private struct NewPeerState: View {
    let peer: Peer
    let onPair: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: peer.isComputer ? "laptopcomputer.and.arrow.down" : "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 42, weight: .semibold)).foregroundStyle(Theme.accentGradient)
            Text(peer.name).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text("This device is connected but not trusted yet.\nPair them so the two devices can exchange data.")
                .font(.system(size: 13.5)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).lineSpacing(3)
            Button("Start pairing", action: onPair).buttonStyle(PrimaryButtonStyle()).padding(.top, 8)
        }
        .padding(30)
    }
}

private struct ErrorState: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 38)).foregroundStyle(Theme.coral)
            Text("The server couldn't start").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text(message).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).textSelection(.enabled)
        }
        .padding(30)
    }
}

struct PairingOverlay: View {
    let prompt: PairingPrompt
    @Bindable var model: AppModel

    var body: some View {
        ZStack {
            Theme.scrim.ignoresSafeArea()
            VStack(spacing: 18) {
                LogoMark(size: 46)
                if prompt.outdated {
                    title("Can't pair yet", prompt.error ?? "")
                    Button("Close") { model.rejectPairing() }.buttonStyle(SecondaryButtonStyle())
                } else if prompt.showsCode {
                    title("Pair with \(prompt.peerName)", "Type this code on \(prompt.peerName). It works only for this pairing.")
                    HStack(spacing: 8) {
                        ForEach(Array(prompt.code.enumerated()), id: \.offset) { index, digit in
                            Text(String(digit))
                                .font(.system(size: 31, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 48, height: 62)
                                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Theme.mint.opacity(0.28)))
                                .padding(.trailing, index == 2 ? 8 : 0)
                        }
                    }
                    if let error = prompt.error { errorText(error) }
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for the code…").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                    Button("Cancel") { model.rejectPairing() }.buttonStyle(SecondaryButtonStyle())
                } else {
                    title("Enter the code", "Type the 6-digit code shown on \(prompt.peerName).")
                    DyskField(icon: "number", placeholder: "000000", text: $model.pairingEntry, monospaced: true, clearable: false) {
                        model.submitPairingCode(model.pairingEntry)
                    }
                    .frame(width: 220)
                    .onChange(of: model.pairingEntry) { _, value in
                        let digits = String(value.filter(\.isNumber).prefix(6))
                        if digits != value { model.pairingEntry = digits }
                        if digits.count == 6, !prompt.localAccepted { model.submitPairingCode(digits) }
                    }
                    if let error = prompt.error { errorText(error) }
                    if prompt.localAccepted {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking the code…").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                        }
                        .frame(height: 42)
                    } else {
                        HStack(spacing: 10) {
                            Button("Cancel") { model.rejectPairing() }.buttonStyle(SecondaryButtonStyle())
                            Button("Pair") { model.submitPairingCode(model.pairingEntry) }.buttonStyle(PrimaryButtonStyle())
                                .disabled(model.pairingEntry.count != 6)
                                .opacity(model.pairingEntry.count == 6 ? 1 : 0.5)
                        }
                    }
                }
            }
            .padding(32)
            .frame(width: 440)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Theme.stroke))
            .shadow(color: Theme.shadow, radius: 40, y: 18)
        }
    }

    private func title(_ text: String, _ detail: String) -> some View {
        VStack(spacing: 5) {
            Text(text).font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.textPrimary)
            Text(detail).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func errorText(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.coralText)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

/// Shown above Advanced when a newer version is out.
/// A big button under the phone's name for the most used actions.
private struct QuickTile: View {
    let icon: String
    let title: String
    var tint: Color = Theme.mint
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stroke))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// One line of facts about the phone, in the "At a glance" list.
private struct StatRow: View {
    let icon: String
    let title: String
    let value: String
    var bar: (free: Int64, total: Int64)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                .frame(width: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
                Text(value).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let bar { StorageBar(free: bar.free, total: bar.total) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// This Mac, a line, and the phone: whether they are connected, and the phone's battery.
private struct ConnectionDiagram: View {
    let macName: String
    let peer: Peer

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            node(icon: "laptopcomputer", name: macName, detail: nil)
            VStack(spacing: 6) {
                Capsule().fill(peer.isConnected ? Theme.Tile.green : Theme.contrast.opacity(0.2)).frame(height: 3)
                Text(peer.isConnected ? "Connected" : "Not connected")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: 220).padding(.horizontal, 14).padding(.top, 16)
            node(icon: "iphone.gen3", name: peer.name, detail: batteryText)
        }
    }

    private var batteryText: (String, Color)? {
        guard let percent = peer.info?.batteryPercent, peer.isConnected else { return nil }
        return ("\(percent)%" + ((peer.info?.isCharging ?? false) ? " charging" : ""), Theme.text(Theme.batteryColor(percent)))
    }

    private func node(icon: String, name: String, detail: (String, Color)?) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 26, weight: .regular)).foregroundStyle(Theme.textPrimary)
                .frame(height: 34)
            Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            if let detail {
                Text(detail.0).font(.system(size: 12, weight: .semibold)).foregroundStyle(detail.1)
            }
        }
        .frame(width: 160)
    }
}
