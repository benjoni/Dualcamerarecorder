//
//  TourView.swift
//  DualCamRecorder
//
//  First-launch tour: bubbles (popovers) pointing at the buttons, one after another, with Back / Next / Skip.
//  The project list shows one bubble at "New project…"; the Record tab walks through the rest the first
//  time a project is open. Help → Show Tour starts it again.
//

import SwiftUI

enum TourStep: Int, CaseIterable {
    case newProject
    case tabs, projectSettings, camera, rec, rehearsal, inOut, liveEdit, slate, waveform, screensOnly, exportPDF, help

    /// Steps of the Record tab, in order.
    static let recordSteps: [TourStep] = Array(allCases.dropFirst())

    var title: String {
        switch self {
        case .newProject: return "Welcome to Benjoni Video Assist"
        case .tabs: return "Four workspaces"
        case .projectSettings: return "Connect the cameras"
        case .camera: return "Camera panel"
        case .rec: return "Record"
        case .rehearsal: return "Rehearsal"
        case .inOut: return "Mark the good part"
        case .liveEdit: return "Live edit"
        case .slate: return "Slate"
        case .waveform: return "Waveform"
        case .screensOnly: return "Screens only"
        case .exportPDF: return "Clip report"
        case .help: return "Help"
        }
    }

    var text: String {
        switch self {
        case .newProject:
            return "Start with a project – a folder for one film or shoot. Every take of both cameras, the slate and the reports go into it.\n\nClick New project… (⌘N). When the project is open, a short tour shows the rest."
        case .tabs:
            return "Record – live cameras and REC.\nPlayback – watch any take, both cameras in sync.\nEdit – a quick cut for the director.\nOverlay – a frame of an earlier take over the live camera, to line up the shot.\n\nKeys ⌘1 – ⌘4."
        case .projectSettings:
            return "Choose which input (UltraStudio) is camera A and which is camera B, the codec, the sound (camera or audio interface), a backup disk and the live view on phones."
        case .camera:
            return "Click Camera A / B to switch a camera off for a while.\nFlip / Flop turn the picture (also in the file), Mask shows frame lines, LUT the look.\nCard and Cam clip are the camera's own names – they go up after every take."
        case .rec:
            return "REC (R) records both cameras at once, STOP (R again) ends the take. A red frame around a picture means that camera is recording.\nThe cameras' own REC can start it too – Project settings."
        case .rehearsal:
            return "S records a rehearsal: no take number, the cameras keep their clip numbers. STOP ends it."
        case .inOut:
            return "While recording, I and O set IN and OUT around the good parts. They show in Playback, Edit and the clip report."
        case .liveEdit:
            return "Turn it on and press 1 or 2 while rolling to cut between camera A and B. The cut is ready in Edit for the director."
        case .slate:
            return "Scene, shot and take name the files. The take goes up by itself after every recording, Good take marks the best one. The slate on the left is shown on the phones too."
        case .waveform:
            return "Luma waveform over both pictures, to check exposure (⇧⌘W)."
        case .screensOnly:
            return "⌘F hides everything except the two pictures – as large as the window allows. The keys keep working."
        case .exportPDF:
            return "A report of the shooting day: pictures, slate, lens, IN / OUT and notes of every take (⇧⌘P)."
        case .help:
            return "All keys, symbols and file names are in Help (⌘?).\nThis tour again: Help → Show Tour."
        }
    }

    var arrowEdge: Edge {
        switch self {
        case .newProject, .tabs, .projectSettings, .camera, .waveform, .screensOnly, .exportPDF, .help: return .bottom
        case .rec, .rehearsal, .inOut, .liveEdit, .slate: return .top
        }
    }
}

final class Tour: ObservableObject {
    static let shared = Tour()

    /// Step whose bubble is open (nil: none).
    @Published private(set) var step: TourStep?

    private static let welcomeKey = "tourWelcomeShown"
    private static let recordKey = "tourRecordShown"

    /// Automatic tests and snapshots run without the tour (Debug `-tourStep <n>` shows one step anyway).
    private static var disabled: Bool {
        let args = ProcessInfo.processInfo.arguments
        return UserDefaults.standard.bool(forKey: "noTour")
            || args.contains { $0 == "-snapshotDir" || $0.hasSuffix("TestDir") || $0.hasSuffix("TestProject") }
    }

    /// Project list on screen: the welcome bubble, the first time only.
    func welcomeAppeared() {
        guard !Self.disabled, !UserDefaults.standard.bool(forKey: Self.welcomeKey) else { return }
        show(.newProject, after: 0.8)
    }

    /// Record tab of an open project on screen: the tour, the first time only.
    func recordAppeared() {
        #if DEBUG
        let forced = UserDefaults.standard.integer(forKey: "tourStep")
        if forced > 0, let s = TourStep(rawValue: forced) { show(s, after: 1.0); return }
        #endif
        guard !Self.disabled, !UserDefaults.standard.bool(forKey: Self.recordKey) else { return }
        if step == .newProject { step = nil }
        show(TourStep.recordSteps[0], after: 1.0)
    }

    /// Help → Show Tour (the project list shows the welcome bubble; a project the whole tour).
    func restart(projectOpen: Bool) {
        show(projectOpen ? TourStep.recordSteps[0] : .newProject, after: 0.1)
    }

    func next() {
        guard let step else { return }
        if step == .newProject { finish(); return }
        guard let i = TourStep.recordSteps.firstIndex(of: step), i + 1 < TourStep.recordSteps.count else { finish(); return }
        show(TourStep.recordSteps[i + 1], after: 0.25)
    }

    func back() {
        guard let step, let i = TourStep.recordSteps.firstIndex(of: step), i > 0 else { return }
        show(TourStep.recordSteps[i - 1], after: 0.25)
    }

    /// Done, skipped or closed – not shown again by itself.
    func finish() {
        if step == .newProject {
            UserDefaults.standard.set(true, forKey: Self.welcomeKey)
        } else if step != nil {
            UserDefaults.standard.set(true, forKey: Self.recordKey)
            UserDefaults.standard.set(true, forKey: Self.welcomeKey)
        }
        step = nil
    }

    /// "Step 3 of 12" (nil for the welcome bubble).
    func position(of step: TourStep) -> String? {
        guard let i = TourStep.recordSteps.firstIndex(of: step) else { return nil }
        return "\(i + 1) of \(TourStep.recordSteps.count)"
    }

    /// The old bubble closes first – a new popover does not open while another one is closing.
    private func show(_ next: TourStep, after delay: Double) {
        step = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.step = next }
    }

    /// The bubble was closed by a click outside it (not by moving to another step).
    fileprivate func closed(_ closedStep: TourStep) {
        if step == closedStep { finish() }
    }
}

/// The bubble's content.
private struct TourBubble: View {
    let step: TourStep
    @ObservedObject var tour: Tour

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let position = tour.position(of: step) {
                Text("Tour · \(position)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(step.title).font(.title3.weight(.bold))
            Text(step.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if step != .newProject && step != TourStep.recordSteps.last {
                    Button("Skip tour") { tour.finish() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let first = TourStep.recordSteps.first, step != .newProject, step != first {
                    Button("Back") { tour.back() }
                }
                Button(step == .newProject ? "Got it" : step == TourStep.recordSteps.last ? "Done" : "Next") { tour.next() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 360)
    }
}

private struct TourAnchor: ViewModifier {
    let step: TourStep
    let enabled: Bool
    @ObservedObject private var tour = Tour.shared

    func body(content: Content) -> some View {
        if enabled {
            content.popover(isPresented: Binding(
                get: { tour.step == step },
                set: { if !$0 { tour.closed(step) } }), arrowEdge: step.arrowEdge) {
                TourBubble(step: step, tour: tour)
            }
        } else {
            content
        }
    }
}

extension View {
    /// This view is where the tour's bubble for `step` points.
    func tourAnchor(_ step: TourStep, enabled: Bool = true) -> some View {
        modifier(TourAnchor(step: step, enabled: enabled))
    }
}

/// Help → Show Tour.
struct ShowTourMenuButton: View {
    @ObservedObject var projects: ProjectStore

    var body: some View {
        Button("Show Tour") { Tour.shared.restart(projectOpen: projects.current != nil) }
    }
}
