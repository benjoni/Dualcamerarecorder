// make_license.swift – makes a Benjoni Video Assist licence for one Mac.
//
// Usage (from the repository root):
//   swift tools/make_license.swift --name "Jan Novak" --mac ABCD-EFGH-JKMN-PQRS --days 30
//       → "Benjoni Video Assist License – Jan Novak.dcrlicense" on the Desktop (send it to the tester)
//   swift tools/make_license.swift --extends "Benjoni Video Assist License – Jan Novak.dcrlicense" --days 30
//       → the next period for the same Mac and name: the days are added to the end of that licence (or to now,
//         when it has already expired), so buying before the end loses nothing
//   swift tools/make_license.swift --show-public-key
//
// The tester's Mac ID is shown in the app (Benjoni Video Assist → License…). The licence is valid on that Mac only,
// for the given number of days from now.
//
// Signing key: ~/Library/Application Support/DualCamRecorder License Key/private.key – created on the first run,
// NEVER in the repository. Back it up (password manager): without it no new licences can be made for the
// released app. Its public half is License.publicKey in DualCamRecorder/App/License.swift.

import Foundation
import CryptoKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

// MARK: - Key

let keyFolder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/DualCamRecorder License Key", isDirectory: true)
let keyFile = keyFolder.appendingPathComponent("private.key")

func signingKey() -> Curve25519.Signing.PrivateKey {
    if let text = try? String(contentsOf: keyFile, encoding: .utf8),
       let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("\(keyFile.path) is not a valid key") }
        return key
    }
    let key = Curve25519.Signing.PrivateKey()
    do {
        try FileManager.default.createDirectory(at: keyFolder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try key.rawRepresentation.base64EncodedString().write(to: keyFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    } catch {
        fail("cannot save the key: \(error.localizedDescription)")
    }
    FileHandle.standardError.write(Data("New signing key saved to \(keyFile.path) – back it up.\n".utf8))
    return key
}

// MARK: - Arguments

var name = "", mac = "", days = 0, showPublicKey = false, extends = ""
var outFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
var args = CommandLine.arguments.dropFirst().makeIterator()
while let arg = args.next() {
    switch arg {
    case "--name": name = args.next() ?? ""
    case "--mac": mac = args.next() ?? ""
    case "--days": days = Int(args.next() ?? "") ?? 0
    case "--extends": extends = args.next() ?? ""
    case "--out": outFolder = URL(fileURLWithPath: args.next() ?? ".", isDirectory: true)
    case "--show-public-key": showPublicKey = true
    default: fail("unknown argument \(arg)")
    }
}

let key = signingKey()
if showPublicKey {
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}

// --extends: Mac and name from the earlier licence (checked with this key), the new period starts at its end.
let iso = ISO8601DateFormatter()
let now = Date()
var periodStart = now
if !extends.isEmpty {
    guard let text = try? String(contentsOfFile: (extends as NSString).expandingTildeInPath, encoding: .utf8) else {
        fail("cannot read \(extends)")
    }
    func base64urlDecode(_ part: Substring) -> Data? {
        var s = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
    let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
    guard parts.count == 3, parts[0] == "DCR1", let json = base64urlDecode(parts[1]), let signature = base64urlDecode(parts[2]),
          key.publicKey.isValidSignature(signature, for: json),
          let old = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let oldMachine = old["machine"] as? String, let oldName = old["name"] as? String,
          let oldExpiresText = old["expires"] as? String, let oldExpires = iso.date(from: oldExpiresText) else {
        fail("\(extends) is not a licence made with this key")
    }
    let given = mac.uppercased().filter { $0 != "-" && $0 != " " }
    if !given.isEmpty && given != oldMachine { fail("--mac differs from the Mac of \(extends)") }
    mac = oldMachine
    if name.isEmpty { name = oldName }
    periodStart = max(now, oldExpires)
}

// Mac ID as shown in the app: 16 characters of 0-9 A-Z without I L O U, dashes and case ignored.
let allowed = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
let machine = mac.uppercased().filter { $0 != "-" && $0 != " " }
guard machine.count == 16, machine.allSatisfy({ allowed.contains($0) }) else {
    fail("--mac must be the Mac ID from the app, e.g. ABCD-EFGH-JKMN-PQRS")
}
let trimmedName = name.trimmingCharacters(in: .whitespaces)
guard !trimmedName.isEmpty else { fail("--name is missing") }
guard (1...36_500).contains(days) else { fail("--days must be 1 … 36500") }

// MARK: - Licence

let expires = periodStart.addingTimeInterval(TimeInterval(days) * 86_400)
let payload: [String: Any] = ["v": 1, "name": trimmedName, "machine": machine,
                              "issued": iso.string(from: now), "expires": iso.string(from: expires)]
let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
let signature = try key.signature(for: json)
let licence = "DCR1.\(base64url(json)).\(base64url(signature))\n"

let safeName = trimmedName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
let out = outFolder.appendingPathComponent("Benjoni Video Assist License – \(safeName).dcrlicense")
do {
    try licence.write(to: out, atomically: true, encoding: .utf8)
} catch {
    fail("cannot write \(out.path): \(error.localizedDescription)")
}
let shown = DateFormatter()
shown.dateStyle = .medium
shown.timeStyle = .short
let shownID = stride(from: 0, to: 16, by: 4).map { String(Array(machine)[$0..<$0 + 4]) }.joined(separator: "-")
let extended = periodStart > now ? " (after the earlier licence ending \(shown.string(from: periodStart)))" : ""
print("Licence for \(trimmedName), Mac \(shownID), \(days) days\(extended) – valid until \(shown.string(from: expires))")
print(out.path)
