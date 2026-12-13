import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// What's typed on the Authenticator page, the messages under its buttons, and the questions it asks first.
@MainActor
@Observable
final class AuthenticatorForm {
    var addText = ""
    /// Whether the form for adding an account is open. An empty book shows it anyway.
    var addOpen = false
    var issuer = ""
    var name = ""
    var message = ""
    var messageIsError = false
    var confirmSync = false
    var confirmRemove: (id: String, name: String)?
    var renameId: String?
    var renameIssuer = ""
    var renameName = ""
    var deleteAsking: String?
    var backupPassword = ""
    var backupMessage = ""
    var backupIsError = false

    func say(_ text: String, error: Bool = false) {
        message = text
        messageIsError = error
    }

    func sayBackup(_ text: String, error: Bool = false) {
        backupMessage = text
        backupIsError = error
    }

    /// Saves what was read and says how it went. True when something was added.
    @discardableResult
    func add(_ parsed: TotpParsed, to model: AppModel) -> Bool {
        if let error = parsed.error { say(error, error: true); return false }
        var added = 0
        model.totpChange { book in
            let result = book.add(parsed.entries)
            added = result.added
            return result.out
        }
        var text = added == 0 ? "Those accounts are already here." : added == 1 ? "Added 1 account." : "Added \(added) accounts."
        if parsed.skipped > 0 { text += " \(parsed.skipped) couldn't be used (counter-based or unsupported)." }
        say(text)
        return added > 0
    }

    func addTyped(to model: AppModel) {
        if add(Totp.parse(addText, issuer: issuer, name: name), to: model) {
            addText = ""
            issuer = ""
            name = ""
        }
    }

    func addFromPicture(to model: AppModel) {
        let panel = NSOpenPanel()
        panel.title = "Choose a picture with a QR code"
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = NSImage(contentsOf: url) else { return say("That picture can't be read.", error: true) }
        addQR(in: image, to: model)
    }

    func addFromClipboard(to model: AppModel) {
        guard let image = NSImage(pasteboard: .general) else {
            return say("There's no picture on the clipboard. Press Shift-Command-Control-4 to copy a screenshot of the QR code, then try again.", error: true)
        }
        addQR(in: image, to: model)
    }

    private func addQR(in image: NSImage, to model: AppModel) {
        guard let text = QRReader.text(in: image) else {
            return say("No QR code found in that picture. A sharper, larger picture helps.", error: true)
        }
        add(Totp.parse(text), to: model)
    }

    /// The code goes on the clipboard marked as concealed, so clipboard history and the sync to other devices skip it,
    /// and is taken off again after 30 seconds if nothing else was copied meanwhile.
    func copy(_ account: TotpAccount) {
        let code = Totp.code(for: account, at: Totp.nowMs())
        guard !code.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(code, forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let count = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
        }
        say("Copied the code for \(account.title). It isn't kept in history or sent to your other devices, and leaves the clipboard in 30 seconds.")
    }

    func exportBackup(from model: AppModel) {
        guard let book = model.authenticator else { return }
        let entries = book.state.live.map(\.entry)
        let panel = NSSavePanel()
        panel.title = "Save the authenticator backup"
        panel.nameFieldStringValue = "DyskLink-authenticator.\(TotpBackup.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: TotpBackup.fileExtension) ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try TotpBackup.export(entries, password: backupPassword).write(to: url, atomically: true, encoding: .utf8)
            sayBackup("Saved \(entries.count) accounts to \(url.lastPathComponent).")
        } catch {
            sayBackup("Couldn't save the backup: \(error.localizedDescription)", error: true)
        }
    }

    func importBackup(to model: AppModel) {
        let panel = NSOpenPanel()
        panel.title = "Choose an authenticator backup"
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5_000_000,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return sayBackup("Couldn't read that file.", error: true)
        }
        do {
            let entries = try TotpBackup.import(text, password: backupPassword)
            var added = 0
            model.totpChange { book in
                let result = book.add(entries)
                added = result.added
                return result.out
            }
            sayBackup("Restored \(added) of \(entries.count) accounts; the rest were already here.")
            backupPassword = ""
        } catch {
            sayBackup(error.localizedDescription, error: true)
        }
    }
}

/// Finds a QR code in a picture with the Vision framework.
enum QRReader {
    static func text(in image: NSImage) -> String? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.compactMap(\.payloadStringValue).first
    }
}

/// Two-factor codes: accounts and their codes, adding more, syncing with the user's other devices, and backups.
struct AuthenticatorView: View {
    @Bindable var model: AppModel
    var form: AuthenticatorForm
    var scrolls = true
    /// The time shown, for snapshots; nil follows the clock.
    var fixedNow: Int64?

    var body: some View {
        // Read so the page redraws when the book changes.
        let _ = model.authenticatorRevision
        let state = model.authenticator?.state ?? TotpState()
        OptionalScroll(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Authenticator").font(.system(size: 30, weight: .bold)).foregroundStyle(Theme.textPrimary)
                        Text("Two-factor codes, kept encrypted on this Mac. Click a code to copy it.")
                            .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    // With no accounts the form is already open below, so there is nothing to open or close.
                    if !state.live.isEmpty {
                        Button { form.addOpen.toggle() } label: {
                            Label(form.addOpen ? "Close" : "Add account", systemImage: form.addOpen ? "xmark" : "plus")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
                if let error = model.authenticator?.vaultError { notice("Codes can't be kept safely", error + " Unlock your Keychain and try again.", Theme.coralText) }
                if let by = state.removedBy {
                    notice("Removed from authenticator sync",
                           "\(deviceName(by, state)) removed this Mac from sync, so the codes here were deleted. Sync stays off until another device allows this Mac again.",
                           Theme.amberText)
                }
                // Right under the title, so opening it is seen at once, not hidden below a long list of codes.
                if form.addOpen || state.live.isEmpty { addCard }
                codesCard(state)
                syncCard(state)
                backupCard
            }
            .padding(.horizontal, 28).padding(.top, 10).padding(.bottom, 28)
        }
    }

    private func deviceName(_ id: String, _ state: TotpState) -> String {
        state.peers[id]?.name ?? state.devices.first { $0.id == id }?.name.nilIfEmpty ?? "Another device"
    }

    private func notice(_ title: String, _ text: String, _ tint: Color) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13.5, weight: .bold)).foregroundStyle(tint)
                Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func cardTitle(_ title: String, _ tint: Color) -> some View {
        // One quiet heading: the accent colours that marked each card are gone.
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.textPrimary)
    }

    private var addCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                cardTitle("Add an account", Theme.mint)
                DyskField(icon: "link", placeholder: "otpauth:// link, Google Authenticator export, or secret key",
                          text: Binding(get: { form.addText }, set: { form.addText = $0 }), monospaced: true,
                          onSubmit: { form.addTyped(to: model) })
                HStack(spacing: 8) {
                    DyskField(placeholder: "Service (for a secret key)", text: Binding(get: { form.issuer }, set: { form.issuer = $0 }))
                    DyskField(placeholder: "Account (for a secret key)", text: Binding(get: { form.name }, set: { form.name = $0 }),
                              onSubmit: { form.addTyped(to: model) })
                }
                HStack(spacing: 8) {
                    Button("Add") { form.addTyped(to: model) }.buttonStyle(PrimaryButtonStyle())
                        .disabled(form.addText.isEmpty)
                    Button("QR from a picture…") { form.addFromPicture(to: model) }.buttonStyle(SecondaryButtonStyle())
                    Button("QR from the clipboard") { form.addFromClipboard(to: model) }.buttonStyle(SecondaryButtonStyle())
                }
                if !form.message.isEmpty {
                    Text(form.message).font(.system(size: 12.5))
                        .foregroundStyle(form.messageIsError ? Theme.coralText : Theme.mintText)
                }
            }
        }
    }

    private func codesCard(_ state: TotpState) -> some View {
        let accounts = state.live
        return VStack(alignment: .leading, spacing: 10) {
            if accounts.isEmpty {
                Text("No accounts yet. Add one, or turn sync on to get the ones from your other devices.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textFaint)
            }
            // The codes follow the clock, a second at a time. Two cards to a row.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = fixedNow ?? Int64(context.date.timeIntervalSince1970 * 1000)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(accounts) { account in accountRow(account, now: now) }
                    if !form.addOpen && !accounts.isEmpty {
                    Button { form.addOpen = true } label: {
                        Text("+ Scan a QR or paste a link").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 92)
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func accountRow(_ account: TotpAccount, now: Int64) -> some View {
        let code = Totp.code(for: account, at: now)
        let left = Totp.secondsLeft(period: account.period, timeMs: now)
        let urgent = left <= 5
        let tint = urgent ? Theme.amber : Theme.mint
        return VStack(alignment: .leading, spacing: 8) {
            if form.renameId == account.id {
                DyskField(placeholder: "Service, such as GitHub", text: Binding(get: { form.renameIssuer }, set: { form.renameIssuer = $0 }))
                DyskField(placeholder: "Account, such as you@example.com", text: Binding(get: { form.renameName }, set: { form.renameName = $0 }),
                          onSubmit: { saveRename(account.id) })
                HStack(spacing: 8) {
                    Button("Save") { saveRename(account.id) }.buttonStyle(PrimaryButtonStyle())
                    Button("Cancel") { form.renameId = nil }.buttonStyle(SecondaryButtonStyle())
                }
            } else if form.deleteAsking == account.id {
                // Deleting also removes it from the devices it syncs with, so it asks first.
                Text("Delete \(account.title) everywhere?").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                Text("It is removed from every device that syncs these codes.").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                HStack(spacing: 8) {
                    Button("Delete everywhere") {
                        form.deleteAsking = nil
                        model.totpChange { $0.delete(account.id) }
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
                    Button("Cancel") { form.deleteAsking = nil }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Text(account.issuer.isEmpty ? " " : account.name).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    ZStack {
                        Circle().stroke(Theme.contrast.opacity(0.1), lineWidth: 3)
                        Circle().trim(from: 0, to: CGFloat(left) / CGFloat(max(account.period, 1)))
                            .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        Text("\(left)").font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    }
                    .frame(width: 28, height: 28)
                    Menu {
                        Button("Copy code") { form.copy(account) }.disabled(code.isEmpty)
                        Button("Rename…") {
                            form.renameIssuer = account.issuer
                            form.renameName = account.name
                            form.renameId = account.id
                        }
                        Button("Delete…", role: .destructive) { form.deleteAsking = account.id }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 22, height: 28)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
                Button { form.copy(account) } label: {
                    Text(code.isEmpty ? "Can't read" : Self.grouped(code))
                        .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(urgent ? Theme.amberText : Theme.mintText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(code.isEmpty).help("Copy the code")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
    }

    private func saveRename(_ id: String) {
        if Totp.cleanText(form.renameIssuer).isEmpty, Totp.cleanText(form.renameName).isEmpty {
            return form.say("Give the account a name.", error: true)
        }
        model.totpChange { $0.rename(id, issuer: form.renameIssuer, name: form.renameName) }
        form.renameId = nil
    }

    static func grouped(_ code: String) -> String {
        guard code.count >= 6 else { return code }
        let half = code.count / 2
        return "\(code.prefix(half)) \(code.dropFirst(half))"
    }

    private func syncCard(_ state: TotpState) -> some View {
        let connected = model.authenticator?.connected ?? []
        let devices = state.peers.sorted { $0.value.name.lowercased() < $1.value.name.lowercased() }
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Theme.Tile.blue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sync with your devices").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        Text(state.on ? "On. These codes are kept on this Mac and on your other paired devices that turned this on."
                             : "Off. Keep your 2FA codes on this device and your other paired devices that have this turned on.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    if state.on {
                        Button("Turn off") { model.totpChange { $0.setOn(false).out } }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button("Turn on…") { form.confirmSync = true }.buttonStyle(SecondaryButtonStyle())
                            .disabled(model.authenticator?.removed == true || form.confirmSync)
                    }
                }
                if form.confirmSync { syncWarning }
                if let remove = form.confirmRemove { removeWarning(remove) }
                if devices.isEmpty && state.devices.filter(\.removed).isEmpty {
                    Text("No paired phone, Mac, or PC with the authenticator yet. Devices that are paired and turn this on share codes with this Mac.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textFaint)
                }
                ForEach(devices, id: \.key) { id, peer in deviceRow(id: id, peer: peer, state: state, connected: connected.contains(id)) }
                // A device that was removed and has since been unpaired still shows, so it can be allowed again.
                ForEach(state.devices.filter { $0.removed && state.peers[$0.id] == nil }, id: \.id) { device in
                    deviceRow(id: device.id, peer: TotpPeer(name: device.name.nilIfEmpty ?? "Unknown device"), state: state, connected: false)
                }
            }
        }
    }

    private var syncWarning: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your codes will be on more than one device").font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.amberText)
            Text("Two-factor codes protect an account because they live on a device only you hold. Anyone who gets into any device in this list can see every code. Turn this on only for devices you keep locked, and remove a device from sync right away if it's lost.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
            HStack(spacing: 8) {
                Button("Turn on sync") {
                    form.confirmSync = false
                    model.totpChange { $0.setOn(true).out }
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Cancel") { form.confirmSync = false }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func removeWarning(_ remove: (id: String, name: String)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Remove \(remove.name) from authenticator sync?").font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.coralText)
            Text("\(remove.name) deletes all its codes the next time it connects, and stops getting changes. Do this if it's lost or no longer yours. Your accounts stay on your other devices.")
                .font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
            HStack(spacing: 8) {
                Button("Remove") {
                    form.confirmRemove = nil
                    model.totpChange { $0.setRemoved(remove.id, name: remove.name, removed: true) }
                }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
                Button("Cancel") { form.confirmRemove = nil }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func deviceRow(id: String, peer: TotpPeer, state: TotpState, connected: Bool) -> some View {
        let removed = state.devices.contains { $0.id == id && $0.removed }
        let status = removed ? "Removed" : !connected ? "Not connected" : !peer.on ? "Sync is off there" : !state.on ? "Waiting for you to turn sync on" : "Syncing"
        let kind = ["macos": "Mac", "windows": "Windows PC", "linux": "Linux PC"][peer.platform] ?? (peer.platform.isEmpty ? "Device" : "Phone")
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Text("\(kind), \(status)").font(.system(size: 12)).foregroundStyle(removed ? Theme.coralText : Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if removed {
                Button("Allow again") { model.totpChange { $0.setRemoved(id, name: peer.name, removed: false) } }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
            } else {
                Button("Remove from sync") { form.confirmRemove = (id, peer.name) }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.coralText)
            }
        }
        .padding(12)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var backupCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Theme.Tile.gray, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Backup").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        Text("A file with every account, protected by a password you choose. Anyone with the file and the password can read your codes.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                SecureField("Password for the backup file", text: Binding(get: { form.backupPassword }, set: { form.backupPassword = $0 }))
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    Button("Save a backup…") { form.exportBackup(from: model) }.buttonStyle(SecondaryButtonStyle())
                        .disabled(form.backupPassword.isEmpty || (model.authenticator?.state.live.isEmpty ?? true))
                    Button("Restore from a backup…") { form.importBackup(to: model) }.buttonStyle(SecondaryButtonStyle())
                        .disabled(form.backupPassword.isEmpty)
                }
                if !form.backupMessage.isEmpty {
                    Text(form.backupMessage).font(.system(size: 12.5))
                        .foregroundStyle(form.backupIsError ? Theme.coralText : Theme.mintText)
                }
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
