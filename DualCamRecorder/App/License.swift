//
//  License.swift
//  DualCamRecorder
//
//  Licence for one Mac with an expiry date (testers now, customers later). The licence is a small text file
//  (.dcrlicense) made with tools/make_license.swift from the Mac ID shown in the app, signed with Benjoni's
//  private key (Ed25519); the app only holds the public key, so a licence cannot be made or changed here.
//  Without a valid licence everything works, but the DualCamRecorder logo is burned into every picture – screen,
//  monitor, phones and the recording (PictureAdjuster, Watermark.logo). Recording without a licence only for
//  `trialDays` days from the first launch (kept in the keychain too, so deleting the app does not start it again);
//  then the cameras still show live, but REC asks for a licence.
//  Release builds always need it; Debug builds only with -requireLicense YES (tests).
//  App Store version (APPSTORE): the lifetime licence is also an In-App Purchase (StorePurchase below) – bought
//  with the Apple Account, valid on all its Macs. A .dcrlicense file still works there too.
//

import Foundation
import CryptoKit
import IOKit
import Security
#if APPSTORE
import StoreKit
#endif

final class License: ObservableObject {
    static let shared = License()

    /// Public half of the signing key (tools/make_license.swift --show-public-key).
    private static let publicKey = "yT4BA0kHpaTEGncTmp1b7iWgnjMgpudIvWcyM3V1ReU="
    /// Days before the end when the app starts reminding.
    static let warningDays = 7
    /// Days of recording without a licence (with the logo), counted from the first launch.
    static let trialDays = 30
    /// Posted when REC was pressed after the trial without a licence – the License window opens.
    static let neededNotification = Notification.Name("DualCamRecorderLicenseNeeded")

    enum State: Equatable {
        case missing
        case invalid(String)
        case otherMac
        case expired(Date)
        /// The Mac's clock is earlier than a time the app has already seen (set back).
        case clockSetBack
        case valid(name: String, expires: Date)
    }

    @Published private(set) var state = State.missing
    /// The valid licence is the App Store purchase (not a licence file).
    @Published private(set) var viaAppStore = false
    /// First launch of the app on this Mac (start of the trial).
    let trialStart: Date
    /// This Mac's ID (XXXX-XXXX-XXXX-XXXX) – sent to Benjoni to get a licence.
    let machineID: String

    let file: URL
    private let lastSeenKey = "licenseLastSeen"

    /// `file`: where the licence is installed (another place only for tests).
    init(file: URL? = nil) {
        machineID = Self.machineID()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        var installed = support.appendingPathComponent("DualCamRecorder/License.dcrlicense")
        #if DEBUG
        // Tests: -licenseFile <path> instead of the installed licence of this Mac.
        if let path = UserDefaults.standard.string(forKey: "licenseFile") { installed = URL(fileURLWithPath: path) }
        #endif
        self.file = file ?? installed
        trialStart = Self.trialStartDate()
        refresh()
        #if APPSTORE
        DispatchQueue.main.async { StorePurchase.shared.start() }
        #endif
    }

    /// Release: always; Debug: only with -requireLicense YES.
    var isRequired: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "requireLicense")
        #else
        return true
        #endif
    }

    var isValid: Bool { if case .valid = state { return true } else { return false } }
    /// The logo goes into the pictures (and the recording) for this state.
    func showsLogo(for state: State) -> Bool {
        if case .valid = state { return false }
        return isRequired
    }

    /// Days of the trial left, counting the day that has begun (nil once it is over). The time is never earlier
    /// than the latest one the app has seen, so setting the clock back does not give days back.
    var trialDaysLeft: Int? {
        let now = max(Date().timeIntervalSince1970, UserDefaults.standard.double(forKey: lastSeenKey))
        let end = trialStart.timeIntervalSince1970 + Double(Self.trialDays) * 86_400
        guard now < end else { return nil }
        return max(1, Int(ceil((end - now) / 86_400)))
    }

    /// REC does not start: a licence is required, there is no valid one and the trial is over.
    var recordingBlocked: Bool { isRequired && !isValid && trialDaysLeft == nil }

    /// Bought once (the shop makes it for 100 years): shown as "Lifetime", no end date.
    var isLifetime: Bool { (daysLeft ?? 0) > 365 * 50 }
    /// The shop on the website, with the ID of this Mac filled in (the buyer only adds the name for the licence).
    var buyURL: URL {
        var parts = URLComponents(string: "https://videoassist.benjoni.com/buy/")!
        parts.queryItems = [URLQueryItem(name: "mac", value: machineID)]
        return parts.url!
    }

    /// Days left, counting the day that has begun (a 30-day licence shows 30, its last day 1); nil without a
    /// valid licence.
    var daysLeft: Int? {
        guard case .valid(_, let expires) = state else { return nil }
        return max(1, Int(ceil(expires.timeIntervalSinceNow / 86_400)))
    }

    /// Reads and checks the installed licence (launch, before each take, after importing).
    func refresh() {
        var new = Self.check(file: file, machine: Self.normalized(machineID), lastSeenKey: lastSeenKey)
        var store = false
        #if APPSTORE
        if StorePurchase.isOwned, !Self.isValid(new) {
            new = .valid(name: "App Store", expires: .distantFuture)
            store = true
        }
        #endif
        if store != viaAppStore { viaAppStore = store }
        if new != state { state = new }
    }

    private static func isValid(_ state: State) -> Bool { if case .valid = state { return true } else { return false } }

    /// Checks a licence file and installs it when it is for this Mac (also an expired one, so the
    /// window shows why). Returns a problem to show, or nil when installed and valid.
    func install(from url: URL) -> String? {
        let text: String
        do { text = try String(contentsOf: url, encoding: .utf8) } catch { return "Cannot read \(url.lastPathComponent)." }
        switch Self.verify(text) {
        case .failure(let problem):
            return problem.message
        case .success(let payload):
            guard payload.machine == Self.normalized(machineID) else {
                return "This license is for another Mac (\(Self.formatted(payload.machine)))."
            }
            // An older licence file must not replace the one installed (e.g. last month's file opened by mistake).
            if let installed = Self.installedExpiry(file: file, machine: payload.machine),
               let new = ISO8601DateFormatter().date(from: payload.expires), new < installed {
                let shown = DateFormatter()
                shown.dateStyle = .medium
                shown.timeStyle = .short
                return "This license ends earlier (\(shown.string(from: new))) than the one installed "
                    + "(\(shown.string(from: installed))) – the installed license stays."
            }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: file, atomically: true, encoding: .utf8)
            } catch {
                return "Cannot save the license: \(error.localizedDescription)"
            }
            refresh()
            switch state {
            case .valid: return nil
            case .expired: return "This license has already expired."
            case .clockSetBack: return "The Mac's date was set back – correct the date and time."
            default: return "The license could not be checked."
            }
        }
    }

    // MARK: - Checking

    struct Payload: Decodable {
        var v: Int
        var name: String
        var machine: String
        var issued: String
        var expires: String
    }

    enum Problem: Error {
        case format, signature, version
        var message: String {
            switch self {
            case .format: return "This is not a Benjoni Video Assist license file."
            case .signature: return "The license is damaged or was changed."
            case .version: return "This license needs a newer Benjoni Video Assist."
            }
        }
    }

    /// "DCR1.<payload>.<signature>" (base64url) – the signature over the payload's bytes.
    static func verify(_ text: String) -> Result<Payload, Problem> {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count == 3, parts[0] == "DCR1",
              let json = base64url(parts[1]), let signature = base64url(parts[2]) else { return .failure(.format) }
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: json) else { return .failure(.signature) }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: json) else { return .failure(.format) }
        guard payload.v == 1 else { return .failure(.version) }
        return .success(payload)
    }

    /// End of the installed licence when it is valid for this Mac (signature and machine checked).
    private static func installedExpiry(file: URL, machine: String) -> Date? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              case .success(let payload) = verify(text), payload.machine == machine else { return nil }
        return ISO8601DateFormatter().date(from: payload.expires)
    }

    private static func check(file: URL, machine: String, lastSeenKey: String) -> State {
        // The clock must not go back more than a day behind the latest time seen.
        let now = Date()
        let defaults = UserDefaults.standard
        let lastSeen = defaults.double(forKey: lastSeenKey)
        if now.timeIntervalSince1970 > lastSeen { defaults.set(now.timeIntervalSince1970, forKey: lastSeenKey) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return .missing }
        let payload: Payload
        switch verify(text) {
        case .failure(let problem): return .invalid(problem.message)
        case .success(let p): payload = p
        }
        guard payload.machine == machine else { return .otherMac }
        guard let expires = ISO8601DateFormatter().date(from: payload.expires) else { return .invalid(Problem.format.message) }
        if lastSeen > 0, now.timeIntervalSince1970 < lastSeen - 86_400 { return .clockSetBack }
        guard now < expires else { return .expired(expires) }
        return .valid(name: payload.name, expires: expires)
    }

    private static func base64url(_ part: Substring) -> Data? {
        var s = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    // MARK: - Trial

    /// First launch: the earliest of the date in the preferences and in the keychain (the keychain stays when the
    /// app or its preferences are deleted); saved to both. Debug: -trialStart <yyyy-MM-dd> for tests.
    private static func trialStartDate() -> Date {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "trialStart") {
            let parse = DateFormatter()
            parse.dateFormat = "yyyy-MM-dd"
            parse.timeZone = TimeZone(identifier: "UTC")
            if let date = parse.date(from: text) { return date }
        }
        #endif
        let key = "licenseTrialStart"
        let now = Date().timeIntervalSince1970
        var start = now
        let saved = UserDefaults.standard.double(forKey: key)
        if saved > 0 { start = min(start, saved) }
        if let kept = keychainTrialStart() { start = min(start, kept) }
        if saved != start { UserDefaults.standard.set(start, forKey: key) }
        if keychainTrialStart() != start { saveKeychainTrialStart(start) }
        return Date(timeIntervalSince1970: start)
    }

    private static var keychainQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "DualCamRecorder") + ".trial",
         kSecAttrAccount as String: "firstLaunch"]
    }

    private static func keychainTrialStart() -> Double? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8), let value = Double(text), value > 0 else { return nil }
        return value
    }

    private static func saveKeychainTrialStart(_ value: Double) {
        let data = Data(String(value).utf8)
        if SecItemUpdate(keychainQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var add = keychainQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: - Mac ID

    /// 16 characters (0-9, A-Z without I L O U) from a hash of the Mac's hardware UUID – stays the same when
    /// macOS is reinstalled; the UUID itself is not shown.
    private static func machineID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = (IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String) ?? "unknown"
        let hash = Array(SHA256.hash(data: Data("DualCamRecorder-machine:\(uuid)".utf8)))
        // 80 bits → 16 characters of 5 bits.
        let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var bits = 0, value = 0, out = ""
        for byte in hash.prefix(10) {
            value = ((value << 8) | Int(byte)) & 0xFFFF; bits += 8
            while bits >= 5 { bits -= 5; out.append(alphabet[(value >> bits) & 31]) }
        }
        return formatted(out)
    }

    static func normalized(_ id: String) -> String { id.uppercased().filter { $0 != "-" && $0 != " " } }

    static func formatted(_ id: String) -> String {
        let chars = Array(normalized(id))
        return stride(from: 0, to: chars.count, by: 4).map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: "-")
    }
}

#if APPSTORE
/// App Store version: the lifetime licence as a non-consumable In-App Purchase. The purchase is remembered in the
/// preferences, so the app does not wait for the App Store at launch (and works offline); only a refund
/// (revocation) takes it away again – an empty answer from the App Store never does.
@MainActor
final class StorePurchase: ObservableObject {
    static let shared = StorePurchase()
    static let productID = "sk.dualcam.DualCamRecorder.lifetime"
    private nonisolated static let ownedKey = "storeLifetimeOwned"

    /// Bought (as last known) – read by License.refresh() from any thread.
    nonisolated static var isOwned: Bool { UserDefaults.standard.bool(forKey: ownedKey) }

    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    /// Result of Buy / Restore to show in the License window (nil: nothing to say).
    @Published var message: String?

    private var updates: Task<Void, Never>?

    /// Launch: listens for purchases made or refunded elsewhere, loads the price and checks the purchase.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates { await self?.handle(result) }
        }
        Task {
            await loadProduct()
            await checkEntitlement()
        }
    }

    func loadProduct() async {
        guard product == nil else { return }
        product = try? await Product.products(for: [Self.productID]).first
    }

    func buy() async {
        message = nil
        await loadProduct()
        guard let product else {
            message = "The App Store cannot be reached – check the internet connection and try again."
            return
        }
        busy = true
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                await handle(result)
                if Self.isOwned { message = nil }
            case .pending:
                message = "The purchase waits for approval – the license is added as soon as it is approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = "The purchase did not go through: \(error.localizedDescription)"
        }
    }

    /// Restore Purchases: asks the App Store again (may ask to sign in).
    func restore() async {
        message = nil
        busy = true
        defer { busy = false }
        do { try await AppStore.sync() } catch {
            message = "The App Store cannot be reached: \(error.localizedDescription)"
            return
        }
        await checkEntitlement()
        if !Self.isOwned { message = "No purchase of the lifetime license was found for this Apple Account." }
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result, transaction.productID == Self.productID else { return }
        setOwned(transaction.revocationDate == nil)
        await transaction.finish()
    }

    /// The current purchase; a refunded one takes the licence away, no answer keeps what is remembered.
    private func checkEntitlement() async {
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.productID, t.revocationDate == nil {
                setOwned(true)
                return
            }
        }
        if let latest = await Transaction.latest(for: Self.productID), case .verified(let t) = latest {
            setOwned(t.revocationDate == nil)
        }
    }

    private func setOwned(_ owned: Bool) {
        if owned != Self.isOwned { UserDefaults.standard.set(owned, forKey: Self.ownedKey) }
        License.shared.refresh()
    }
}
#endif
