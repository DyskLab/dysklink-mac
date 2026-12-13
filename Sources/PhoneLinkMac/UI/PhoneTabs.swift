import AppKit
import SwiftUI

enum CallText {
    static func label(_ state: String) -> String {
        switch state {
        case "ringing": return "Incoming"
        case "answered": return "Answered"
        case "missed": return "Missed"
        case "outgoing": return "Outgoing"
        default: return "Ended"
        }
    }
}

private func date(_ milliseconds: Int64) -> Date { Date(timeIntervalSince1970: Double(milliseconds) / 1000) }

private func shortTime(_ milliseconds: Int64) -> String {
    let value = date(milliseconds)
    return Calendar.current.isDateInToday(value)
        ? value.formatted(date: .omitted, time: .shortened)
        : value.formatted(date: .abbreviated, time: .omitted)
}

struct PeerTabBar: View {
    let model: AppModel
    let peer: Peer

    var body: some View {
        // Full labels when they fit; on a narrow window only the open tab keeps its name.
        ViewThatFits(in: .horizontal) {
            bar(compact: false)
            bar(compact: true)
        }
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(PeerTab.allCases) { tab in
                TabPill(icon: tab.icon, title: tab.title, isSelected: model.peerTab == tab,
                        showsTitle: !compact, count: badge(tab), highlightsCount: true) {
                    model.peerTab = tab
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func badge(_ tab: PeerTab) -> Int? {
        tab == .notifications ? model.phone(peer.id).notifications.count : nil
    }
}

/// Shown when the feature is off on the phone. The Mac can't turn it on by itself.
struct FeatureOffCard: View {
    let title: String

    var body: some View {
        Card(padding: 26) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.amber)
                    Text("\(title): turned off on the phone").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                }
                Text("Open DyskLink on the phone, choose this Mac, then tap Phone data for Mac. It can only be turned on from the phone.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct EmptyCard: View {
    let text: String

    var body: some View {
        Card(padding: 26) {
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.textFaint)
        }
    }
}

// MARK: - Notifications

/// Notification text with its web links made clickable. Only http and https links are linked, so a notification
/// can't make a click open another kind of address.
enum Linkified {
    static func make(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return result }
        let whole = NSRange(text.startIndex..., in: text)
        for match in detector.matches(in: text, options: [], range: whole) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()),
                  let range = Range(match.range, in: text),
                  let target = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[target..<end].link = url
            result[target..<end].underlineStyle = .single
        }
        return result
    }

    /// The links found in a text, in order.
    static func links(in text: String) -> [URL] {
        make(text).runs.compactMap { $0.link }
    }
}

struct NotificationsTab: View {
    let model: AppModel
    let peer: Peer

    var body: some View {
        let data = model.phone(peer.id)
        if !data.features.contains("notifications") {
            FeatureOffCard(title: "Notifications")
        } else if data.notifications.isEmpty {
            EmptyCard(text: "No notifications on the phone.")
        } else {
            // Grouped by app, newest group first, one card per app.
            let groups = Self.groups(data.notifications)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(data.notifications.count == 1 ? "1 notification" : "\(data.notifications.count) notifications")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                ForEach(groups, id: \.app) { group in
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Text(group.app).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                                if group.items.count > 1 {
                                    Text("\(group.items.count)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                                        .padding(.horizontal, 7).padding(.vertical, 1)
                                        .background(Theme.panelRaised, in: Capsule())
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Theme.panelRaised.opacity(0.6))
                            ForEach(group.items) { item in
                                Divider().overlay(Theme.stroke)
                                row(item)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    private static func groups(_ items: [NotificationItem]) -> [(app: String, items: [NotificationItem])] {
        var order: [String] = []
        var byApp: [String: [NotificationItem]] = [:]
        for item in items {
            if byApp[item.app] == nil { order.append(item.app) }
            byApp[item.app, default: []].append(item)
        }
        return order.map { ($0, byApp[$0] ?? []) }
    }

    private func row(_ item: NotificationItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            NotificationIcon(item: item, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title = item.title {
                        Text(Linkified.make(title)).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Text(shortTime(item.time)).font(.system(size: 11.5)).foregroundStyle(Theme.textFaint)
                }
                if let text = item.text {
                    Text(Linkified.make(text)).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                        .tint(Theme.mintText)
                        .lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            NotificationPicture(item: item, size: 52)
            if peer.isConnected {
                Button { model.dismissNotification(item.key, on: peer.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Theme.panelRaised, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss the notification on the phone")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

// MARK: - Messages

struct MessagesTab: View {
    @Bindable var model: AppModel
    let peer: Peer
    let scrolls: Bool

    var body: some View {
        let data = model.phone(peer.id)
        if !data.features.contains("sms") {
            FeatureOffCard(title: "SMS")
        } else {
            Card(padding: 0) {
                HStack(spacing: 0) {
                    threadList(data).frame(width: 260)
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    conversation(data)
                }
                // Fills the room the window gives it, and never gets shorter than a chat can use.
                .frame(minHeight: 380, maxHeight: .infinity)
            }
        }
    }

    // Threads

    private struct Found: Identifiable {
        let thread: SmsThread
        /// The message that matched the search, shown under the name instead of the latest one.
        let match: SmsItem?
        var id: Int64 { thread.id }
    }

    private func found(_ data: PhoneSnapshot) -> [Found] {
        let query = model.smsQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return data.threads.map { Found(thread: $0, match: nil) } }
        return data.threads.compactMap { thread in
            if PhoneSearch.score(name: thread.name, numbers: [thread.address], query: query) != nil {
                return Found(thread: thread, match: nil)
            }
            // Messages are newest first, so this is the latest matching one.
            let hit = data.messages.first { $0.threadId == thread.id && PhoneSearch.textMatches($0.body, query) }
            return hit.map { Found(thread: thread, match: $0) }
        }
    }

    private func threadList(_ data: PhoneSnapshot) -> some View {
        let shown = found(data)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DyskField(icon: "magnifyingglass", placeholder: "Search", text: $model.smsQuery)
                IconButton(icon: "square.and.pencil", help: "New message", tint: model.smsThread == nil ? Theme.mint : Theme.textSecondary) {
                    model.smsThread = nil
                    model.smsAddress = ""
                }
            }
            OptionalScroll(enabled: scrolls) {
                LazyVStack(spacing: 2) {
                    ForEach(shown) { threadRow($0) }
                }
            }
            if shown.isEmpty {
                Text(data.threads.isEmpty ? "No messages received from the phone yet." : "Nothing matches “\(model.smsQuery)”.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint).padding(.horizontal, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func threadRow(_ item: Found) -> some View {
        let thread = item.thread
        let selected = model.smsThread == thread.id
        let preview = item.match ?? thread.latest
        return Button { model.smsThread = thread.id } label: {
            HStack(spacing: 10) {
                Avatar(name: thread.name, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(thread.name).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(selected ? Theme.onSelection : Theme.textPrimary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(shortTime(preview.time)).font(.system(size: 10.5))
                            .foregroundStyle(selected ? Theme.onSelection.opacity(0.8) : Theme.textFaint)
                    }
                    Text((preview.outgoing ? "You: " : "") + preview.body.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? Theme.onSelection.opacity(0.85)
                                         : item.match != nil ? Theme.mintText.opacity(0.9) : Theme.textSecondary)
                        .lineLimit(item.match != nil ? 2 : 1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The open thread is the same blue pill as the sidebar's open page.
            .background(selected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // Conversation

    private func conversation(_ data: PhoneSnapshot) -> some View {
        let thread = data.threads.first { $0.id == model.smsThread }
        let address = thread?.address ?? model.smsAddress
        let canSend = PhoneSearch.digits(address).count >= 3
        let draft = model.smsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 0) {
            if let thread {
                header(thread, data)
                Rectangle().fill(Theme.stroke).frame(height: 1)
                OptionalScroll(enabled: scrolls) {
                    LazyVStack(spacing: 6) {
                        let items = Array(data.messages.filter { $0.threadId == thread.id }.reversed())
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index == 0 || !Calendar.current.isDate(date(items[index - 1].time), inSameDayAs: date(item.time)) {
                                dayLabel(item.time)
                            }
                            bubble(item)
                        }
                    }
                    .padding(14)
                }
                .defaultScrollAnchor(.bottom)
            } else {
                recipient(data)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                statusLine(data)
                HStack(alignment: .bottom, spacing: 8) {
                    DyskField(placeholder: canSend ? "Write an SMS" : "Choose who it's for first", text: $model.smsDraft,
                              multiline: true, clearable: false) {
                        // Return again while sending does nothing, so an SMS isn't sent twice.
                        if canSend, !draft.isEmpty, data.pendingSms == nil { model.sendSms(to: address, on: peer.id) }
                    }
                    Button { model.sendSms(to: address, on: peer.id) } label: {
                        Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.onSelection)
                            .frame(width: 36, height: 36)
                            .background(Theme.accentGradient, in: Circle())
                            .opacity(canSend && !draft.isEmpty ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                    .disabled(!peer.isConnected || data.pendingSms != nil || !canSend || draft.isEmpty)
                    .help("Send (Return). Option-Return adds a new line.")
                }
                HStack {
                    Text(peer.isConnected ? "Sent from \(peer.name)'s SIM. Return sends, Option-Return adds a line." : "\(peer.name) isn't connected.")
                    Spacer()
                    if model.smsDraft.count > 0 {
                        // One SMS holds 160 plain characters, or 70 with emoji and other special letters.
                        let limit = model.smsDraft.unicodeScalars.allSatisfy { $0.isASCII } ? 160 : 70
                        Text("\(model.smsDraft.count) / \(limit)\(model.smsDraft.count > limit ? " · \((model.smsDraft.count + limit - 1) / limit) SMS" : "")")
                    }
                }
                .font(.system(size: 10.5)).foregroundStyle(Theme.textFaint)
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(_ thread: SmsThread, _ data: PhoneSnapshot) -> some View {
        HStack(spacing: 10) {
            Avatar(name: thread.name, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(thread.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                if thread.name != thread.address {
                    Text(thread.address).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textFaint)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            IconButton(icon: "doc.on.doc", help: "Copy the number") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(thread.address, forType: .string)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    /// "To" for a new message: type a name or a number, and matching contacts show up to pick.
    private func recipient(_ data: PhoneSnapshot) -> some View {
        let picked = data.name(for: model.smsAddress)
        let isPicked = !model.smsAddress.isEmpty && picked != model.smsAddress
        let suggestions = isPicked || model.smsAddress.trimmingCharacters(in: .whitespaces).isEmpty
            ? [] : Array(PhoneSearch.contacts(data.contacts, query: model.smsAddress).prefix(6))
        return VStack(alignment: .leading, spacing: 10) {
            Text("New message").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            if isPicked {
                HStack(spacing: 10) {
                    Avatar(name: picked, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(picked).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        Text(model.smsAddress).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textFaint)
                    }
                    Spacer()
                    IconButton(icon: "xmark", help: "Choose someone else") { model.smsAddress = "" }
                }
                .padding(8)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                DyskField(icon: "person", placeholder: "To: a name or a number", text: $model.smsAddress) {
                    if let first = suggestions.first, !PhoneSearch.isNumber(model.smsAddress), let number = first.phones.first {
                        model.smsAddress = number
                    }
                }
                if !suggestions.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(suggestions) { contact in
                            ForEach(contact.phones, id: \.self) { number in
                                Button { model.smsAddress = number } label: {
                                    HStack(spacing: 10) {
                                        Avatar(name: contact.name, size: 28)
                                        Text(contact.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(number).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textFaint)
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(4)
                    .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if !model.smsAddress.isEmpty, !PhoneSearch.isNumber(model.smsAddress) {
                    Text(data.contacts.isEmpty ? "Contacts aren't shared from the phone, so type a number." : "No contact with that name. Type a number instead.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.amberText)
                }
            }
        }
        .padding(14)
    }

    private func dayLabel(_ milliseconds: Int64) -> some View {
        let value = date(milliseconds)
        let text = Calendar.current.isDateInToday(value) ? "Today"
            : Calendar.current.isDateInYesterday(value) ? "Yesterday"
            : value.formatted(date: .abbreviated, time: .omitted)
        return Text(text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.textFaint)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(Theme.panelRaised.opacity(0.6), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    private func bubble(_ item: SmsItem) -> some View {
        HStack {
            if item.outgoing { Spacer(minLength: 50) }
            VStack(alignment: item.outgoing ? .trailing : .leading, spacing: 3) {
                Text(item.body).font(.system(size: 12.5)).textSelection(.enabled)
                    .foregroundStyle(item.outgoing ? Theme.onSelection : Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(date(item.time).formatted(date: .omitted, time: .shortened)).font(.system(size: 9.5))
                    .foregroundStyle(item.outgoing ? Theme.onSelection.opacity(0.7) : Theme.textFaint)
            }
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(item.outgoing ? Theme.selection : Theme.panelRaised,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !item.outgoing { Spacer(minLength: 50) }
        }
    }

    @ViewBuilder
    private func statusLine(_ data: PhoneSnapshot) -> some View {
        switch data.smsStatus {
        case .sending: Text("Sending through the phone…").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
        case .sent: Text("Delivered to the carrier").font(.system(size: 11.5)).foregroundStyle(Theme.mintText)
        case .failed(let message): Text(message).font(.system(size: 11.5)).foregroundStyle(Theme.coralText)
        case nil: EmptyView()
        }
    }
}

// MARK: - Contacts

struct ContactsTab: View {
    @Bindable var model: AppModel
    let peer: Peer

    var body: some View {
        let data = model.phone(peer.id)
        if !data.features.contains("contacts") {
            FeatureOffCard(title: "Contacts")
        } else {
            let query = model.contactQuery.trimmingCharacters(in: .whitespaces)
            // The full list is sorted once when it arrives; only a search sorts here.
            let shown = query.isEmpty ? data.sortedContacts : PhoneSearch.contacts(data.contacts, query: query)
            let chosen = shown.first { $0.id == model.contactSelection } ?? shown.first
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    DyskField(icon: "magnifyingglass", placeholder: "Search a name or number", text: $model.contactQuery)
                    if shown.isEmpty {
                        EmptyCard(text: data.contacts.isEmpty ? "No contacts received from the phone yet." : "No contact matches “\(query)”.")
                    } else if query.isEmpty {
                        Card(padding: 0) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(data.contactSections) { section in
                                    Text(section.letter).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
                                        .padding(.horizontal, 14).padding(.vertical, 4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Theme.panelRaised)
                                    contactRows(section.contacts, chosen: chosen?.id)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    } else {
                        Card(padding: 0) { contactRows(shown, chosen: chosen?.id).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)) }
                    }
                    HStack {
                        Text(query.isEmpty ? "\(data.contacts.count) contacts" : "\(shown.count) of \(data.contacts.count) match")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textFaint)
                        Spacer()
                        Button("Export vCard") { model.exportContacts(of: peer.id) }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.mintText)
                            .disabled(data.contacts.isEmpty)
                            .help("Save every contact as a .vcf file that opens in the Contacts app")
                    }
                    .padding(.horizontal, 2)
                }
                .frame(width: 270)
                if let chosen {
                    detail(chosen).frame(maxWidth: .infinity)
                } else {
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// The picked contact: a big avatar, the two actions, and every number with its own buttons.
    private func detail(_ contact: ContactItem) -> some View {
        let sms = model.phone(peer.id).features.contains("sms")
        let first = contact.phones.first
        return Card(padding: 22) {
            VStack(spacing: 14) {
                Avatar(name: contact.name, size: 84)
                Text(contact.name).font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center).textSelection(.enabled)
                HStack(spacing: 10) {
                    if sms, let first {
                        Button { model.composeSms(to: first) } label: {
                            Label("Message", systemImage: "message.fill").lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                    if let first {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(first, forType: .string)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc").lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(contact.phones.enumerated()), id: \.element) { index, number in
                        if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                        HStack(spacing: 8) {
                            Text(number).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(Theme.textPrimary).textSelection(.enabled)
                            Spacer()
                            smallButton("doc.on.doc", "Copy \(number)") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(number, forType: .string)
                            }
                            if sms {
                                smallButton("message.fill", "Send an SMS to \(number)", tint: Theme.mint) { model.composeSms(to: number) }
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                    }
                    if contact.phones.isEmpty {
                        Text("No number").font(.system(size: 12.5)).foregroundStyle(Theme.textFaint).padding(12)
                    }
                }
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func contactRows(_ contacts: [ContactItem], chosen: String?) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 56) }
                let on = contact.id == chosen
                HStack(spacing: 10) {
                    Avatar(name: contact.name, size: 30)
                    Text(contact.name).font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(on ? Theme.onSelection : Theme.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? Theme.selection : .clear)
                .contentShape(Rectangle())
                .onTapGesture { model.contactSelection = contact.id }
            }
        }
    }

    /// A small round button, so a number with its actions stays compact.
    private func smallButton(_ icon: String, _ help: String, tint: Color = Theme.textSecondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 24, height: 24).background(Theme.panelRaised, in: Circle())
        }
        .buttonStyle(.plain).help(help)
    }
}

// MARK: - Files

struct FilesTab: View {
    @Bindable var model: AppModel
    let peer: Peer

    /// Whether the phone lets this Mac rename and delete: its "Change files" switch.
    private var canEdit: Bool { model.phone(peer.id).features.contains("files-edit") && peer.isConnected }

    var body: some View {
        let data = model.phone(peer.id)
        if !data.features.contains("files") {
            FeatureOffCard(title: "File access")
        } else {
            LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionFooters]) {
              Section {
                pathBar(data)
                selectionBar(data)
                if let error = data.filesError {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.coralText)
                }
                ForEach(model.transfers.filter { $0.peerId == peer.id && !$0.outgoing }) { TransferRow(transfer: $0) }
                if data.filesLoading && data.entries.isEmpty {
                    EmptyCard(text: "Opening folder…")
                } else if data.entries.isEmpty {
                    EmptyCard(text: "This folder is empty.")
                } else {
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Text("Name").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 60)
                                Text("Size").frame(width: 80, alignment: .trailing)
                                Text("Modified").frame(width: 96, alignment: .trailing)
                                Color.clear.frame(width: 24, height: 1)
                            }
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textFaint)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            LazyVStack(spacing: 0) {
                                ForEach(Array(data.entries.enumerated()), id: \.element.id) { index, entry in
                                    Rectangle().fill(Theme.stroke).frame(height: 1)
                                    row(entry, in: data.folder)
                                }
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                Text(data.features.contains("files-edit")
                     ? "Downloaded files go to Downloads/DyskLink. Deleting from here can't be undone."
                     : "Downloaded files go to Downloads/DyskLink. To rename or delete, turn on Change files in DyskLink on the phone, under Phone data for computers.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textFaint)
              } footer: {
                // Pinned to the bottom of the window while there is a selection.
                actionBar(data)
              }
            }
            .alert("Rename \(model.renameRequest?.isDirectory == true ? "folder" : "file")", isPresented: Binding(
                get: { model.renameRequest != nil }, set: { if !$0 { model.renameRequest = nil } })) {
                TextField("Name", text: Binding(get: { model.renameRequest?.newName ?? "" }, set: { model.renameRequest?.newName = $0 }))
                Button("Rename") { model.confirmRename() }
                Button("Cancel", role: .cancel) { model.renameRequest = nil }
            } message: {
                Text("Choose a new name for \u{201C}\(model.renameRequest?.name ?? "")\u{201D}.")
            }
            .confirmationDialog("Delete \u{201C}\(model.deleteRequest?.name ?? "")\u{201D} from the phone?", isPresented: Binding(
                get: { model.deleteRequest != nil }, set: { if !$0 { model.deleteRequest = nil } }), titleVisibility: .visible) {
                Button("Delete", role: .destructive) { model.confirmDelete() }
                Button("Cancel", role: .cancel) { model.deleteRequest = nil }
            } message: {
                Text(model.deleteRequest?.isDirectory == true
                     ? "The empty folder is deleted from the phone. This can't be undone."
                     : "The file is deleted from the phone and doesn't go to a trash. This can't be undone.")
            }
        }
    }

    private func pathBar(_ data: PhoneSnapshot) -> some View {
        HStack(spacing: 8) {
            Button {
                let parent = (data.folder as NSString).deletingLastPathComponent
                model.openPhoneFolder(parent, on: peer.id)
            } label: {
                Image(systemName: "chevron.up").font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(data.folder.isEmpty ? Theme.textFaint : Theme.textPrimary)
                    .frame(width: 30, height: 30).background(Theme.panelRaised, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(data.folder.isEmpty || !peer.isConnected)
            // Where you are, shown as a path rather than a button: Up and Reload are the actions.
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                Text((["Internal storage"] + data.folder.split(separator: "/").map(String.init)).joined(separator: " › "))
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).truncationMode(.head)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .help(data.folder.isEmpty ? "Internal storage" : data.folder)
            Button("Reload") { model.openPhoneFolder(data.folder, on: peer.id) }
                .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
                .disabled(!peer.isConnected)
        }
    }

    /// "Show hidden" and "Select all" sit in one quiet row; the actions bar appears only with a selection.
    private func selectionBar(_ data: PhoneSnapshot) -> some View {
        let files = data.entries.filter { !$0.isDirectory }
        let picked = data.selectedFiles.count
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                Toggle("Show hidden", isOn: Binding(
                    get: { model.phone(peer.id).showHidden },
                    set: { model.setShowHidden($0, on: peer.id) }
                ))
                .toggleStyle(DyskSwitchStyle(fills: false)).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .disabled(!peer.isConnected)
                Spacer()
                if !files.isEmpty {
                    Button(picked == files.count ? "Clear selection" : "Select all") {
                        model.toggleSelectAllFiles(on: peer.id)
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.mintText)
                }
            }
        }
    }

    /// What can be done with the picked files; it stays at the bottom of the window.
    @ViewBuilder
    private func actionBar(_ data: PhoneSnapshot) -> some View {
        let picked = data.selectedFiles.count
        let single = picked == 1 ? data.entries.first { data.selectedFiles.contains($0.name) } : nil
        if picked > 0 && peer.isConnected {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(picked == 1 ? "1 selected" : "\(picked) selected")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if canEdit, let entry = single {
                        Button("Rename") { model.askRename(entry, in: data.folder, on: peer.id) }.buttonStyle(SecondaryButtonStyle())
                        Button("Delete") { model.askDelete(entry, in: data.folder, on: peer.id) }
                            .buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
                    }
                    Button("Download") { model.downloadSelectedFiles(on: peer.id) }.buttonStyle(PrimaryButtonStyle())
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
            }
            .padding(.top, 4)
        }
    }

    /// The icon colour tells the kind of file apart at a glance.
    private func kind(_ entry: FsEntry) -> (symbol: String, color: Color) {
        if entry.isDirectory { return ("folder.fill", Theme.Tile.orange) }
        switch (entry.name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return ("photo.fill", Theme.Tile.purple)
        case "mp4", "mov", "mkv", "webm", "3gp": return ("film.fill", Theme.Tile.cyan)
        case "mp3", "m4a", "wav", "ogg", "flac", "aac": return ("music.note", Theme.Tile.green)
        case "pdf": return ("doc.richtext.fill", Theme.Tile.red)
        case "zip", "rar", "7z", "gz", "tar": return ("archivebox.fill", Theme.Tile.gray)
        case "apk": return ("shippingbox.fill", Theme.Tile.teal)
        default: return ("doc.text.fill", Theme.Tile.blue)
        }
    }

    private func row(_ entry: FsEntry, in folder: String) -> some View {
        let path = folder.isEmpty ? entry.name : "\(folder)/\(entry.name)"
        let isSelected = model.phone(peer.id).selectedFiles.contains(entry.name)
        let look = kind(entry)
        return HStack(spacing: 12) {
            // Folders keep the checkbox's room, so their icons line up with the files'.
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16)).foregroundStyle(isSelected ? Theme.mint : Theme.textFaint).frame(width: 18)
                .opacity(entry.isDirectory ? 0 : 1)
            Image(systemName: look.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30).background(look.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(entry.name).font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(entry.name.hasPrefix(".") ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(entry.isDirectory ? "" : Format.bytes(entry.size))
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).frame(width: 80, alignment: .trailing)
            Text(shortTime(entry.modified))
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).frame(width: 96, alignment: .trailing)
            if entry.isDirectory {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textFaint)
                    .frame(width: 24)
            } else if canEdit || peer.isConnected {
                Menu {
                    if peer.isConnected { Button("Download") { model.downloadPhoneFile(path, on: peer.id) } }
                    if canEdit {
                        Button("Rename…") { model.askRename(entry, in: folder, on: peer.id) }
                        Button("Delete…", role: .destructive) { model.askDelete(entry, in: folder, on: peer.id) }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            } else {
                Color.clear.frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(isSelected ? Theme.selection.opacity(0.14) : .clear)
        .contentShape(Rectangle())
        .contextMenu {
            if canEdit {
                Button("Rename…") { model.askRename(entry, in: folder, on: peer.id) }
                Button("Delete…", role: .destructive) { model.askDelete(entry, in: folder, on: peer.id) }
            }
        }
        .onTapGesture {
            if !entry.isDirectory {
                model.toggleFileSelection(entry.name, on: peer.id)
            } else if peer.isConnected {
                model.openPhoneFolder(path, on: peer.id)
            }
        }
    }

    private func detail(_ entry: FsEntry) -> String {
        let time = shortTime(entry.modified)
        return entry.isDirectory ? time : "\(Format.bytes(entry.size)), \(time)"
    }
}

// MARK: - Screen

struct ScreenTab: View {
    let model: AppModel
    let peer: Peer
    /// The Camera page shows the phone camera; the Screen page shows the phone screen.
    var showsCamera = false

    var body: some View {
        let data = model.phone(peer.id)
        VStack(alignment: .leading, spacing: 14) {
            if showsCamera {
                cameraCard
            } else {
                screenCard(data)
                if !data.features.contains("control") {
                    FeatureOffCard(title: "Control from Mac")
                }
            }
        }
    }

    /// An empty page: a picture of the idea, what it does, and the one button that starts it.
    @ViewBuilder
    private func screenCard(_ data: PhoneSnapshot) -> some View {
        let open = model.screen?.peerId == peer.id
        if open && !ScreenWindow.state.inWindow {
            screenLive
        } else {
        Card(padding: 28) {
            VStack(spacing: 16) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "display").font(.system(size: 76, weight: .thin)).foregroundStyle(Theme.textSecondary)
                    Image(systemName: "iphone.gen3").font(.system(size: 34, weight: .regular)).foregroundStyle(Theme.mint)
                        .offset(x: 18, y: 8)
                }
                .frame(height: 96).padding(.top, 6)
                Text(open ? "Showing \(peer.name)'s screen" : "Phone screen")
                    .font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Text(screenStatus(data))
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 440).fixedSize(horizontal: false, vertical: true)
                screenButton(data)
                if let error = model.screenError[peer.id] {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.coralText).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        }
    }

    /// The phone's screen inside the app: click and drag on it to control the phone. Window moves it to its own window.
    private var screenLive: some View {
        Card(padding: 12) {
            VStack(spacing: 12) {
                ScreenEmbedded()
                    .frame(maxWidth: .infinity).frame(height: 560)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(peer.name)'s screen").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Text("Click and drag on the picture to control the phone.")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Spacer()
                    Button("Rotate") { ScreenWindow.rotate() }.buttonStyle(SecondaryButtonStyle())
                    Button("Window") { ScreenWindow.openWindow(model: model) }.buttonStyle(SecondaryButtonStyle())
                    Button("Stop") { model.stopScreen() }.buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
                }
            }
        }
    }

    /// A dark picture area with what is showing in it, and under it the camera's name and its buttons.
    @ViewBuilder
    private var cameraCard: some View {
        let on = model.camera?.peerId == peer.id
        Card(padding: 12) {
            VStack(spacing: 12) {
                let inWindow = CameraWindow.state.inWindow
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.ink)
                    if on && !inWindow {
                        // The picture shows here first; Window moves it to its own window.
                        CameraEmbedded().clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: on ? "macwindow" : "video.slash").font(.system(size: 28, weight: .light))
                            Text(cameraPreviewText(on)).font(.system(size: 13)).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(Color.white.opacity(0.55)).padding(24)
                    }
                }
                .frame(height: on && !inWindow ? 420 : 300)
                HStack(spacing: 8) {
                    Text("\(peer.name)'s camera").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if on {
                        Button("Switch") { CameraWindow.state.torch = false; model.cameraControl("switch") }.buttonStyle(SecondaryButtonStyle())
                        if model.camera?.facing != "front" {
                            Button(CameraWindow.state.torch ? "Light off" : "Light") {
                                CameraWindow.state.torch.toggle()
                                model.cameraControl("torch")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                        Button("Rotate") { CameraWindow.rotate() }.buttonStyle(SecondaryButtonStyle())
                        Button(inWindow ? "Show window" : "Window") { CameraWindow.openWindow(model: model) }.buttonStyle(SecondaryButtonStyle())
                        Button("Stop") { model.stopCamera() }.buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
                    } else if model.cameraRequests.contains(peer.id) {
                        Button("Cancel") { model.cancelCameraRequest(for: peer.id) }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button("Start") { model.requestCamera(from: peer.id) }.buttonStyle(PrimaryButtonStyle())
                            // One phone camera is shown at a time.
                            .disabled(model.camera != nil || !peer.isConnected)
                            .help(model.camera.map { "\($0.peerName)'s camera is open. Close it first." } ?? "")
                    }
                }
                if let error = model.cameraError[peer.id] {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.coralText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        SectionLabel("Virtual camera")
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Use the phone camera in other apps. DyskLink can't be a system camera by itself, but OBS can pass it on as one.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                CameraInAppsGuide(windowTitle: "\(peer.name) camera")
            }
        }
    }

    private func cameraPreviewText(_ on: Bool) -> String {
        if on { return "Showing in its own window. Close that window to bring the picture back here." }
        if model.cameraRequests.contains(peer.id) { return "Tap the notification on the phone to start the camera." }
        return peer.isConnected ? "Off. Press Start, then tap the notification on the phone." : "Connect the phone to use its camera."
    }

    private func screenStatus(_ data: PhoneSnapshot) -> String {
        if model.screen?.peerId == peer.id { return "Showing in its own window. Close that window to bring the picture back here, or press Stop." }
        if model.screenRequests.contains(peer.id) { return "Tap the notification on the phone, then approve the Android dialog." }
        if data.features.contains("screen") { return "The phone asks for your approval every time the screen is shared." }
        return "Start from the phone with the Share the screen button, or turn on Screen requests on the phone to start from here."
    }

    @ViewBuilder
    private func screenButton(_ data: PhoneSnapshot) -> some View {
        if model.screen?.peerId == peer.id {
            Button("Stop") { model.stopScreen() }.buttonStyle(SecondaryButtonStyle(tint: Theme.coral))
        } else if model.screenRequests.contains(peer.id) {
            Button("Cancel") { model.cancelScreenRequest(for: peer.id) }.buttonStyle(SecondaryButtonStyle())
        } else if data.features.contains("screen") && peer.isConnected {
            Button("Request screen") { model.requestScreen(from: peer.id) }.buttonStyle(PrimaryButtonStyle())
                // One phone screen is shown at a time.
                .disabled(model.screen != nil)
                .help(model.screen.map { "\($0.peerName)'s screen is open. Close it first." } ?? "")
        }
    }
}


/// How to use the phone camera window in OBS, Zoom, Meet, or Teams. DyskLink can't be a system camera itself: that
/// needs a Camera Extension signed with an Apple Developer certificate.
private struct CameraInAppsGuide: View {
    let windowTitle: String
    private static let obsId = "com.obsproject.obs-studio"

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                step(1, "In OBS: Sources › + › macOS Screen Capture, set Method to Window Capture, and pick \u{201C}\(windowTitle)\u{201D}.")
                step(2, "In the camera window, turn on the clean view (or press ⌘B) so only the picture is captured.")
                step(3, "For Zoom, Meet, or Teams: click Start Virtual Camera in OBS, then choose OBS Virtual Camera as the camera in the meeting app.")
                Text("DyskLink can't appear as a camera by itself: macOS only allows that for apps signed with an Apple Developer certificate.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    if let obs = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.obsId) {
                        Button("Open OBS") { NSWorkspace.shared.openApplication(at: obs, configuration: .init()) }
                            .buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button("Get OBS") { NSWorkspace.shared.open(URL(string: "https://obsproject.com/download")!) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Use it in OBS, Zoom, Meet, or Teams").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.mintText).frame(width: 14)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
