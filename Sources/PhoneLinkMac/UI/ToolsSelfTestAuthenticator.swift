#if DEBUG
import Foundation

/// The authenticator: RFC 6238 vectors, links, merging, sync between books, removing a device, and backups.
@MainActor
enum AuthenticatorSelfTest {
    private static func b32(_ text: String) -> String { Totp.base32Encode(Array(text.utf8)) }

    /// Moves what each book decided to send until nothing is left.
    private static func settle(_ books: [String: TotpBook], _ first: [(from: String, out: TotpOutgoing)]) {
        var queue = first
        var steps = 0
        while !queue.isEmpty, steps < 200 {
            steps += 1
            let (from, out) = queue.removeFirst()
            for (to, sync) in out {
                guard let book = books[to] else { continue }
                queue.append((to, book.received(from: from, sync)))
            }
        }
    }

    static func run(_ check: (String, Bool) -> Void) {
        let sha1 = b32("12345678901234567890")
        let sha256 = b32("12345678901234567890123456789012")
        let sha512 = b32("1234567890123456789012345678901234567890123456789012345678901234")
        check("totp rfc6238 sha1", Totp.code(secret: sha1, algorithm: "SHA1", digits: 8, period: 30, timeMs: 59_000) == "94287082")
        check("totp rfc6238 sha256", Totp.code(secret: sha256, algorithm: "SHA256", digits: 8, period: 30, timeMs: 59_000) == "46119246")
        check("totp rfc6238 sha512", Totp.code(secret: sha512, algorithm: "SHA512", digits: 8, period: 30, timeMs: 59_000) == "90693936")
        check("totp six digits", Totp.code(secret: sha1, algorithm: "SHA1", digits: 6, period: 30, timeMs: 1_111_111_109_000) == "081804")
        check("totp seconds left", Totp.secondsLeft(period: 30, timeMs: 59_000) == 1 && Totp.secondsLeft(period: 30, timeMs: 60_000) == 30)
        check("totp base32 round trip", Totp.base32Decode(Totp.base32Encode([1, 2, 3, 250, 9])) == [1, 2, 3, 250, 9])

        let link = Totp.parse("otpauth://totp/GitHub:me%40example.com?secret=jbsw y3dp-ehpk3pxp&issuer=GitHub&digits=8&period=60&algorithm=SHA256")
        check("totp link", link.entries.first.map { $0.issuer == "GitHub" && $0.name == "me@example.com" && $0.secret == "JBSWY3DPEHPK3PXP"
            && $0.digits == 8 && $0.period == 60 && $0.algorithm == "SHA256" } == true)
        check("totp hotp refused", Totp.parse("otpauth://hotp/x?secret=JBSWY3DPEHPK3PXP").error != nil)
        check("totp bad secret", Totp.parse("not a secret!").error != nil)
        check("totp bare secret", Totp.parse("jbswy3dp ehpk3pxp", issuer: "A", name: "b").entries.first?.secret == "JBSWY3DPEHPK3PXP")

        // Merging
        let a = TotpAccount(id: "1", issuer: "A", name: "x", secret: "JBSWY3DPEHPK3PXP", updated: 10)
        var newer = a
        newer.issuer = "B"
        newer.updated = 20
        check("merge newer wins", TotpMerge.accounts([a], [newer])?.first?.issuer == "B")
        check("merge older loses", TotpMerge.accounts([newer], [a]) == nil)
        let tomb = TotpAccount(id: "1", updated: 10, deleted: true)
        check("merge tombstone wins a tie", TotpMerge.accounts([a], [tomb])?.first?.deleted == true)
        check("merge skips invalid", TotpMerge.accounts([], [TotpAccount(id: "2", issuer: "A", secret: "bad", updated: 5)]) == nil)

        // Sync between two books
        var clockA: Int64 = 1000
        var clockB: Int64 = 1000
        let va = MemoryTotpVault(), vb = MemoryTotpVault()
        let ba = TotpBook(selfId: "A", vault: va, now: { clockA += 1; return clockA })
        let bb = TotpBook(selfId: "B", vault: vb, now: { clockB += 1; return clockB })
        let books = ["A": ba, "B": bb]
        _ = ba.add([TotpEntry(issuer: "GitHub", name: "me", secret: "JBSWY3DPEHPK3PXP")])
        settle(books, [("A", ba.peerReady("B", name: "B", platform: "macos")), ("B", bb.peerReady("A", name: "A", platform: "macos"))])
        check("sync off moves nothing", bb.state.accounts.isEmpty)
        settle(books, [("A", ba.setOn(true).out), ("B", bb.setOn(true).out)])
        check("sync copies accounts", bb.state.live.count == 1 && bb.state.live.first?.issuer == "GitHub")
        let id = ba.state.live[0].id
        settle(books, [("B", bb.delete(id))])
        check("sync deletes everywhere", ba.state.live.isEmpty)
        settle(books, [("A", ba.add([TotpEntry(issuer: "Mail", name: "me", secret: "JBSWY3DPEHPK3PXP")]).out)])
        check("sync adds later", bb.state.live.count == 1)

        // Removing a device wipes it, and it can't turn sync back on until allowed
        settle(books, [("A", ba.setRemoved("B", name: "B", removed: true))])
        check("removed device is wiped", bb.state.accounts.isEmpty && !bb.state.on && bb.removed && bb.state.removedBy == "A")
        check("removed device can't turn on", !bb.setOn(true).ok)
        settle(books, [("A", ba.setRemoved("B", name: "B", removed: false))])
        check("allowed again", !bb.removed && bb.setOn(true).ok)

        // Backups
        let entries = [TotpEntry(issuer: "A", name: "b", secret: "JBSWY3DPEHPK3PXP", algorithm: "SHA256", digits: 8, period: 60)]
        let file = try? TotpBackup.export(entries, password: "pw")
        check("backup round trip", file.flatMap { try? TotpBackup.import($0, password: "pw") } == entries)
        check("backup wrong password", file.flatMap { try? TotpBackup.import($0, password: "no") } == nil)

        // The file vault
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dl-totp-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let vault = TotpFileVault(url: dir.appendingPathComponent("v.bin"), source: TotpFileKey(url: dir.appendingPathComponent("k")))
        _ = try? vault.save("{\"on\":true}")
        let again = TotpFileVault(url: dir.appendingPathComponent("v.bin"), source: TotpFileKey(url: dir.appendingPathComponent("k")))
        check("file vault round trip", (try? again.load()) == "{\"on\":true}")
        let raw = (try? Data(contentsOf: dir.appendingPathComponent("v.bin"))) ?? Data()
        check("file vault is encrypted", !String(decoding: raw, as: UTF8.self).contains("true"))
        try? FileManager.default.removeItem(at: dir)
    }
}
#endif
