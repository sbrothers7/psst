import CryptoKit
import Foundation

// MARK: - End-to-end encryption (private rooms)
//
// Each Mac has a long-lived X25519 key. A private-room message is sealed once with a fresh key K (ChaCha20-Poly1305);
// K is then sealed for each member with the key derived from sender × member. The member copy authenticates the room,
// the sender's name and a hash of the ciphertext, so a host that edits, moves or relabels a message makes it fail to open.
// ponytail: static keys, so no forward secrecy; a stolen identity file opens old captured messages. Fine for casual LAN chat.

typealias Identity = Curve25519.KeyAgreement.PrivateKey

func publicKey(_ me: Identity) -> String { me.publicKey.rawRepresentation.base64EncodedString() }

func validKey(_ k: String?) -> String? {
    guard let k, let d = Data(base64Encoded: k), d.count == 32 else { return nil }
    return k
}

/// Short code two people compare in person to be sure no one is in the middle.
func fingerprint(_ key: String) -> String {
    let hex = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    return stride(from: 0, to: hex.count, by: 4).map { i in
        String(hex[hex.index(hex.startIndex, offsetBy: i)..<hex.index(hex.startIndex, offsetBy: i + 4)])
    }.joined(separator: " ")
}

/// Same key on both ends: me × them == them × me.
func pairKey(_ me: Identity, _ them: String, for use: String = "psst-e2ee-v1") -> SymmetricKey? {
    guard let d = Data(base64Encoded: them), let pub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: d),
          let secret = try? me.sharedSecretFromKeyAgreement(with: pub) else { return nil }
    return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(use.utf8), sharedInfo: Data(), outputByteCount: 32)
}

func binding(_ room: String, _ from: String, _ ct: Data) -> Data {
    Data("\(room)\n\(from)\n".utf8) + Data(SHA256.hash(data: ct))
}

/// Encrypts `text` so only `members` (name -> public key) can read it.
func seal(_ text: String, room: String, from: String, to members: [String: String], with me: Identity) -> (ct: String, wraps: [String: String])? {
    let k = SymmetricKey(size: .bits256)
    guard let ct = try? ChaChaPoly.seal(Data(text.utf8), using: k).combined else { return nil }
    let raw = k.withUnsafeBytes { Data($0) }, aad = binding(room, from, ct)
    var wraps: [String: String] = [:]
    for (name, key) in members {
        if let pk = pairKey(me, key), let w = try? ChaChaPoly.seal(raw, using: pk, authenticating: aad).combined {
            wraps[name] = w.base64EncodedString()
        }
    }
    return (ct.base64EncodedString(), wraps)
}

/// Opens a message sealed by `senderKey`'s owner; nil if it wasn't for me or anything was changed on the way.
func open(ct: String, wrap: String, room: String, from: String, senderKey: String, with me: Identity) -> String? {
    guard let c = Data(base64Encoded: ct), let w = Data(base64Encoded: wrap), let pk = pairKey(me, senderKey),
          let raw = try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: w), using: pk, authenticating: binding(room, from, c)),
          let text = try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: c), using: SymmetricKey(data: raw))
    else { return nil }
    return String(data: text, encoding: .utf8)
}

/// What a private-room message is sealed to: its room, and for a reaction, poll or vote also what it is and what it's
/// for, so a host can't turn one into another. A plain message: the room alone, as before.
func sealedRoom(_ room: String, kind: String?, re: String?) -> String { kind.map { "\(room)\n\($0)\n\(re ?? "")" } ?? room }

/// Trust on first use: the first key seen for a name is remembered. Returns false if `key` differs from it.
func pinned(_ pins: inout [String: String], _ name: String, _ key: String) -> Bool {
    if let old = pins[name] { return old == key }
    pins[name] = key
    return true
}

/// Earlier names of the Mac now called `name`: names kept with the same key that aren't online. What this Mac kept
/// under them (friend, block, nickname) moves to `name`; renames missed while away all land on the newest name.
/// Moving them waits for ownerProof: anyone can send someone's public key, as they can their name#tag.
func formerNames(of name: String, key: String, pins: [String: String], online: Set<String>) -> [String] {
    guard pins[name] == nil || pins[name] == key else { return [] }  // the name was someone else's: the key warning says so
    return pins.filter { $0.value == key && $0.key != name && !online.contains($0.key) }.keys.sorted()
}

/// The answer to "do you own your key?": a code only the key's owner and the one asking can make (their key x mine),
/// over the asker's one-time code and the name the owner goes by, so it can't be replayed or passed on for another name.
func ownerProof(_ code: String, name: String, me: Identity, them: String) -> String? {
    guard let k = pairKey(me, them, for: "psst-owner-v1") else { return nil }
    return Data(HMAC<SHA256>.authenticationCode(for: Data("\(code)\n\(name)".utf8), using: k)).base64EncodedString()
}

/// The host's first word on every new line: a code only the owner of an identity can make, over both of that line's
/// one-time keys (the dialling side's first), so a Mac in the middle can't pass it on as its own. The host makes it
/// with its identity and the dialler's one-time key; the dialler checks it with its one-time key and the host's identity.
func hostProof(_ me: Identity, _ them: String, line: Data) -> String? {
    guard let k = pairKey(me, them, for: "psst-host-v1") else { return nil }
    return Data(HMAC<SHA256>.authenticationCode(for: line, using: k)).base64EncodedString()
}

/// This Mac's identity, in a file only this user can read. Created on first launch.
// ponytail: not the Keychain; ad-hoc signing changes with every update, so Keychain would ask for a password each time.
func loadIdentity() -> Identity {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Psst")
    let file = dir.appendingPathComponent("identity.key")
    if let d = try? Data(contentsOf: file), let k = try? Identity(rawRepresentation: d) { return k }
    let k = Identity()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: file.path, contents: k.rawRepresentation, attributes: [.posixPermissions: 0o600])
    return k
}
