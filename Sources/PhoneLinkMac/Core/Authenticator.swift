import CommonCrypto
import CryptoKit
import Foundation

// The authenticator: two-factor codes (TOTP, RFC 6238) kept on every paired device that turns on "Sync authenticator
// codes". The rules are in "Authenticator" in docs/PROTOCOL.md and follow Authenticator.kt in the Android core and
// authenticator.rs in the desktop app, so a change here goes there too.

/// One account. A deleted one is a tombstone with an empty secret, issuer, and name.
struct TotpAccount: Codable, Equatable, Identifiable {
    var id: String
    var issuer = ""
    var name = ""
    var secret = ""
    var algorithm = "SHA1"
    var digits = 6
    var period = 30
    var updated: Int64 = 0
    var deleted = false

    /// What the list shows: the issuer, or the name when there's no issuer.
    var title: String { issuer.isEmpty ? name : issuer }
    var entry: TotpEntry { TotpEntry(issuer: issuer, name: name, secret: secret, algorithm: algorithm, digits: digits, period: period) }
    fileprivate var tieKey: String { [issuer, name, secret, algorithm, String(digits), String(period)].joined(separator: "\n") }
}

extension TotpAccount {
    private enum Keys: String, CodingKey { case id, issuer, name, secret, algorithm, digits, period, updated, deleted }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id))
        issuer = try c.decodeIfPresent(String.self, forKey: .issuer) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        secret = try c.decodeIfPresent(String.self, forKey: .secret) ?? ""
        algorithm = try c.decodeIfPresent(String.self, forKey: .algorithm) ?? "SHA1"
        digits = try c.decodeIfPresent(Int.self, forKey: .digits) ?? 6
        period = try c.decodeIfPresent(Int.self, forKey: .period) ?? 30
        updated = try c.decodeIfPresent(Int64.self, forKey: .updated) ?? 0
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}

/// "Remove from authenticator sync" or "Allow again", written by device `by` about device `id`.
struct TotpDevice: Codable, Equatable {
    var id: String
    var name = ""
    var removed = false
    var updated: Int64 = 0
    var by = ""
}

extension TotpDevice {
    private enum Keys: String, CodingKey { case id, name, removed, updated, by }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(id: try c.decode(String.self, forKey: .id))
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        removed = try c.decodeIfPresent(Bool.self, forKey: .removed) ?? false
        updated = try c.decodeIfPresent(Int64.self, forKey: .updated) ?? 0
        by = try c.decodeIfPresent(String.self, forKey: .by) ?? ""
    }
}

/// The content of `totp.sync`.
struct TotpSync: Codable, Equatable {
    var on: Bool
    var devices: [TotpDevice] = []
    var accounts: [TotpAccount]?

    private enum Keys: String, CodingKey { case on, devices, accounts }

    init(on: Bool, devices: [TotpDevice] = [], accounts: [TotpAccount]? = nil) {
        self.on = on
        self.devices = devices
        self.accounts = accounts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        on = try c.decode(Bool.self, forKey: .on)
        devices = try c.decodeIfPresent([TotpDevice].self, forKey: .devices) ?? []
        accounts = try c.decodeIfPresent([TotpAccount].self, forKey: .accounts)
    }
}

/// What one account needs before it gets an ID.
struct TotpEntry: Codable, Equatable {
    var issuer = ""
    var name = ""
    var secret: String
    var algorithm = "SHA1"
    var digits = 6
    var period = 30
}

extension TotpEntry {
    private enum Keys: String, CodingKey { case issuer, name, secret, algorithm, digits, period }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(secret: try c.decode(String.self, forKey: .secret))
        issuer = try c.decodeIfPresent(String.self, forKey: .issuer) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        algorithm = try c.decodeIfPresent(String.self, forKey: .algorithm) ?? "SHA1"
        digits = try c.decodeIfPresent(Int.self, forKey: .digits) ?? 6
        period = try c.decodeIfPresent(Int.self, forKey: .period) ?? 30
    }
}

/// Accounts read from text, how many were left out, and why nothing could be read.
struct TotpParsed: Equatable {
    var entries: [TotpEntry] = []
    var skipped = 0
    var error: String?
}

enum Totp {
    static let maxRecords = 2000
    static let maxText = 100
    static let algorithms = ["SHA1", "SHA256", "SHA512"]
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The code at `timeMs`, or an empty string when the secret can't be read.
    static func code(secret: String, algorithm: String, digits: Int, period: Int, timeMs: Int64) -> String {
        guard let key = base32Decode(secret), !key.isEmpty, period > 0 else { return "" }
        let counter = UInt64(max(0, timeMs / 1000) / Int64(period))
        var big = counter.bigEndian
        let message = Data(bytes: &big, count: 8)
        let symmetric = SymmetricKey(data: key)
        let hash: [UInt8]
        switch algorithm {
        case "SHA256": hash = Array(HMAC<SHA256>.authenticationCode(for: message, using: symmetric))
        case "SHA512": hash = Array(HMAC<SHA512>.authenticationCode(for: message, using: symmetric))
        default: hash = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: symmetric))
        }
        let offset = Int(hash[hash.count - 1] & 0x0f)
        let binary = (UInt32(hash[offset] & 0x7f) << 24) | (UInt32(hash[offset + 1]) << 16)
            | (UInt32(hash[offset + 2]) << 8) | UInt32(hash[offset + 3])
        var modulus: UInt64 = 1
        for _ in 0..<min(max(digits, 1), 9) { modulus *= 10 }
        return String(format: "%0\(digits)llu", UInt64(binary) % modulus)
    }

    static func code(for account: TotpAccount, at timeMs: Int64) -> String {
        code(secret: account.secret, algorithm: account.algorithm, digits: account.digits, period: account.period, timeMs: timeMs)
    }

    /// Whole seconds until the code changes, from `period` down to 1.
    static func secondsLeft(period: Int, timeMs: Int64) -> Int {
        period - Int(((timeMs / 1000) % Int64(period) + Int64(period)) % Int64(period))
    }

    /// Upper case without spaces, dashes, or padding, or nil when it isn't Base32 of a usable length.
    static func normalizeSecret(_ text: String) -> String? {
        let clean = text.filter { !$0.isWhitespace && $0 != "-" && $0 != "=" }.uppercased()
        guard clean.count >= 8, clean.count <= 256, clean.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return clean
    }

    static func base32Decode(_ text: String) -> [UInt8]? {
        var out: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for char in text {
            if char == "=" || char.isWhitespace || char == "-" { continue }
            guard let value = alphabet.firstIndex(of: Character(char.uppercased())) else { return nil }
            buffer = (buffer << 5) | UInt32(value)
            bits += 5
            if bits >= 8 {
                out.append(UInt8((buffer >> UInt32(bits - 8)) & 0xff))
                bits -= 8
                buffer &= (1 << UInt32(bits)) - 1
            }
        }
        return out
    }

    static func base32Encode(_ bytes: [UInt8]) -> String {
        var out = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                out.append(alphabet[Int((buffer >> UInt32(bits - 5)) & 31)])
                bits -= 5
            }
            buffer &= (1 << UInt32(bits)) - 1
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)]) }
        return out
    }

    /// Trimmed to one line of at most `maxText` characters.
    static func cleanText(_ text: String) -> String {
        var line = ""
        var gap = false
        for char in text {
            if char == "\r" || char == "\n" || char == "\t" || char == "\r\n" {
                gap = true
            } else {
                if gap, !line.isEmpty { line.append(" ") }
                gap = false
                line.append(char)
            }
        }
        return String(line.trimmingCharacters(in: .whitespaces).prefix(maxText))
    }

    /// Nil when the entry can be saved, or what's wrong with it.
    static func check(_ entry: TotpEntry) -> String? {
        if normalizeSecret(entry.secret) == nil {
            return "That secret isn't valid. It's a Base32 key of letters A to Z and digits 2 to 7."
        } else if !algorithms.contains(entry.algorithm) {
            return "Only SHA1, SHA256, and SHA512 codes are supported."
        } else if entry.digits != 6 && entry.digits != 8 {
            return "Only 6 or 8 digit codes are supported."
        } else if !(15...300).contains(entry.period) {
            return "The code length must be between 15 and 300 seconds."
        } else if cleanText(entry.issuer).isEmpty && cleanText(entry.name).isEmpty {
            return "Give the account a name."
        }
        return nil
    }

    /// Whether a record from another device follows the rules.
    static func valid(_ account: TotpAccount) -> Bool {
        if account.id.isEmpty || account.id.count > 64 { return false }
        if account.deleted { return account.secret.isEmpty && account.issuer.isEmpty && account.name.isEmpty }
        return check(account.entry) == nil && normalizeSecret(account.secret) == account.secret
            && account.issuer.count <= maxText && account.name.count <= maxText
    }

    // MARK: Reading text

    private static func query(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&", omittingEmptySubsequences: true) {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<eq].lowercased()
            if key.isEmpty { continue }
            let value = String(pair[pair.index(after: eq)...])
            result[key] = value.removingPercentEncoding ?? value
        }
        return result
    }

    /// Accounts from an `otpauth://totp/` link, a Google Authenticator `otpauth-migration://` export, or a bare
    /// Base32 secret (with `issuer` and `name` from the form).
    static func parse(_ text: String, issuer: String = "", name: String = "") -> TotpParsed {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("otpauth-migration://") { return parseMigration(trimmed) }
        if lower.hasPrefix("otpauth://") { return parseLink(trimmed) }
        guard let secret = normalizeSecret(trimmed) else {
            return TotpParsed(error: "Paste an otpauth:// link or a Base32 secret.")
        }
        let entry = TotpEntry(issuer: cleanText(issuer), name: cleanText(name), secret: secret)
        if let error = check(entry) { return TotpParsed(error: error) }
        return TotpParsed(entries: [entry])
    }

    private static func parseLink(_ text: String) -> TotpParsed {
        let rest = String(text.dropFirst("otpauth://".count))
        let kind = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? rest
        let afterKind = rest.contains("/") ? String(rest[rest.index(after: rest.firstIndex(of: "/")!)...]) : ""
        switch kind.lowercased() {
        case "totp": break
        case "hotp": return TotpParsed(skipped: 1, error: "Counter-based (HOTP) codes aren't supported.")
        default: return TotpParsed(error: "That link can't be read.")
        }
        let parts = afterKind.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = parts.first.map(String.init) ?? ""
        let params = query(parts.count > 1 ? String(parts[1]) : "")
        let label = path.removingPercentEncoding ?? path
        var labelIssuer = ""
        var account = label.trimmingCharacters(in: .whitespaces)
        if let colon = label.firstIndex(of: ":") {
            labelIssuer = label[..<colon].trimmingCharacters(in: .whitespaces)
            account = label[label.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let secret = params["secret"].flatMap(normalizeSecret) else {
            return TotpParsed(error: "The link has no valid secret.")
        }
        let entry = TotpEntry(
            issuer: cleanText(params["issuer"] ?? labelIssuer), name: cleanText(account), secret: secret,
            algorithm: (params["algorithm"] ?? "SHA1").uppercased().replacingOccurrences(of: "-", with: ""),
            digits: params["digits"].flatMap(Int.init) ?? 6, period: params["period"].flatMap(Int.init) ?? 30)
        if let error = check(entry) { return TotpParsed(skipped: 1, error: error) }
        return TotpParsed(entries: [entry])
    }

    private static func parseMigration(_ text: String) -> TotpParsed {
        let raw = text.firstIndex(of: "?").map { String(text[text.index(after: $0)...]) } ?? ""
        guard let data = query(raw)["data"]?.replacingOccurrences(of: " ", with: "+") else {
            return TotpParsed(error: "That export can't be read.")
        }
        var padded = data
        while padded.count % 4 != 0 { padded += "=" }
        guard let bytes = Data(base64Encoded: padded) else { return TotpParsed(error: "That export can't be read.") }
        var entries: [TotpEntry] = []
        var skipped = 0
        let ok = protoFields([UInt8](bytes)) { field, value in
            if field == 1, case .bytes(let inner) = value {
                if let entry = migrationEntry(inner), check(entry) == nil { entries.append(entry) } else { skipped += 1 }
            }
        }
        if !ok { return TotpParsed(error: "That export can't be read.") }
        return TotpParsed(entries: entries, skipped: skipped,
                          error: entries.isEmpty ? "The export has no time-based codes." : nil)
    }

    private static func migrationEntry(_ bytes: [UInt8]) -> TotpEntry? {
        var secret: [UInt8] = []
        var name = ""
        var issuer = ""
        var algorithm: UInt64 = 1
        var digits: UInt64 = 1
        var kind: UInt64 = 2
        let ok = protoFields(bytes) { field, value in
            switch (field, value) {
            case (1, .bytes(let b)): secret = b
            case (2, .bytes(let b)): name = String(decoding: b, as: UTF8.self)
            case (3, .bytes(let b)): issuer = String(decoding: b, as: UTF8.self)
            case (4, .number(let n)): algorithm = n
            case (5, .number(let n)): digits = n
            case (6, .number(let n)): kind = n
            default: break
            }
        }
        guard ok, kind != 1 else { return nil }
        let algo: String
        switch algorithm {
        case 0, 1: algo = "SHA1"
        case 2: algo = "SHA256"
        case 3: algo = "SHA512"
        default: return nil
        }
        let count: Int
        switch digits {
        case 0, 1: count = 6
        case 2: count = 8
        default: return nil
        }
        let prefix = name.firstIndex(of: ":").map { String(name[..<$0]) } ?? ""
        var account = name
        if !prefix.isEmpty, issuer.isEmpty || prefix == issuer, let colon = name.firstIndex(of: ":") {
            account = name[name.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return TotpEntry(issuer: cleanText(issuer.isEmpty ? prefix : issuer), name: cleanText(account),
                         secret: base32Encode(secret), algorithm: algo, digits: count, period: 30)
    }

    private enum ProtoField {
        case number(UInt64)
        case bytes([UInt8])
    }

    /// Reads the few protobuf wire types the migration export uses. False when the bytes are damaged.
    private static func protoFields(_ bytes: [UInt8], _ each: (Int, ProtoField) -> Void) -> Bool {
        var at = 0
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                guard at < bytes.count, shift < 64 else { return nil }
                let byte = bytes[at]
                at += 1
                result |= UInt64(byte & 0x7f) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
        }
        while at < bytes.count {
            guard let tag = varint() else { return false }
            let field = Int(tag >> 3)
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return false }
                each(field, .number(value))
            case 2:
                guard let length = varint(), length <= UInt64(bytes.count - at) else { return false }
                each(field, .bytes(Array(bytes[at..<(at + Int(length))])))
                at += Int(length)
            case 1:
                guard at + 8 <= bytes.count else { return false }
                at += 8
            case 5:
                guard at + 4 <= bytes.count else { return false }
                at += 4
            default: return false
            }
        }
        return true
    }
}

// MARK: - Merging

enum TotpMerge {
    /// The larger `updated` wins; on a tie a tombstone wins, then the larger of the two records as UTF-8 text.
    static func wins(_ theirs: TotpAccount, over mine: TotpAccount) -> Bool {
        if theirs.updated != mine.updated { return theirs.updated > mine.updated }
        if theirs.deleted != mine.deleted { return theirs.deleted }
        return Array(mine.tieKey.utf8).lexicographicallyPrecedes(Array(theirs.tieKey.utf8))
    }

    /// The merged list, or nil when nothing changed.
    static func accounts(_ local: [TotpAccount], _ incoming: [TotpAccount]) -> [TotpAccount]? {
        var list = local
        var index = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($1.id, $0) })
        var changed = false
        for record in incoming.prefix(Totp.maxRecords) {
            guard Totp.valid(record) else { continue }
            if let i = index[record.id] {
                guard wins(record, over: list[i]) else { continue }
                list[i] = record
            } else {
                guard list.count < Totp.maxRecords else { continue }
                index[record.id] = list.count
                list.append(record)
            }
            changed = true
        }
        return changed ? list : nil
    }

    /// The merged list, or nil when nothing changed. A record a device wrote about itself is skipped.
    static func devices(_ local: [TotpDevice], _ incoming: [TotpDevice]) -> [TotpDevice]? {
        var list = local
        var changed = false
        for record in incoming.prefix(Totp.maxRecords) {
            if record.id.isEmpty || record.by.isEmpty || record.by == record.id || record.id.count > 64
                || record.name.count > Totp.maxText { continue }
            if let i = list.firstIndex(where: { $0.id == record.id }) {
                let mine = list[i]
                guard record.updated > mine.updated || (record.updated == mine.updated && record.removed && !mine.removed) else { continue }
                list[i] = record
            } else {
                guard list.count < Totp.maxRecords else { continue }
                list.append(record)
            }
            changed = true
        }
        return changed ? list : nil
    }
}

// MARK: - The book

/// A paired device as the authenticator last heard from it.
struct TotpPeer: Codable, Equatable {
    var name: String
    var platform = ""
    var on = false
    var seen: Int64 = 0
}

extension TotpPeer {
    private enum Keys: String, CodingKey { case name, platform, on, seen }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(name: try c.decode(String.self, forKey: .name))
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? false
        seen = try c.decodeIfPresent(Int64.self, forKey: .seen) ?? 0
    }
}

/// What the vault holds. `acted` is the `updated` of the last removal of this device that was acted on.
struct TotpState: Codable, Equatable {
    var on = false
    var accounts: [TotpAccount] = []
    var devices: [TotpDevice] = []
    var peers: [String: TotpPeer] = [:]
    var acted: Int64 = 0
    var removedBy: String?

    init() {}

    private enum Keys: String, CodingKey { case on, accounts, devices, peers, acted, removedBy }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? false
        accounts = try c.decodeIfPresent([TotpAccount].self, forKey: .accounts) ?? []
        devices = try c.decodeIfPresent([TotpDevice].self, forKey: .devices) ?? []
        peers = try c.decodeIfPresent([String: TotpPeer].self, forKey: .peers) ?? [:]
        acted = try c.decodeIfPresent(Int64.self, forKey: .acted) ?? 0
        removedBy = try c.decodeIfPresent(String.self, forKey: .removedBy)
    }

    /// The accounts the list shows, by name.
    var live: [TotpAccount] {
        accounts.filter { !$0.deleted }.sorted {
            ($0.title.lowercased(), $0.name.lowercased()) < ($1.title.lowercased(), $1.name.lowercased())
        }
    }
}

/// Keeps the state encrypted: the Keychain holds the key of the file.
protocol TotpVault {
    /// Nil when nothing was saved yet. Throws when the store can't be read.
    func load() throws -> String?
    func save(_ json: String) throws
}

final class MemoryTotpVault: TotpVault {
    var text: String?
    init(_ text: String? = nil) { self.text = text }
    func load() throws -> String? { text }
    func save(_ json: String) throws { text = json }
}

/// Where the 32-byte key of the file comes from.
protocol TotpKeySource {
    func key() throws -> SymmetricKey
}

struct TotpVaultError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A key in a file next to the data, for tests only.
struct TotpFileKey: TotpKeySource {
    let url: URL
    func key() throws -> SymmetricKey {
        if let text = try? String(contentsOf: url, encoding: .utf8),
           let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        try key.withUnsafeBytes { Data($0) }.base64EncodedString().write(to: url, atomically: true, encoding: .utf8)
        return key
    }
}

/// The key in the Keychain, as a generic password of this app.
struct TotpKeychainKey: TotpKeySource {
    func key() throws -> SymmetricKey {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "DyskLink",
            kSecAttrAccount as String: "authenticator-key",
        ]
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else {
            throw TotpVaultError(message: "The Keychain refused the key (code \(status)). Unlock the Keychain and try again.")
        }
        let key = SymmetricKey(size: .bits256)
        var add = base
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw TotpVaultError(message: "The key couldn't be kept in the Keychain (code \(added)).")
        }
        return key
    }
}

/// An AES-256-GCM file: the nonce, then the sealed text and its tag. The key is asked only when the file is read or
/// written, and kept in memory after that.
final class TotpFileVault: TotpVault {
    private let url: URL
    private let source: TotpKeySource
    private var cached: SymmetricKey?
    private static let aad = Data("dysklink-authenticator".utf8)

    init(url: URL, source: TotpKeySource) {
        self.url = url
        self.source = source
    }

    private func key() throws -> SymmetricKey {
        if let cached { return cached }
        let key = try source.key()
        cached = key
        return key
    }

    func load() throws -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let box = try? AES.GCM.SealedBox(combined: data)
        guard let box, let plain = try? AES.GCM.open(box, using: try key(), authenticating: Self.aad) else {
            throw TotpVaultError(message: "The authenticator file can't be opened with the key in the Keychain.")
        }
        return String(data: plain, encoding: .utf8)
    }

    func save(_ json: String) throws {
        let sealed = try AES.GCM.seal(Data(json.utf8), using: try key(), authenticating: Self.aad)
        guard let combined = sealed.combined else { throw TotpVaultError(message: "Couldn't encrypt.") }
        try combined.write(to: url, options: .atomic)
    }
}

typealias TotpOutgoing = [(peer: String, sync: TotpSync)]

/// The sync rules for one device. What to send comes back as a list. Used on the main thread only.
final class TotpBook {
    private struct Link {
        var on = false
        var sentAccounts = false
    }

    private let selfId: String
    private let vault: TotpVault
    private let now: () -> Int64
    private(set) var state = TotpState()
    private var links: [String: Link] = [:]
    private var loaded = true
    /// Why the vault couldn't be read or written, shown in the app. Nil when it works.
    private(set) var vaultError: String?
    /// Called after every change.
    var onChange: (() -> Void)?

    init(selfId: String, vault: TotpVault, now: @escaping () -> Int64 = Totp.nowMs) {
        self.selfId = selfId
        self.vault = vault
        self.now = now
        switch Self.read(vault) {
        case .success(let old): state = old ?? TotpState()
        case .failure(let error):
            vaultError = error.message
            loaded = false
        }
    }

    private static func read(_ vault: TotpVault) -> Result<TotpState?, TotpVaultError> {
        do {
            guard let text = try vault.load() else { return .success(nil) }
            guard let state = try? JSONDecoder().decode(TotpState.self, from: Data(text.utf8)) else {
                return .failure(TotpVaultError(message: "The authenticator file can't be read."))
            }
            return .success(state)
        } catch {
            return .failure(TotpVaultError(message: "The authenticator couldn't be read: \(error.localizedDescription)"))
        }
    }

    var connected: Set<String> { Set(links.keys) }

    /// Whether another device removed this one (it can't turn sync on until it's allowed again).
    var removed: Bool { removedNow }
    private var removedNow: Bool { state.devices.contains { $0.id == selfId && $0.removed } }

    func isRemoved(_ peer: String) -> Bool { state.devices.contains { $0.id == peer && $0.removed } }

    private func change(_ block: () -> TotpOutgoing) -> TotpOutgoing {
        let before = state
        let out = block()
        if state != before {
            if !loaded {
                // What's in the vault couldn't be read before. Once it can, it's merged in, never written over.
                switch Self.read(vault) {
                case .success(let old):
                    if var old {
                        if let list = TotpMerge.accounts(old.accounts, state.accounts) { old.accounts = list }
                        if let list = TotpMerge.devices(old.devices, state.devices) { old.devices = list }
                        old.peers.merge(state.peers) { _, new in new }
                        state = old
                    }
                    loaded = true
                    vaultError = nil
                case .failure(let error):
                    vaultError = error.message
                }
            }
            if loaded {
                do {
                    try vault.save(String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
                    vaultError = nil
                } catch {
                    vaultError = "The authenticator couldn't be saved: \(error.localizedDescription)"
                }
            }
            onChange?()
        }
        return out
    }

    private func sendsAccounts(to peer: String) -> Bool {
        state.on && !removedNow && links[peer]?.on == true && !isRemoved(peer)
    }

    private func outgoing(to peer: String) -> TotpSync {
        var accounts: [TotpAccount]?
        if sendsAccounts(to: peer) {
            links[peer]?.sentAccounts = true
            accounts = state.accounts
        }
        return TotpSync(on: state.on, devices: state.devices, accounts: accounts)
    }

    private func broadcast() -> TotpOutgoing { links.keys.sorted().map { ($0, outgoing(to: $0)) } }

    /// A paired phone or computer that lists `totp-sync` said hello or finished pairing.
    func peerReady(_ peer: String, name: String, platform: String) -> TotpOutgoing {
        change {
            links[peer] = Link()
            let on = state.peers[peer]?.on ?? false
            state.peers[peer] = TotpPeer(name: name, platform: platform, on: on, seen: now())
            return [(peer, outgoing(to: peer))]
        }
    }

    func peerGone(_ peer: String) { links[peer] = nil }

    /// The peer was unpaired: it leaves the list here, and nothing else changes.
    func forget(_ peer: String) {
        _ = change {
            links[peer] = nil
            state.peers[peer] = nil
            return []
        }
    }

    func received(from peer: String, _ sync: TotpSync) -> TotpOutgoing {
        change {
            guard links[peer] != nil, !isRemoved(peer) else { return [] }
            let wasOn = links[peer]!.on
            let sent = links[peer]!.sentAccounts
            links[peer]!.on = sync.on
            if var known = state.peers[peer], known.on != sync.on {
                known.on = sync.on
                known.seen = now()
                state.peers[peer] = known
            }
            var changed = false
            if let list = TotpMerge.devices(state.devices, sync.devices) {
                state.devices = list
                changed = true
            }
            if let mine = state.devices.first(where: { $0.id == selfId }), mine.updated > state.acted {
                if mine.removed {
                    state.on = false
                    state.accounts = []
                    state.removedBy = mine.by
                } else {
                    state.removedBy = nil
                }
                state.acted = mine.updated
                changed = true
            }
            if state.on, sync.on, !removedNow, let incoming = sync.accounts,
               let list = TotpMerge.accounts(state.accounts, incoming) {
                state.accounts = list
                changed = true
            }
            if changed { return broadcast() }
            if sync.on, !wasOn || !sent, sendsAccounts(to: peer) { return [(peer, outgoing(to: peer))] }
            return []
        }
    }

    /// `ok` is false when this device was removed from sync by another one.
    func setOn(_ on: Bool) -> (ok: Bool, out: TotpOutgoing) {
        var ok = true
        let out = change {
            if on, removedNow {
                ok = false
                return []
            }
            if state.on == on { return [] }
            state.on = on
            return broadcast()
        }
        return (ok, out)
    }

    /// Adds what isn't there yet (same secret, issuer, and name). Returns how many were added.
    func add(_ entries: [TotpEntry]) -> (added: Int, out: TotpOutgoing) {
        var added = 0
        let out = change {
            for entry in entries {
                guard Totp.check(entry) == nil, let secret = Totp.normalizeSecret(entry.secret) else { continue }
                let issuer = Totp.cleanText(entry.issuer)
                let name = Totp.cleanText(entry.name)
                if state.accounts.contains(where: { !$0.deleted && $0.secret == secret && $0.issuer == issuer && $0.name == name }) { continue }
                if state.accounts.count >= Totp.maxRecords { break }
                state.accounts.append(TotpAccount(id: UUID().uuidString.lowercased(), issuer: issuer, name: name, secret: secret,
                                                  algorithm: entry.algorithm, digits: entry.digits, period: entry.period,
                                                  updated: now(), deleted: false))
                added += 1
            }
            return added == 0 ? [] : broadcast()
        }
        return (added, out)
    }

    func rename(_ id: String, issuer: String, name: String) -> TotpOutgoing {
        let issuer = Totp.cleanText(issuer)
        let name = Totp.cleanText(name)
        return change {
            guard let i = state.accounts.firstIndex(where: { $0.id == id && !$0.deleted }) else { return [] }
            if (issuer.isEmpty && name.isEmpty) || (state.accounts[i].issuer == issuer && state.accounts[i].name == name) { return [] }
            state.accounts[i].issuer = issuer
            state.accounts[i].name = name
            state.accounts[i].updated = max(now(), state.accounts[i].updated + 1)
            return broadcast()
        }
    }

    func delete(_ id: String) -> TotpOutgoing {
        change {
            guard let i = state.accounts.firstIndex(where: { $0.id == id && !$0.deleted }) else { return [] }
            state.accounts[i] = TotpAccount(id: id, updated: max(now(), state.accounts[i].updated + 1), deleted: true)
            return broadcast()
        }
    }

    /// "Remove from authenticator sync" (`removed` true) or "Allow again" for another device.
    func setRemoved(_ device: String, name: String, removed: Bool) -> TotpOutgoing {
        change {
            guard device != selfId, !device.isEmpty else { return [] }
            let old = state.devices.first { $0.id == device }
            if (old?.removed ?? false) == removed { return [] }
            let record = TotpDevice(id: device, name: Totp.cleanText(name), removed: removed,
                                    updated: max(now(), (old?.updated ?? 0) + 1), by: selfId)
            state.devices.removeAll { $0.id == device }
            state.devices.append(record)
            return broadcast()
        }
    }
}

// MARK: - Backups

/// The password-protected backup file (`.dysklink-2fa`), the same on every platform.
enum TotpBackup {
    static let format = "dysklink-authenticator"
    static let iterations = 310_000
    static let fileExtension = "dysklink-2fa"

    private struct File: Codable {
        var format: String
        var version: Int
        var kdf: String
        var iterations: Int
        var salt: String
        var nonce: String
        var data: String
    }

    private struct Content: Codable { var accounts: [TotpEntry] }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func key(_ password: String, salt: Data, iterations: Int) -> SymmetricKey? {
        var derived = [UInt8](repeating: 0, count: 32)
        let password = Array(password.utf8)
        let status = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password.map { Int8(bitPattern: $0) }, password.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &derived, derived.count)
        }
        return status == kCCSuccess ? SymmetricKey(data: derived) : nil
    }

    static func export(_ entries: [TotpEntry], password: String) throws -> String {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        guard let key = key(password, salt: salt, iterations: iterations) else { throw Failure(message: "Couldn't use that password.") }
        let sealed = try AES.GCM.seal(try JSONEncoder().encode(Content(accounts: entries)), using: key)
        let file = File(format: format, version: 1, kdf: "PBKDF2-SHA256", iterations: iterations,
                        salt: salt.base64EncodedString(), nonce: Data(sealed.nonce).base64EncodedString(),
                        data: (sealed.ciphertext + sealed.tag).base64EncodedString())
        return String(decoding: try JSONEncoder().encode(file), as: UTF8.self)
    }

    /// The accounts in a backup. The error is for the user.
    static func `import`(_ text: String, password: String) throws -> [TotpEntry] {
        guard let file = try? JSONDecoder().decode(File.self, from: Data(text.utf8)), file.format == format else {
            throw Failure(message: "That isn't a DyskLink authenticator backup.")
        }
        guard file.version == 1, file.kdf == "PBKDF2-SHA256", file.iterations > 0, file.iterations <= 10_000_000 else {
            throw Failure(message: "This backup is from a newer version of DyskLink.")
        }
        let wrong = Failure(message: "Wrong password, or the file is damaged.")
        guard let salt = Data(base64Encoded: file.salt), let nonce = Data(base64Encoded: file.nonce),
              let data = Data(base64Encoded: file.data), data.count >= 16,
              let key = key(password, salt: salt, iterations: file.iterations),
              let sealedNonce = try? AES.GCM.Nonce(data: nonce),
              let box = try? AES.GCM.SealedBox(nonce: sealedNonce, ciphertext: data.dropLast(16), tag: data.suffix(16)),
              let plain = try? AES.GCM.open(box, using: key) else { throw wrong }
        guard let content = try? JSONDecoder().decode(Content.self, from: plain) else {
            throw Failure(message: "That backup can't be read.")
        }
        return content.accounts.filter { Totp.check($0) == nil }
    }
}
