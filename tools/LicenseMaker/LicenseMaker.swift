// BVA License Maker – a small Mac app that makes Benjoni Video Assist licences (same format as
// tools/make_license.swift and website/buy/lib.php). Build: tools/LicenseMaker/build.sh
//
// The signing key is read from ~/Library/Application Support/DualCamRecorder License Key/private.key and is
// never created here: a new key would make licences the released app rejects. Its public half must equal
// License.publicKey in DualCamRecorder/App/License.swift, which the app checks before it makes anything.

import SwiftUI
import AppKit
import CryptoKit
import UniformTypeIdentifiers

let appPublicKey = "yT4BA0kHpaTEGncTmp1b7iWgnjMgpudIvWcyM3V1ReU="
let keyFolder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/DualCamRecorder License Key", isDirectory: true)
let keyFile = keyFolder.appendingPathComponent("private.key")
let historyFile = keyFolder.appendingPathComponent("issued.csv")
let allowedID = Set("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

func normalizedID(_ text: String) -> String { text.uppercased().filter { $0 != "-" && $0 != " " } }
func formattedID(_ id: String) -> String {
    stride(from: 0, to: id.count, by: 4).map { i in
        String(Array(id)[i..<min(i + 4, id.count)])
    }.joined(separator: "-")
}
/// Finds a Mac ID (XXXX-XXXX-XXXX-XXXX) in any text, e.g. a pasted e-mail.
func findID(in text: String) -> String? {
    let pattern = "[0-9A-HJKMNP-TV-Z]{4}-?[0-9A-HJKMNP-TV-Z]{4}-?[0-9A-HJKMNP-TV-Z]{4}-?[0-9A-HJKMNP-TV-Z]{4}"
    guard let range = text.uppercased().range(of: pattern, options: .regularExpression) else { return nil }
    return normalizedID(String(text.uppercased()[range]))
}
func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}
func base64urlDecode(_ part: Substring) -> Data? {
    var s = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while s.count % 4 != 0 { s += "=" }
    return Data(base64Encoded: s)
}

enum KeyState { case ok(Curve25519.Signing.PrivateKey), problem(String) }

func loadKey() -> KeyState {
    guard let text = try? String(contentsOf: keyFile, encoding: .utf8) else {
        return .problem("Signing key not found:\n\(keyFile.path)\nRestore it from your backup – a new key would make licences the app rejects.")
    }
    guard let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        return .problem("\(keyFile.path) is not a valid signing key.")
    }
    guard key.publicKey.rawRepresentation.base64EncodedString() == appPublicKey else {
        return .problem("This signing key does not belong to the released app – its licences would be rejected.")
    }
    return .ok(key)
}

struct Period: Hashable, Identifiable {
    let days: Int, title: String
    var id: Int { days }
    static let all = [Period(days: 14, title: "14 days (trial)"), Period(days: 31, title: "1 month"),
                      Period(days: 365, title: "1 year"), Period(days: 36_500, title: "Lifetime"),
                      Period(days: 0, title: "Custom")]
}

struct Made { let file: URL; let text: String; let summary: String }

@main
struct LicenseMakerApp: App {
    var body: some Scene {
        WindowGroup("BVA License Maker") { MakerView().frame(width: 520) }
            .windowResizability(.contentSize)
    }
}

struct MakerView: View {
    @State private var key = loadKey()
    @State private var macID = ""
    @State private var name = ""
    @State private var email = ""
    @State private var period = Period.all[2]
    @State private var customDays = 30
    @State private var extendsFrom: (file: URL, expires: Date)? = nil
    @State private var made: Made? = nil
    @State private var problem = ""
    @State private var history: [String] = []

    private var machine: String { normalizedID(macID) }
    private var idOK: Bool { machine.count == 16 && machine.allSatisfy { allowedID.contains($0) } }
    private var days: Int { period.days == 0 ? customDays : period.days }
    private var start: Date { max(Date(), extendsFrom?.expires ?? .distantPast) }
    private var expires: Date { start.addingTimeInterval(TimeInterval(days) * 86_400) }
    private var canMake: Bool {
        if case .ok = key { return idOK && !name.trimmingCharacters(in: .whitespaces).isEmpty && (1...36_500).contains(days) }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if case .problem(let text) = key {
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Form {
                HStack {
                    TextField("Mac ID", text: $macID, prompt: Text("ABCD-EFGH-JKMN-PQRS"))
                        .font(.system(.body, design: .monospaced))
                        .disabled(extendsFrom != nil)
                    Button("Paste") { pasteID() }.disabled(extendsFrom != nil)
                        .help("Finds the Mac ID in the copied text, e.g. a whole e-mail")
                }
                if !macID.isEmpty && !idOK {
                    Text("16 characters from the app (Benjoni Video Assist → License…)").font(.caption).foregroundStyle(.red)
                }
                TextField("Name", text: $name, prompt: Text("Shown in the app"))
                TextField("E-mail", text: $email, prompt: Text("Optional – for the Mail button"))
                Picker("Period", selection: $period) {
                    ForEach(Period.all) { Text($0.title).tag($0) }
                }
                if period.days == 0 {
                    Stepper("\(customDays) days", value: $customDays, in: 1...36_500)
                }
                LabeledContent("Valid until") {
                    Text(expires.formatted(date: .long, time: .shortened)).monospacedDigit()
                }
                LabeledContent("Continues") {
                    HStack {
                        if let e = extendsFrom {
                            Text(e.file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Button("Remove") { extendsFrom = nil }
                        } else {
                            Text("a new licence").foregroundStyle(.secondary)
                            Button("Earlier licence…") { chooseEarlier() }
                                .help("Renewal: same Mac and name, the new days are added to the end of that licence")
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Make Licence") { make() }
                    .keyboardShortcut(.defaultAction).disabled(!canMake)
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            if let made {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(made.summary, systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                        Text(made.file.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([made.file]) }
                            Button("Copy File") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.writeObjects([made.file as NSURL])
                            }
                            Button("New E-mail") { mail(made) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !history.isEmpty {
                GroupBox("Recently made") {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(history, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(20)
        .onAppear { loadHistory() }
    }

    private func pasteID() {
        if let text = NSPasteboard.general.string(forType: .string), let id = findID(in: text) {
            macID = formattedID(id)
        } else {
            problem = "No Mac ID found in the copied text."
        }
    }

    private func chooseEarlier() {
        problem = ""
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "dcrlicense") ?? .data]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        guard panel.runModal() == .OK, let url = panel.url, case .ok(let key) = key else { return }
        let parts = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count == 3, parts[0] == "DCR1", let json = base64urlDecode(parts[1]),
              let signature = base64urlDecode(parts[2]), key.publicKey.isValidSignature(signature, for: json),
              let old = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let oldMachine = old["machine"] as? String, let oldName = old["name"] as? String,
              let oldExpires = (old["expires"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }) else {
            problem = "\(url.lastPathComponent) is not a licence made with this key."
            return
        }
        macID = formattedID(oldMachine)
        name = oldName
        extendsFrom = (url, oldExpires)
    }

    private func make() {
        problem = ""
        guard case .ok(let key) = key else { return }
        let iso = ISO8601DateFormatter()
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let payload: [String: Any] = ["v": 1, "name": trimmed, "machine": machine,
                                      "issued": iso.string(from: Date()), "expires": iso.string(from: expires)]
        do {
            let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let text = "DCR1.\(base64url(json)).\(base64url(try key.signature(for: json)))\n"
            let safe = trimmed.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            var file = desktop.appendingPathComponent("Benjoni Video Assist License – \(safe).dcrlicense")
            var n = 2
            while FileManager.default.fileExists(atPath: file.path) {
                file = desktop.appendingPathComponent("Benjoni Video Assist License – \(safe) \(n).dcrlicense"); n += 1
            }
            try text.write(to: file, atomically: true, encoding: .utf8)
            let until = expires.formatted(date: .abbreviated, time: .omitted)
            made = Made(file: file, text: text, summary: "\(trimmed) · \(formattedID(machine)) · until \(until)")
            let line = [Date().formatted(date: .numeric, time: .shortened), trimmed, email, formattedID(machine),
                        "\(days) days", "until \(until)"].map { $0.replacingOccurrences(of: ";", with: ",") }
                .joined(separator: "; ")
            if let handle = try? FileHandle(forWritingTo: historyFile) {
                handle.seekToEndOfFile(); handle.write(Data((line + "\n").utf8)); try? handle.close()
            } else {
                try? (line + "\n").write(to: historyFile, atomically: true, encoding: .utf8)
            }
            loadHistory()
            extendsFrom = nil
        } catch {
            problem = "Could not make the licence: \(error.localizedDescription)"
        }
    }

    private func mail(_ made: Made) {
        guard let service = NSSharingService(named: .composeEmail) else { problem = "Mail is not available."; return }
        if !email.isEmpty { service.recipients = [email] }
        service.subject = "Your Benjoni Video Assist licence"
        let body = """
        Hello \(name.trimmingCharacters(in: .whitespaces)),

        your Benjoni Video Assist licence is attached. In Benjoni Video Assist choose Benjoni Video Assist → License… → \
        Import License… and pick the file (or drop it on that window). It is valid on this Mac until \(expires.formatted(date: .long, time: .omitted)).

        Benjoni · support@benjoni.com
        """
        service.perform(withItems: [body, made.file])
    }

    private func loadHistory() {
        let lines = ((try? String(contentsOf: historyFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        history = Array(lines.suffix(8).reversed())
    }
}
