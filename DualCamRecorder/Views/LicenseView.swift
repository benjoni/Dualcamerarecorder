//
//  LicenseView.swift
//  DualCamRecorder
//
//  License window (DualCamRecorder → License…, the license line on the welcome screen): this Mac's ID to send
//  to Benjoni, the installed licence and Import License… (or a .dcrlicense file dropped on the window).
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LicenseView: View {
    @ObservedObject var license = License.shared
    @State private var message: String?
    @State private var messageIsError = false
    @State private var copied = false
    @State private var dropTargeted = false
    #if APPSTORE
    @ObservedObject var store = StorePurchase.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: statusIcon).font(.system(size: 30)).foregroundStyle(statusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle).font(.title2.weight(.bold))
                    if let detail = statusDetail { Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("ID of this Mac").font(.callout.weight(.semibold))
                HStack(spacing: 10) {
                    Text(license.machineID)
                        .font(.system(size: 22, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(license.machineID, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
                #if APPSTORE
                Text("A .dcrlicense license file works only on the Mac with this ID.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #else
                Text("Buy a License… opens the shop with this ID filled in – the license works only on this Mac and never expires.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #endif
            }

            #if APPSTORE
            if !license.isValid {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button { Task { await store.buy() } } label: {
                            Label(store.product.map { "Buy Lifetime License – \($0.displayPrice)" } ?? "Buy Lifetime License",
                                  systemImage: "cart")
                        }
                        .controlSize(.large).keyboardShortcut(.defaultAction)
                        Button("Restore Purchases") { Task { await store.restore() } }
                            .controlSize(.large)
                        if store.busy { ProgressView().controlSize(.small) }
                    }
                    .disabled(store.busy)
                    Text("Paid once with your Apple Account – no subscription. It works on every Mac where you use this Apple Account, with every update.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let note = store.message {
                Text(note).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            #endif

            HStack {
                #if !APPSTORE
                if !license.isValid {
                    Button { NSWorkspace.shared.open(license.buyURL) } label: { Label("Buy a License…", systemImage: "cart") }
                        .controlSize(.large).keyboardShortcut(.defaultAction)
                }
                #endif
                Button { chooseFile() } label: { Label("Import License…", systemImage: "key") }
                    .controlSize(.large)
                Text("or drop the .dcrlicense file here").foregroundStyle(.secondary)
            }

            if let message {
                Text(message)
                    .foregroundStyle(messageIsError ? Color.orange : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Without a license everything works for \(License.trialDays) days from the first launch, with the Benjoni Video Assist logo in the picture – on the screen, the monitor, the phones and in the recording. Then recording needs a license.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3).opacity(dropTargeted ? 1 : 0))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { install(url) } }
            }
            return true
        }
        .onAppear {
            license.refresh()
            #if APPSTORE
            Task { await store.loadProduct() }
            #endif
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "dcrlicense") ?? .data]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install(url)
    }

    private func install(_ url: URL) {
        if let problem = license.install(from: url) {
            message = problem
            messageIsError = true
        } else {
            message = "License installed."
            messageIsError = false
        }
    }

    // MARK: - Status

    private var statusIcon: String {
        switch license.state {
        case .valid: return (license.daysLeft ?? 99) <= License.warningDays ? "exclamationmark.circle.fill" : "checkmark.seal.fill"
        default: return license.trialDaysLeft == nil ? "xmark.seal.fill" : "clock.fill"
        }
    }

    private var statusColor: Color {
        switch license.state {
        case .valid: return (license.daysLeft ?? 99) <= License.warningDays ? .orange : .green
        default: return license.trialDaysLeft == nil ? .red : .orange
        }
    }

    private var statusTitle: String {
        switch license.state {
        case .valid where license.viaAppStore: return "Lifetime license"
        case .valid(let name, _): return "Licensed to \(name)"
        case .missing: return license.trialDaysLeft == nil ? "Trial is over" : "Free trial"
        case .invalid: return "License not valid"
        case .otherMac: return "License for another Mac"
        case .expired: return "License expired"
        case .clockSetBack: return "Date was set back"
        }
    }

    private var statusDetail: String? {
        let date = DateFormatter()
        date.dateStyle = .long
        date.timeStyle = .short
        switch license.state {
        case .valid where license.viaAppStore:
            return "Bought in the App Store – no end date."
        case .valid where license.isLifetime:
            return "Lifetime license – no end date."
        case .valid(_, let expires):
            let days = license.daysLeft ?? 0
            let left = days == 0 ? "last day" : "\(days) day\(days == 1 ? "" : "s") left"
            return "Valid until \(date.string(from: expires)) – \(left)"
        case .missing: return trial
        case .invalid(let why): return why + " " + trial
        case .otherMac: return "The installed license belongs to a different Mac. " + trial
        case .expired(let when): return "Expired \(date.string(from: when)). " + trial
        case .clockSetBack: return "Correct the Mac's date and time. " + trial
        }
    }

    /// Without a valid license: how long the trial still records, or that it is over.
    private var trial: String {
        guard let days = license.trialDaysLeft else {
            return "The \(License.trialDays)-day trial is over – recording needs a license. The cameras still show live."
        }
        return "Trial: \(days) day\(days == 1 ? "" : "s") left to record, with the Benjoni Video Assist logo in the picture."
    }
}

/// One line on the welcome screen: who the licence is for and how long it runs; a click opens the License window.
struct LicenseBadge: View {
    @ObservedObject var license = License.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if license.isRequired {
            Button { openWindow(id: "license") } label: {
                Label(text, systemImage: icon)
                    .foregroundStyle(color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help("License of this Mac – click for details")
        }
    }

    private var text: String {
        switch license.state {
        case .valid(let name, _):
            let days = license.daysLeft ?? 0
            if license.viaAppStore { return "Lifetime license" }
            return days <= License.warningDays ? "License: \(days == 0 ? "last day" : "\(days) days left")" : "Licensed to \(name)"
        default:
            guard let days = license.trialDaysLeft else { return "Trial is over – a license is needed to record" }
            return "Trial: \(days) day\(days == 1 ? "" : "s") left – logo in the picture"
        }
    }

    private var icon: String { license.isValid ? "checkmark.seal" : "xmark.seal" }

    private var color: Color {
        guard license.isValid else { return license.trialDaysLeft == nil ? .red : .orange }
        return (license.daysLeft ?? 99) <= License.warningDays ? .orange : .secondary
    }
}
