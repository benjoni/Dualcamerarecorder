//
//  DualCamRecorderApp.swift
//  DualCamRecorder
//

import SwiftUI
import AppKit
import Combine
import CoreMedia
import AVFoundation
import os

/// Long-lived objects live here so capture keeps running while switching tabs.
final class AppModel: ObservableObject {
    let settings: AppSettings
    let recorder: RecordingController
    let projects: ProjectStore
    let library = TakeLibrary()
    let player = SyncPlaybackController()
    /// Edit for the director (EDIT.JSON in the project folder).
    let timeline = EditTimeline()
    let backup = BackupManager()
    let liveView = LiveViewServer()
    /// Overlay tab: a clip frame with a live camera on top.
    let overlay = OverlayCompositor()
    let monitor = MonitorOutput()
    /// Live sound for the monitor "as it is recorded": the audio interface when it is used, else camera A's SDI
    /// sound (camera B's when A is off). Read on the capture threads.
    private enum LiveAudioOrigin { case interface, cameraA, cameraB }
    private let liveAudioOrigin = OSAllocatedUnfairLock<LiveAudioOrigin>(initialState: .cameraA)
    private var liveViewTimer: Timer?
    private var cancellables = Set<AnyCancellable>()
    /// LUT chosen last for each camera (loaded in the background; an older load is dropped).
    private var lutRequest: [CameraRole: String] = [:]
    /// Mask, LUT and logo of each input, sent together to its channel.
    private var adjustments: [CameraRole: PictureAdjuster.Settings] = [.a: .init(), .b: .init()]

    /// Changes the mask / LUT of one input and hands both to its channel (main thread).
    private func setAdjustments(for role: CameraRole, _ change: (inout PictureAdjuster.Settings) -> Void) {
        var new = adjustments[role] ?? .init()
        change(&new)
        guard new != adjustments[role] else { return }
        adjustments[role] = new
        (role == .a ? recorder.channelA : recorder.channelB).setAdjustments(new)
    }

    init() {
        settings = AppSettings()
        recorder = RecordingController(settings: settings)
        projects = ProjectStore(settings: settings)
        // Never list the take that is being written right now.
        library.excludedTake = { [weak recorder = self.recorder] in recorder?.activeTake }
        library.cameraNames = { [weak settings = self.settings] in settings?.cameraNames ?? CameraNames() }
        // Keep the open project's slate (take number, shooting day, …) saved in its PROJECT.JSON.
        settings.$slate
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] slate in self?.projects.saveSlate(slate) }
            .store(in: &cancellables)
        // Live view for phones: camera JPEGs go straight from the preview queue to the server.
        recorder.channelA.preview.onJPEG = { [weak liveView = self.liveView] jpeg in liveView?.updateFrame(camera: "A", jpeg: jpeg) }
        recorder.channelB.preview.onJPEG = { [weak liveView = self.liveView] jpeg in liveView?.updateFrame(camera: "B", jpeg: jpeg) }
        // Slate field changed on the phone (script): episode / scene / shot / take / card / INT-EXT / DAY-NIGHT – like in Record,
        // not while recording (a new scene or shot starts again at take 1).
        liveView.onSetSlate = { [weak self] field, value in
            guard let self, !self.recorder.isRecording else { return false }
            switch field {
            case "episode":
                guard self.settings.episodes else { return false }
                self.recorder.setSlateEpisode(value)
            case "scene": self.recorder.setSlateScene(value)
            case "shot": self.recorder.setSlateShot(value)
            case "take":
                guard let take = Int(value), (1...999).contains(take) else { return false }
                self.settings.slate.take = take
            case "cardA": self.settings.slate.cardA = value
            case "cardB": self.settings.slate.cardB = value
            case "location":
                guard let location = SlateInfo.Location(rawValue: value) else { return false }
                self.settings.slate.location = location
            case "time":
                guard let time = SlateInfo.TimeOfDay(rawValue: value) else { return false }
                self.settings.slate.timeOfDay = time
            default: return false
            }
            self.updateLiveView()
            return true
        }

        // Blackmagic monitor: live pictures and formats of both inputs, device / source from the project settings.
        recorder.channelA.onPicture = { [weak monitor = self.monitor, weak overlay = self.overlay] picture, timecode in
            monitor?.submit(picture, role: .a, timecode: timecode)
            overlay?.submitLive(picture, role: .a)
        }
        recorder.channelB.onPicture = { [weak monitor = self.monitor, weak overlay = self.overlay] picture, timecode in
            monitor?.submit(picture, role: .b, timecode: timecode)
            overlay?.submitLive(picture, role: .b)
        }
        // Sound for the monitor: the live sound as it is recorded, and the clip's on Playback.
        recorder.channelA.onAudio = { [weak monitor = self.monitor, origin = liveAudioOrigin] audio in
            guard origin.withLock({ $0 }) == .cameraA else { return }
            monitor?.submitAudio(audio.data, frames: audio.sampleFrames, channels: audio.channels, kind: .live)
        }
        recorder.channelB.onAudio = { [weak monitor = self.monitor, origin = liveAudioOrigin] audio in
            guard origin.withLock({ $0 }) == .cameraB else { return }
            monitor?.submitAudio(audio.data, frames: audio.sampleFrames, channels: audio.channels, kind: .live)
        }
        recorder.onInterfaceAudio = { [weak monitor = self.monitor, origin = liveAudioOrigin] chunk in
            guard origin.withLock({ $0 }) == .interface else { return }
            monitor?.submitAudio(chunk.data, frames: chunk.frames, channels: chunk.channels, kind: .live)
        }
        player.onMonitorAudio = { [weak monitor = self.monitor] data, frames, channels in
            monitor?.submitAudio(data, frames: frames, channels: channels, kind: .playback)
        }
        // Slate line on the monitor: the slate being recorded, and the clip's on Playback.
        settings.$slate.combineLatest(player.$slate)
            .map { live, clip in (live.shortLabel, clip?.shortLabel ?? "") }
            .removeDuplicates { $0 == $1 }
            .sink { [weak monitor = self.monitor] live, clip in monitor?.setSlate(live: live, playback: clip) }
            .store(in: &cancellables)
        settings.$audioInterfaceMode.combineLatest(settings.$cameraAOn, settings.$cameraCount)
            .sink { [origin = liveAudioOrigin] mode, aOn, count in
                let value: LiveAudioOrigin = mode != .off ? .interface : (aOn || count < 2 ? .cameraA : .cameraB)
                origin.withLock { $0 = value }
            }
            .store(in: &cancellables)
        settings.$monitorAudioLive.combineLatest(settings.$monitorAudioLiveVolume, settings.$monitorAudioPlayback,
                                                 settings.$monitorAudioPlaybackVolume)
            .sink { [weak monitor = self.monitor] liveOn, liveVolume, playbackOn, playbackVolume in
                monitor?.setAudio(liveOn: liveOn, liveVolume: liveVolume, playbackOn: playbackOn, playbackVolume: playbackVolume)
            }
            .store(in: &cancellables)
        recorder.channelA.$format.sink { [weak monitor = self.monitor] f in monitor?.setFormat(f, for: .a) }.store(in: &cancellables)
        recorder.channelB.$format.sink { [weak monitor = self.monitor] f in monitor?.setFormat(f, for: .b) }.store(in: &cancellables)
        // Flip / flop of the inputs (project settings, buttons above the pictures).
        // H.265: start the hardware encoder ahead of the first take.
        settings.$proResFlavor.filter { $0 == .hevc }.first().sink { _ in HEVCWarmup.run() }.store(in: &cancellables)
        settings.$orientationA.removeDuplicates().sink { [weak recorder = self.recorder] o in recorder?.channelA.setOrientation(o) }.store(in: &cancellables)
        settings.$orientationB.removeDuplicates().sink { [weak recorder = self.recorder] o in recorder?.channelB.setOrientation(o) }.store(in: &cancellables)
        // Mask and LUT: burned into each input's pictures – screen, monitor, phones and the recording.
        for role in CameraRole.allCases {
            (role == .a ? settings.$maskA : settings.$maskB)
                .sink { [weak self] mask in
                    self?.setAdjustments(for: role) { $0.maskAspect = mask.aspect; $0.maskOpacity = mask.opacity }
                }
                .store(in: &cancellables)
        }

        // No valid licence: the DualCamRecorder logo in every picture (gone as soon as a licence is imported).
        // (@Published sends the new value before the property has it – the state from the sink is used.)
        License.shared.$state
            .sink { [weak self] state in
                let logo = License.shared.showsLogo(for: state)
                for role in CameraRole.allCases { self?.setAdjustments(for: role) { $0.logo = logo } }
            }
            .store(in: &cancellables)

        // LUT button above each live picture, per project.
        // (@Published sends the new value before the property has it – the choice is kept in `lutRequest`.)
        for role in CameraRole.allCases {
            (role == .a ? settings.$lutA : settings.$lutB)
                .combineLatest(LUTLibrary.shared.$names, LUTLibrary.shared.$revision)
                .sink { [weak self] name, _, _ in
                    self?.lutRequest[role] = name
                    LUTLibrary.shared.load(name) { lut in
                        guard let self, self.lutRequest[role] == name else { return }   // a newer choice wins
                        self.setAdjustments(for: role) { $0.lut = lut }
                    }
                }
                .store(in: &cancellables)
        }
        // Info bar (operator, focus puller …) of each input on the Blackmagic monitor, with the camera's name.
        settings.$infoA.combineLatest(settings.$cameraNameA).removeDuplicates { $0 == $1 }
            .sink { [weak monitor = self.monitor] text, name in monitor?.setInfo(text, name: name, for: .a) }.store(in: &cancellables)
        // Live edit: the camera in the cut gets a coloured frame on the monitor.
        recorder.$liveCut.removeDuplicates()
            .sink { [weak monitor = self.monitor] cut in monitor?.setLiveCut(cut) }.store(in: &cancellables)
        settings.$infoB.combineLatest(settings.$cameraNameB).removeDuplicates { $0 == $1 }
            .sink { [weak monitor = self.monitor] text, name in monitor?.setInfo(text, name: name, for: .b) }.store(in: &cancellables)
        // (The output is the first device found with one – the UltraStudio Monitor.)
        settings.$monitorEnabled.combineLatest(settings.$monitorSource, recorder.$outputDevices)
            .sink { [weak monitor = self.monitor] enabled, source, devices in
                let found = devices.first?.identifier
                monitor?.configure(deviceID: enabled ? (found ?? "not-found") : "", source: source, available: found != nil)
            }
            .store(in: &cancellables)

        // Never copy the files of the take that is being recorded.
        backup.isExcluded = { [weak recorder = self.recorder, weak settings = self.settings] name in
            guard let take = recorder?.activeTake, let settings else { return false }
            if let parsed = TakeNaming.parse(name, names: settings.cameraNames) { return parsed.take == take }
            return false
        }
        // Back up after every take (and once more when CLIPLOG.CSV has been rewritten).
        NotificationCenter.default.publisher(for: .takeFinished)
            .sink { [weak self] _ in
                self?.backup.sync()
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.backup.sync() }
            }
            .store(in: &cancellables)
        // A take cut live (while recording or on Playback) → a new sequence in Edit (the shorter of the two
        // files sets the length).
        NotificationCenter.default.publisher(for: .liveEditRecorded)
            .compactMap { $0.object as? LiveEditTake }
            .sink { [weak self] take in
                Task { @MainActor in
                    var lengths: [Double] = []
                    for file in [take.fileA, take.fileB] {
                        let url = take.folder.appendingPathComponent(file)
                        if let d = try? await AVURLAsset(url: url).load(.duration).seconds, d > 0 { lengths.append(d) }
                    }
                    guard let self, lengths.count == 2 else { return }
                    let segments = EditTimeline.liveEditSegments(take, length: lengths.min()!)
                    guard !segments.isEmpty else { return }
                    self.timeline.addSequence(name: "Live edit · \(take.label)", segments: segments, folder: take.folder)
                }
            }
            .store(in: &cancellables)
        settings.$backupEnabled.combineLatest(settings.$backupRootPath)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in self?.configureBackup() }
            .store(in: &cancellables)
        // …and its settings (cameras, codec, audio, names, devices).
        settings.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.projects.saveSettings(self.settings.projectSettings)
            }
            .store(in: &cancellables)
    }

    /// Records into the project folder and restores the project's slate (production/director/DoP filled in).
    func open(_ entry: ProjectEntry) {
        guard !recorder.isRecording else { return }
        if projects.current != nil { closeProject() }
        let opened = projects.markOpened(entry)
        settings.recordFolderPath = opened.folder.path
        // Project settings: cameras, codec, audio … (new / older projects start from the current ones).
        settings.apply(opened.project.settings ?? settings.projectSettings)
        settings.cameraAOn = true
        settings.cameraBOn = true
        projects.saveSettings(settings.projectSettings)
        recorder.restartSources()

        var slate = opened.project.slate ?? {
            // New project: EXT / DAY by default.
            var fresh = SlateInfo()
            fresh.location = .exterior
            fresh.timeOfDay = .day
            return fresh
        }()
        slate.production = opened.project.name
        if !opened.project.director.isEmpty { slate.director = opened.project.director }
        if !opened.project.dop.isEmpty { slate.cameraOperator = opened.project.dop }
        slate.note = ""
        slate.good = false
        slate.recordedAt = nil
        if !settings.episodes { slate.episode = "" }
        settings.slate = slate

        player.load(nil)
        timeline.load(folder: opened.folder)
        library.cueLatestOnShow = true
        recorder.refreshNextTake()
        recorder.cameraTriggerAllowed = true
        configureBackup()
        let folder = opened.folder
        let names = settings.cameraNames
        DispatchQueue.global(qos: .utility).async { ClipLog.rebuild(folder: folder, names: names) }
        NotificationCenter.default.post(name: .takeFinished, object: nil)   // re-scan clip list
    }

    /// Back to the welcome page; the current slate is kept with the project.
    func closeProject() {
        guard !recorder.isRecording else { return }
        recorder.cameraTriggerAllowed = false
        player.load(nil)
        timeline.load(folder: nil)
        projects.closeCurrent(saving: settings.slate)
        backup.configure(source: nil, destination: nil)
    }

    // MARK: - Live view for phones

    func setLiveView(_ on: Bool) {
        if on {
            liveView.start()
            liveViewTimer?.invalidate()
            liveViewTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.updateLiveView()
            }
        } else {
            liveView.stop()
            liveViewTimer?.invalidate()
            liveViewTimer = nil
            recorder.channelA.preview.streamEnabled = false
            recorder.channelB.preview.streamEnabled = false
        }
    }

    /// One frame in ms for the phone's clap flash (25 fps when no signal is known).
    private static func clapFrameMs(_ durations: [Double]) -> Int {
        let longest = durations.filter { $0 > 0 && $0 < 1 }.max() ?? 0.04
        return Int((longest * 1000).rounded(.up))
    }

    private static let boardDate: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d. M. yyyy"
        return f
    }()

    /// Status for the phone page; JPEGs are only produced while a phone is watching.
    private func updateLiveView() {
        let watching = liveView.hasViewers
        recorder.channelA.preview.streamEnabled = watching && settings.isCameraOn(.a)
        recorder.channelB.preview.streamEnabled = watching && settings.isCameraOn(.b)
        recorder.channelA.preview.streamQuality = liveView.quality
        recorder.channelB.preview.streamQuality = liveView.quality
        guard watching else { return }

        let names = settings.cameraNames
        var files = ""
        if let take = recorder.activeTake {
            files = TakeNaming.fileName(take: take, role: .a, slate: recorder.recordingSlate, names: names)
            if recorder.channelB.isRecording {
                files += "  ·  " + TakeNaming.fileName(take: take, role: .b, slate: recorder.recordingSlate, names: names)
            }
        } else {
            files = "Next: " + TakeNaming.fileName(take: recorder.nextTake, role: .a, slate: settings.slate, names: names)
        }
        let slate = recorder.recordingSlate ?? settings.slate
        let status: [String: Any] = [
            "project": projects.current?.project.name ?? "Benjoni Video Assist",
            "recording": recorder.isRecording,
            "rehearsal": recorder.isRehearsal,
            "elapsed": DisplayFormat.duration(recorder.elapsed),
            "files": files,
            "slate": slate.shortLabel + (slate.good ? "  ★" : "") + (slate.mos ? "  MOS" : ""),
            "nameA": names.a,
            "nameB": names.b,
            "showA": settings.isCameraOn(.a),
            "twoCameras": settings.isCameraOn(.b),
            // Everything the black slate on the phone shows.
            "board": [
                "production": slate.production,
                "day": slate.shootingDay,
                "episodes": settings.episodes,
                "episode": slate.episode,
                "scene": slate.scene,
                "shot": slate.shot,
                "take": slate.take,
                "location": slate.location == .none ? "" : slate.location.rawValue,
                "time": slate.timeOfDay == .none ? "" : slate.timeOfDay.rawValue,
                "mos": slate.mos,
                "good": slate.good,
                "rehearsal": slate.rehearsal || recorder.isRehearsal,
                "director": slate.director,
                "dop": slate.cameraOperator,
                "note": settings.slate.note,
                "cardA": slate.cardA,
                "cardB": slate.cardB,
                "date": Self.boardDate.string(from: Date()),
            ] as [String: Any],
            // Longest frame of the cameras that are on (ms): the phone's clap flash lasts one such frame,
            // so every camera gets at least one white frame.
            "frameMs": Self.clapFrameMs([recorder.channelA, recorder.channelB]
                .filter { settings.isCameraOn($0.role) }
                .map(\.signal.frameDuration)),
        ]
        if let json = try? JSONSerialization.data(withJSONObject: status) {
            liveView.updateStatus(json)
        }
    }

    /// Backup of the open project to <backup root>/<project folder name>, if enabled.
    func configureBackup() {
        guard let project = projects.current, settings.backupEnabled,
              let destination = BackupManager.destination(root: settings.backupRootPath, projectFolder: project.folder)
        else {
            backup.configure(source: nil, destination: nil)
            return
        }
        backup.configure(source: project.folder, destination: destination)
    }

    /// Keeps the open project's details in step after editing it on the welcome page.
    func applyEdited(_ entry: ProjectEntry) {
        guard projects.current?.id == entry.id || projects.current?.folder == entry.folder else { return }
        settings.recordFolderPath = entry.folder.path
        settings.slate.production = entry.project.name
        if !entry.project.director.isEmpty { settings.slate.director = entry.project.director }
        if !entry.project.dop.isEmpty { settings.slate.cameraOperator = entry.project.dop }
        recorder.refreshNextTake()
    }
}

@main
struct DualCamRecorderApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Benjoni Video Assist") {
            // GeometryReader: the window's minimum size is just the frame below. Without it SwiftUI measures the
            // whole window content on every change (timecode, meters, stats …) – up to 40 % of the main thread,
            // which made the live pictures stutter.
            GeometryReader { geo in
                ContentView(model: model, settings: model.settings, projects: model.projects)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .frame(minWidth: 1100, minHeight: 700)
            .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1500, height: 950)
        .commands {
            CommandGroup(replacing: .help) {
                HelpMenuButton()
                ShowTourMenuButton(projects: model.projects)
            }
            CommandGroup(after: .appInfo) {
                LicenseMenuButton()
                UpdateMenuButton()
            }
        }

        Window("License", id: "license") {
            LicenseView()
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Window("Software Update", id: "update") {
            UpdateView()
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Window("Benjoni Video Assist Help", id: "help") {
            HelpView()
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 720, height: 760)

        Settings {
            SettingsView(settings: model.settings, controller: model.recorder, model: model)
                .preferredColorScheme(.dark)
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var projects: ProjectStore
    /// 0 Record · 1 Playback · 2 Edit · 3 Overlay
    @State private var tab = 0
    @StateObject private var editPlayer = EditPlayer()
    /// Hide everything except the camera pictures / players (⌘F).
    @State private var screensOnly = false
    @State private var showProjectSettings = false
    @State private var exportingPDF = false
    @Environment(\.openWindow) private var openWindow
    @State private var tabKeyMonitor: Any?
    @State private var clickMonitor: Any?

    /// Project name in the middle of the toolbar – no glass capsule around it on macOS 26.
    private var projectTitle: some View {
        Label(projects.current?.project.name ?? "", systemImage: "film")
            .labelStyle(.titleAndIcon)
            .font(.title.weight(.bold))
    }

    var body: some View {
        Group {
            if let project = projects.current {
                workspace
                    .navigationTitle(project.project.name)
                    .modifier(HiddenToolbarTitle())
            } else {
                WelcomeView(model: model, projects: projects, settings: settings)
                    .navigationTitle("Benjoni Video Assist")
            }
        }
        .onAppear { applyActivity() }
        .onValueChange(of: settings.showWaveform) { _, _ in applyActivity() }
        .onValueChange(of: settings.monitorPlaybackLive) { _, _ in applyActivity() }
        .onValueChange(of: projects.current?.id) { _, _ in
            tab = 0
            screensOnly = false
            applyActivity()
        }
        .onAppear { installTabKeys() }
        // The tour points at the Record tab: show it (with all controls) while a bubble is open.
        .onReceive(Tour.shared.$step) { step in
            guard let step, step != .newProject, projects.current != nil else { return }
            tab = 0
            screensOnly = false
        }
        // REC after the trial without a license: the License window opens.
        .onReceive(NotificationCenter.default.publisher(for: License.neededNotification)) { _ in openWindow(id: "license") }
        // No valid license, or only a few days left: the License window opens at launch.
        .onAppear {
            let license = License.shared
            if license.isRequired, !license.isValid || (license.daysLeft ?? 99) <= License.warningDays {
                openWindow(id: "license")
            }
        }
        #if DEBUG
        .task { await runSnapshotsIfRequested() }
        .task { await openTourProjectIfRequested() }
        .task { await runDiskTestIfRequested() }
        .task { await runTriggerTestIfRequested() }
        .task { await runTrialTestIfRequested() }
        .task { await runSandboxTestIfRequested() }
        .task { await runStoreShotsIfRequested() }
        .task { await runLiveEditTestIfRequested() }
        .task { await runPlaybackLiveEditTestIfRequested() }
        .task { await runEditSpaceTestIfRequested() }
        .task { await runShortcutsTestIfRequested() }
        .task { await runFocusTestIfRequested() }
        .task { await runLayoutTestIfRequested() }
        .task { await runEditLayoutTestIfRequested() }
        .task { await runEditRollTestIfRequested() }
        .task { await runMarksAudioTestIfRequested() }
        .task { runLicenseImportTestIfRequested() }
        .task { await runPlaybackEndTestIfRequested() }
        .task { await runEditExportTestIfRequested() }
        .task { runMonitorLayoutTestIfRequested() }
        #endif
        .onDisappear {
            if let tabKeyMonitor { NSEvent.removeMonitor(tabKeyMonitor) }
            tabKeyMonitor = nil
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
        }
        // Daily update check; the Update window opens from here (after STOP when recording).
        .modifier(UpdateWindowOpener(recorder: model.recorder))
        .onValueChange(of: tab) { _, newTab in
            applyActivity()
            if newTab == 1 { model.library.cueLatestOnShow = true }
            if newTab != 1 { model.player.pause() }
        }
    }

    /// Record / Playback of the open project.
    private var workspace: some View {
        Group {
            if screensOnly {
                Group {
                    if tab == 0 {
                        RecordView(controller: model.recorder, settings: model.settings, backup: model.backup, screensOnly: true)
                    } else if tab == 1 {
                        PlaybackView(library: model.library, player: model.player, settings: model.settings,
                                     timeline: model.timeline, screensOnly: true)
                    } else if tab == 2 {
                        EditView(timeline: model.timeline, edit: editPlayer, library: model.library, settings: model.settings, screensOnly: true)
                    } else {
                        OverlayView(compositor: model.overlay, library: model.library, settings: model.settings, screensOnly: true)
                    }
                }
                .background {
                    // Tabs are hidden in this mode – switch with ⌘1 / ⌘2.
                    ZStack {
                        ShortcutButton(key: "1", modifiers: [.command]) { tab = 0 }
                        ShortcutButton(key: "2", modifiers: [.command]) { tab = 1 }
                        ShortcutButton(key: "3", modifiers: [.command]) { tab = 2 }
                        ShortcutButton(key: "4", modifiers: [.command]) { tab = 3 }
                    }
                }
            } else {
                // Record / Playback switch under the toolbar (TabView puts it into the title bar on macOS 26).
                VStack(spacing: 0) {
                    SegmentGroup {
                        Toggle(isOn: Binding(get: { tab == 0 }, set: { if $0 { tab = 0 } })) {
                            Label("Record", systemImage: "record.circle")
                        }
                        .help("Record (R, ⌘1) – on Record, R starts / stops the take")
                        Toggle(isOn: Binding(get: { tab == 1 }, set: { if $0 { tab = 1 } })) {
                            Label("Playback", systemImage: "play.fill")
                        }
                        .help("Playback (P, ⌘2)")
                        Toggle(isOn: Binding(get: { tab == 2 }, set: { if $0 { tab = 2 } })) {
                            Label("Edit", systemImage: "scissors")
                        }
                        .help("Edit for the director (E, ⌘3)")
                        Toggle(isOn: Binding(get: { tab == 3 }, set: { if $0 { tab = 3 } })) {
                            Label("Overlay", systemImage: "square.on.square")
                        }
                        .help("A clip frame with the live camera on top – to line up a new take (⌘4)")
                    }
                    .toggleStyle(SegmentToggleStyle(width: 180, minHeight: 38))
                    .font(.title3.weight(.semibold))
                    .tourAnchor(.tabs)
                    .padding(.top, 8)
                    if tab == 0 {
                        RecordView(controller: model.recorder, settings: model.settings, backup: model.backup)
                            .onAppear { Tour.shared.recordAppeared() }
                    } else if tab == 1 {
                        PlaybackView(library: model.library, player: model.player, settings: model.settings,
                                     timeline: model.timeline)
                    } else if tab == 2 {
                        EditView(timeline: model.timeline, edit: editPlayer, library: model.library, settings: model.settings)
                    } else {
                        OverlayView(compositor: model.overlay, library: model.library, settings: model.settings)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)   // same corners on Record and Playback
                .overlay(alignment: .bottomTrailing) {
                    Text("Benjoni Video Assist")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomLeading) {
                    Text("Made by BENJONI")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .allowsHitTesting(false)
                }
            }
        }
        .overlay { DiskAlertOverlay(recorder: model.recorder) }
        .sheet(isPresented: $exportingPDF) {
            ExportPDFSheet(library: model.library, settings: settings)
        }
        .sheet(isPresented: $showProjectSettings) {
            ProjectSettingsView(model: model, settings: settings, recorder: model.recorder, backup: model.backup, monitor: model.monitor)
        }
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .principal) { projectTitle }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { projectTitle }
            }
            ToolbarItem(placement: .navigation) {
                Button {
                    model.closeProject()
                } label: {
                    Label("Projects", systemImage: "square.grid.2x2")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(model.recorder.isRecording)
                .help(model.recorder.isRecording ? "Stop recording first" : "Back to the project list")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    exportingPDF = true
                } label: {
                    Label("Export PDF…", systemImage: "doc.richtext")
                        .labelStyle(.titleAndIcon)
                }
                .tourAnchor(.exportPDF)
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .help("Clip report by shooting day, with pictures (⇧⌘P)")
                .disabled(model.recorder.isRecording)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showProjectSettings = true
                } label: {
                    Label("Project settings", systemImage: "gearshape")
                        .labelStyle(.titleAndIcon)
                }
                .tourAnchor(.projectSettings)
                .keyboardShortcut(",", modifiers: [.command, .option])
                .help("Cameras, codec, audio of this project (⌥⌘,)")
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $settings.showWaveform) {
                    Label("Waveform", systemImage: "waveform.path.ecg")
                        .labelStyle(.titleAndIcon)
                }
                .toggleStyle(.button)
                .tourAnchor(.waveform)
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .help("Luma waveform over each picture (⇧⌘W)")
            }
            if settings.monitorEnabled {
                ToolbarItem(placement: .primaryAction) { MonitorMenu(settings: settings, monitor: model.monitor) }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openWindow(id: "help")
                } label: {
                    Label("Help", systemImage: "questionmark.circle")
                        .labelStyle(.titleAndIcon)
                }
                .tourAnchor(.help)
                .help("Keyboard shortcuts, symbols and file names (⌘?)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    screensOnly.toggle()
                } label: {
                    Label(screensOnly ? "Show controls" : "Screens only",
                          systemImage: screensOnly ? "slider.horizontal.3" : "rectangle.split.2x1")
                        .labelStyle(.titleAndIcon)
                }
                .tourAnchor(.screensOnly)
                .keyboardShortcut("f", modifiers: [.command])
                .help(screensOnly ? "Show all controls (⌘F)" : "Hide everything except the pictures (⌘F)")
            }
        }
    }


    /// Plain keys (ignored while typing in a text field): on Record R = REC / STOP, S = rehearsal, I / O = IN / OUT;
    /// elsewhere R → Record, P → Playback, E → Edit. ⌘1 … ⌘4 → Record / Playback / Edit / Overlay.
    private func installTabKeys() {
        guard tabKeyMonitor == nil else { return }
        // A click outside a text field ends the typing there – otherwise the field would keep the plain keys.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if projects.current != nil, let window = event.window, window.sheetParent == nil,
               window.firstResponder is NSText, let content = window.contentView {
                var view = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
                while let v = view, !(v is NSText), !(v is NSTextField) { view = v.superview }
                if view == nil { Self.leaveTextField(in: window) }
            }
            return event
        }
        tabKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Return, enter and esc end the typing in a one-line field (after the field has handled the key).
            if projects.current != nil, [36, 76, 53].contains(event.keyCode), let window = NSApp.keyWindow,
               window.sheetParent == nil, (window.firstResponder as? NSText)?.isFieldEditor == true {
                Self.leaveTextField(in: window)
            }
            let digit = Self.digit(of: event)
            if projects.current != nil, NSApp.keyWindow?.attachedSheet == nil,
               event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               let digit, let index = ["1", "2", "3", "4"].firstIndex(of: digit) {
                tab = index
                return nil
            }
            guard projects.current != nil,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSText),
                  NSApp.keyWindow?.attachedSheet == nil else { return event }
            switch digit ?? event.charactersIgnoringModifiers?.lowercased() {
            // Live edit: 1 / 2 cut to camera A / B (Record and Playback tabs).
            case "1" where tab == 0 && model.recorder.liveCut != nil: model.recorder.cut(to: .a); return nil
            case "2" where tab == 0 && model.recorder.liveCut != nil: model.recorder.cut(to: .b); return nil
            case "1" where tab == 1 && model.player.liveCut != nil: model.player.cut(to: .a); return nil
            case "2" where tab == 1 && model.player.liveCut != nil: model.player.cut(to: .b); return nil
            // Edit: space plays / pauses even when a list (clips, sequences) has the keyboard focus.
            case " " where tab == 2: editPlayer.togglePlay(); return nil
            // Record: R = REC / STOP (as the REC button: not while stopping or in a rehearsal), I / O = IN / OUT.
            case "r" where tab == 0:
                let recorder = model.recorder
                if case .stopping = recorder.state { return nil }
                if !recorder.isRehearsal, !event.isARepeat { recorder.toggleRecording() }
                return nil
            // S = rehearsal start / stop (as the REHEARSAL button: not while stopping or during a real take).
            case "s" where tab == 0:
                let recorder = model.recorder
                if case .stopping = recorder.state { return nil }
                guard !event.isARepeat else { return nil }
                if recorder.isRehearsal { recorder.toggleRecording() } else if !recorder.isRecording { recorder.startRehearsal() }
                return nil
            case "i" where tab == 0: if model.recorder.isRecording, !event.isARepeat { model.recorder.markIn() }; return nil
            case "o" where tab == 0: if model.recorder.isRecording, !event.isARepeat { model.recorder.markOut() }; return nil
            // Playback has its own I / O (Set IN / Set OUT buttons).
            case "i" where tab == 1, "o" where tab == 1: return event
            case "r": tab = 0; return nil
            case "p": tab = 1; return nil
            case "e": tab = 2; return nil
            default: return event
            }
        }
    }

    /// The number keys 1 … 4 by their place on the keyboard: a Slovak, Czech or French layout types + ľ š č … there.
    private static func digit(of event: NSEvent) -> String? {
        if let typed = event.charactersIgnoringModifiers, ["1", "2", "3", "4"].contains(typed) { return typed }
        return [18: "1", 19: "2", 20: "3", 21: "4"][event.keyCode]
    }

    /// Takes the keyboard focus from the text field once the current event is handled (what was typed is kept).
    private static func leaveTextField(in window: NSWindow) {
        let editor = window.firstResponder
        DispatchQueue.main.async {
            if window.firstResponder === editor { window.makeFirstResponder(nil) }
        }
    }

    /// Previews / waveforms only where they are visible.
    private func applyActivity() {
        let inProject = projects.current != nil
        let recordVisible = inProject && tab == 0
        let playbackVisible = inProject && tab == 1
        model.recorder.channelA.preview.isActive = recordVisible
        model.recorder.channelB.preview.isActive = recordVisible
        model.recorder.channelA.preview.waveformEnabled = settings.showWaveform && recordVisible
        model.recorder.channelB.preview.waveformEnabled = settings.showWaveform && recordVisible
        model.player.waveformEnabled = settings.showWaveform && playbackVisible
        model.overlay.isActive = inProject && tab == 3
        // Monitor output: the clip being played on Playback, the cut on Edit, the cameras everywhere else.
        if playbackVisible && !settings.monitorPlaybackLive {
            model.monitor.setPlayback { [weak player = model.player] in
                player?.monitorFrames() ?? MonitorPlaybackFrames(frameDuration: CMTime(value: 1, timescale: 25))
            }
        } else if inProject && tab == 3 {
            model.monitor.setPlayback { [weak overlay = model.overlay] in
                overlay?.monitorFrames ?? MonitorPlaybackFrames(frameDuration: CMTime(value: 1, timescale: 25), program: true)
            }
        } else if inProject && tab == 2 {
            model.monitor.setPlayback { [weak edit = editPlayer] in
                edit?.monitorFrames() ?? MonitorPlaybackFrames(frameDuration: CMTime(value: 1, timescale: 25), program: true)
            }
        } else {
            model.monitor.setPlayback(nil)
        }
    }
}


#if DEBUG
extension ContentView {
    /// Debug only: `-tourOpenProject <name>` opens the project after 2 s (test of the tour, with `-tourStep <n>`).
    @MainActor
    func openTourProjectIfRequested() async {
        guard let name = UserDefaults.standard.string(forKey: "tourOpenProject") else { return }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if let entry = projects.projects.first(where: { $0.project.name == name }) { model.open(entry) }
    }

    /// Debug only: `-snapshotDir <folder> -snapshotProject <name>` opens the project, saves pictures of the
    /// window for Record / Playback / Edit (drawn by the app itself, works without screen capture) and quits.
    @MainActor
    func runSnapshotsIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "snapshotDir"), let name = args.string(forKey: "snapshotProject") else { return }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        // -snapshotWindowSize 1372x869: pictures of a smaller window.
        if let size = args.string(forKey: "snapshotWindowSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
           let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
            window.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        for (index, label) in ["record", "playback", "edit"].enumerated() {
            tab = index
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            saveWindowPicture(to: URL(fileURLWithPath: dir).appendingPathComponent("\(label).png"))
        }
        // Masks: 2.35 at 75 % on A, custom 1.33 on B – Record and Playback, a demo picture, the settings popover.
        let savedMasks = (settings.maskA, settings.maskB)
        var maskA = FrameMask(); maskA.ratio = .r235; maskA.opacity = 0.75
        var maskB = FrameMask(); maskB.ratio = .custom; maskB.customRatio = 1.33
        settings.maskA = maskA
        settings.maskB = maskB
        for (index, label) in ["record", "playback"].enumerated() {
            tab = index
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            saveWindowPicture(to: URL(fileURLWithPath: dir).appendingPathComponent("\(label)_mask.png"))
        }
        let maskDemos: [(String, FrameMask)] = [("185", { var m = FrameMask(); m.ratio = .r185; return m }()),
                                               ("200", { var m = FrameMask(); m.ratio = .r200; m.opacity = 0.5; return m }()),
                                               ("235", maskA), ("133", maskB)]
        for (label, mask) in maskDemos {
            let view = NSHostingView(rootView: Image("DemoWide").resizable().frame(width: 960, height: 540)
                .overlay { FrameMaskOverlay(mask: mask) })
            view.frame = NSRect(x: 0, y: 0, width: 960, height: 540)
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mask_demo_\(label).png"))
            }
        }
        let popover = NSHostingView(rootView: FrameMaskSettings(mask: .constant(maskB), title: "Mask – Camera A")
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        popover.frame = NSRect(origin: .zero, size: popover.fittingSize)
        popover.layoutSubtreeIfNeeded()
        if let rep = popover.bitmapImageRepForCachingDisplay(in: popover.bounds) {
            popover.cacheDisplay(in: popover.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("mask_settings.png"))
        }
        // Edit slate sheet at its minimum width (narrower sheets cut the edges off).
        let slateSheet = NSHostingView(rootView: SlateEditSheet(slate: SlateInfo(), takeName: "Clip 030", onSave: { _ in })
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        slateSheet.frame = NSRect(x: 0, y: 0, width: 1100, height: 520)   // the sheet's minimum width
        slateSheet.layoutSubtreeIfNeeded()
        if let rep = slateSheet.bitmapImageRepForCachingDisplay(in: slateSheet.bounds) {
            slateSheet.cacheDisplay(in: slateSheet.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("slate_sheet.png"))
        }
        settings.maskA = savedMasks.0
        settings.maskB = savedMasks.1
        // Overlay tab: the window and the composed picture in each mode.
        tab = 3
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        saveWindowPicture(to: URL(fileURLWithPath: dir).appendingPathComponent("overlay.png"))
        for mode in OverlayMode.allCases {
            model.overlay.mode = mode
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            try? model.overlay.debugCompositePNG()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("overlay_\(mode.rawValue).png"))
        }
        // …and with the demo pictures.
        model.overlay.setDemoLive(OverlayCompositor.assetPicture(named: "DemoClose"))
        model.overlay.setStill(OverlayCompositor.assetPicture(named: "DemoWide"), frameDuration: CMTime(value: 1, timescale: 25))
        for mode in OverlayMode.allCases {
            model.overlay.mode = mode
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            try? model.overlay.debugCompositePNG()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("overlay_demo_\(mode.rawValue).png"))
        }
        model.overlay.setDemoLive(nil)
        model.overlay.mode = .mix
        tab = 0
        // Live view for phones: server on, its settings section drawn off screen.
        model.setLiveView(true)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let live = NSHostingView(rootView: Form { LiveViewSettingsSection(model: model, server: model.liveView) }
            .formStyle(.grouped).frame(width: 720, height: 520).preferredColorScheme(.dark))
        live.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        live.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 500_000_000)
        if let rep = live.bitmapImageRepForCachingDisplay(in: live.bounds) {
            live.cacheDisplay(in: live.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("live_view.png"))
        }
        // Project settings sheet, drawn off screen.
        let sheet = NSHostingView(rootView: ProjectSettingsView(model: model, settings: settings, recorder: model.recorder, backup: model.backup, monitor: model.monitor)
            .frame(width: 720, height: 1700).preferredColorScheme(.dark))
        sheet.frame = NSRect(x: 0, y: 0, width: 720, height: 1700)
        sheet.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if let rep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) {
            sheet.cacheDisplay(in: sheet.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("project_settings.png"))
        }
        // Help window, whole content (no scroll view).
        let help = NSHostingView(rootView: HelpView.content.frame(width: 900).fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        help.frame = NSRect(origin: .zero, size: help.fittingSize)
        help.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: 500_000_000)
        if let rep = help.bitmapImageRepForCachingDisplay(in: help.bounds) {
            help.cacheDisplay(in: help.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("help.png"))
        }
        // Clip reports of the project (landscape + portrait, camera setup lines when any clip has them).
        for portrait in [false, true] {
            let takes = model.library.takes
            let options = ReportOptions(portrait: portrait, cameraNames: settings.cameraNames,
                                        cameraSetup: takes.contains { $0.slate.map { !$0.setupA.isEmpty || !$0.setupB.isEmpty } ?? false })
            let clips = await PDFReport.prepare(takes: takes, options: options)
            try? PDFReport.write(clips: clips, production: settings.slate.production, options: options,
                                 to: URL(fileURLWithPath: dir).appendingPathComponent(portrait ? "report_portrait.pdf" : "report.pdf"))
        }
        exit(0)
    }

    /// Debug only: `-triggerTestProject <name> -triggerTestDir <folder>` (with `-simCameraRec <s>`): records with the
    /// camera trigger on – the simulated camera starts and stops the take; then REC in the app while the camera
    /// stands (warning). Saves pictures, the SDI data log and result.txt (slate timecode) and quits.
    /// Debug only: `-editExportTestDir <folder> -editExportTestProject <name>` exports the project's edit with
    /// "Clip info in picture" on (edit_burnin.mov) and off (edit_plain.mov), saves the Edit tab picture and quits.
    @MainActor
    func runEditExportTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "editExportTestDir"), let name = args.string(forKey: "editExportTestProject") else { return }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        tab = 2
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        saveWindowPicture(to: URL(fileURLWithPath: dir).appendingPathComponent("edit.png"))
        var lines = ["segments \(model.timeline.segments.count)"]
        if let folder = model.timeline.folder {
            for (file, burnIn) in [("edit_burnin.mov", true), ("edit_plain.mov", false)] {
                do {
                    try await EditComposition.export(segments: model.timeline.segments, folder: folder,
                                                     to: URL(fileURLWithPath: dir).appendingPathComponent(file), burnIn: burnIn) { _ in }
                    lines.append("\(file) ok")
                } catch {
                    lines.append("\(file) \(error.localizedDescription)")
                }
            }
        }
        try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appendingPathComponent("edit_export.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-monitorLayoutDir <folder>` saves the monitor output picture of every layout (demo pictures,
    /// info bars, live cut on A; plus the Edit cut) as PNG and quits.
    func runMonitorLayoutTestIfRequested() {
        guard let dir = UserDefaults.standard.string(forKey: "monitorLayoutDir") else { return }
        let a = OverlayCompositor.assetPicture(named: "DemoClose"), b = OverlayCompositor.assetPicture(named: "DemoWide")
        let monitor = MonitorOutput()
        monitor.setInfo("Operator Jana · 35 mm", name: "A", for: .a)
        monitor.setInfo("Focus Peter · 85 mm", name: "B", for: .b)
        monitor.setLiveCut(.a)
        monitor.setSlate(live: "Day 23 · Scene 12B · Shot 3A · Take 4", playback: "")
        monitor.debugSetTimecodes([.a: "10:21:33:12", .b: "10:21:33:13"])
        for source in MonitorSource.allCases {
            try? monitor.debugPicture(a: a, b: b, source: source)?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("monitor_\(source.rawValue).png"))
        }
        let timings = MonitorSource.allCases.map { source in
            String(format: "%@ %.1f ms", source.rawValue, monitor.debugComposeMillis(a: a, b: b, source: source))
        }
        try? timings.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appendingPathComponent("timings.txt"),
                                                   atomically: true, encoding: .utf8)
        try? monitor.debugPicture(a: a, b: b, source: .stackedRight, program: true)?
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("monitor_stackedRight_edit.png"))
        // The Monitor toolbar button and its choices (drawn off screen; the open menu itself cannot be captured).
        let menuSettings = AppSettings()
        menuSettings.cameraCount = 2
        menuSettings.monitorSource = .stackedRight
        let menu = NSHostingView(rootView: VStack(alignment: .leading, spacing: 16) {
            MonitorMenu(settings: menuSettings, monitor: monitor).fixedSize()
            VStack(alignment: .leading, spacing: 8) { MonitorMenu.Choices(settings: menuSettings, monitor: monitor) }
                .padding(14).background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .windowBackgroundColor)))
        }.padding(20).frame(width: 520, alignment: .leading).background(Color(red: 0.11, green: 0.10, blue: 0.14)).preferredColorScheme(.dark))
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.frame = NSRect(x: 0, y: 0, width: 520, height: 300)
        menu.frame.size = menu.fittingSize
        menu.layoutSubtreeIfNeeded()
        if let rep = menu.bitmapImageRepForCachingDisplay(in: menu.bounds) {
            menu.cacheDisplay(in: menu.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("monitor_menu.png"))
        }
        exit(0)
    }

    /// Debug only: `-playbackEndTestDir <folder> -playbackEndTestProject <name>` plays the last second of the
    /// latest clip without loop and logs both players every 50 ms until 3 s after the end (playback_end.txt).
    @MainActor
    func runPlaybackEndTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "playbackEndTestDir"), let name = args.string(forKey: "playbackEndTestProject") else { return }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        if let size = args.string(forKey: "snapshotWindowSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
           let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
            window.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        tab = 1
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let player = model.player
        player.loopClip = false
        player.loopInOut = false
        player.seek(seconds: max(0, player.duration - 1))
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        var lines = ["duration \(player.duration) frame \(player.frameDuration.seconds)"]
        player.play()
        let start = Date()
        while Date().timeIntervalSince(start) < 4.5 {
            let a = player.playerA, b = player.playerB
            lines.append(String(format: "%.2f  A %.4f r%.1f %@  B %.4f r%.1f %@  playing %@  current %.4f",
                                Date().timeIntervalSince(start), a.currentTime().seconds, a.rate, "\(a.timeControlStatus.rawValue)",
                                b.currentTime().seconds, b.rate, "\(b.timeControlStatus.rawValue)", "\(player.isPlaying)", player.currentTime))
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        try? lines.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appendingPathComponent("playback_end.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-trialTestDir <folder> -trialTestProject <name>` (with `-requireLicense YES -trialStart …`)
    /// opens the project, presses REC once and writes whether it recorded, the message and the licence state.
    @MainActor
    func runTrialTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "trialTestDir"), let name = args.string(forKey: "trialTestProject") else { return }
        let out = URL(fileURLWithPath: dir)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let recorder = model.recorder
        let license = License.shared
        recorder.startRecording()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        var log = ["trial start: \(license.trialStart)", "trial days left: \(license.trialDaysLeft.map(String.init) ?? "over")",
                   "state: \(license.state)", "blocked: \(license.recordingBlocked)",
                   "recording: \(recorder.isRecording)", "message: \(recorder.errorMessage ?? "")",
                   "license window: \(NSApp.windows.contains { $0.title == "License" && $0.isVisible })"]
        saveWindowPicture(to: out.appendingPathComponent("trial_record.png"))
        if let window = NSApp.windows.first(where: { $0.title == "License" && $0.isVisible }), let view = window.contentView?.superview,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("trial_license.png"))
        }
        if recorder.isRecording {
            recorder.stopRecording()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        log.append("done")
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("trial.log"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-storeShotsDir <folder>` makes the App Store screenshots: a project with simulated cameras and a
    /// filled-in slate, a few takes, then the window at 1440 × 900 (2880 × 1800 on Retina) on every tab; quits.
    @MainActor
    func runStoreShotsIfRequested() async {
        guard let dir = UserDefaults.standard.string(forKey: "storeShotsDir") else { return }
        let out = URL(fileURLWithPath: dir)
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        // The pictures are taken from outside with screencapture -l (video layers too): the app writes
        // `ready_<name>` with its window number and waits for `shot_<name>`.
        func shot(_ name: String) async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })?.orderFrontRegardless()
            await sleep(1)
            let number = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })?.windowNumber ?? 0
            try? "\(number)".write(to: out.appendingPathComponent("ready_\(name)"), atomically: true, encoding: .utf8)
            for _ in 0..<300 where !FileManager.default.fileExists(atPath: out.appendingPathComponent("shot_\(name)").path) {
                await sleep(0.1)
            }
        }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        settings.showCameraSetup = UserDefaults.standard.object(forKey: "storeShotsCameraSetup") == nil || UserDefaults.standard.bool(forKey: "storeShotsCameraSetup")
        guard let entry = try? projects.create(name: "Night Ferry", director: "Jan Novak", dop: "Peter B", notes: "",
                                               location: URL(fileURLWithPath: UserDefaults.standard.string(forKey: "storeShotsProjectDir") ?? dir))
        else { exit(2) }
        model.open(entry)
        await sleep(3)
        var slate = settings.slate
        slate.production = "Night Ferry"; slate.shootingDay = "23"; slate.director = "Jan Novak"
        slate.cameraOperator = "Peter B"; slate.scene = "12B"; slate.shot = "3A"
        slate.location = .interior; slate.timeOfDay = .day
        slate.cardA = "A033"; slate.cardB = "B098"
        slate.setupA.lens = "Cooke 32mm"; slate.setupA.stop = "T4"; slate.setupA.focus = "3 m"
        slate.setupA.height = "1.5 m"; slate.setupA.tilt = "-5°"; slate.setupA.filter = "ND 0.6"
        slate.setupA.iso = "800"; slate.setupA.shutter = "180°"; slate.setupA.whiteBalance = "5600K"
        slate.setupB = slate.setupA
        slate.setupB.lens = "Zeiss 85mm"; slate.setupB.stop = "T2"; slate.setupB.focus = "3.2 m"
        slate.setupB.height = "1.40 m"; slate.setupB.tilt = "+10°"
        settings.slate = slate
        settings.infoA = "Operator: John Doe · Focus puller: Rebeca Doe"
        settings.infoB = "Operator: Tomas R · Focus: Eva M"
        if UserDefaults.standard.bool(forKey: "storeShotsFullScreen"),
           let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
            // -storeShotsFullScreen YES: the window in full screen (the picture is cropped to 16:10 afterwards).
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            await sleep(1)
            if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            await sleep(2)
            // The pointer away from the top edge, so the toolbar does not slide down over the tabs.
            if let screen = window.screen {
                CGWarpMouseCursorPosition(CGPoint(x: screen.frame.midX, y: screen.frame.height * 0.75))
            }
            await sleep(2)

        } else if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
            // macOS may reopen the window in full screen (an earlier full-screen run): back to a window first.
            if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil); await sleep(2) }
            // -storeShotsSize 1194x746: a smaller window when the screen is smaller (scaled up afterwards).
            let size = (UserDefaults.standard.string(forKey: "storeShotsSize") ?? "1440x900").split(separator: "x").compactMap { Double($0) }
            let frame = NSRect(x: 0, y: (window.screen?.visibleFrame.minY ?? 0), width: size.first ?? 1440, height: size.last ?? 900)
            window.setFrame(frame, display: true)
        }
        tab = 0
        // Three takes (-storeShotsTakes N for more); the second one is the good take.
        let takes = max(1, UserDefaults.standard.object(forKey: "storeShotsTakes") == nil ? 3 : UserDefaults.standard.integer(forKey: "storeShotsTakes"))
        for take in 0..<takes {
            model.recorder.startRecording()
            await sleep(1.5); model.recorder.markIn()
            await sleep(2.0); model.recorder.markOut()
            await sleep(1.0)
            if take == 1 { settings.slate.good = true }
            model.recorder.stopRecording()
            for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
            await sleep(1.5)
        }
        // Record: a take rolling, IN marked.
        model.recorder.startRecording()
        await sleep(1.5); model.recorder.markIn()
        await sleep(1.5)
        await shot("1_record")
        model.recorder.stopRecording()
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        await sleep(2)
        model.library.refresh(); await sleep(1.5)
        for (index, name) in [(1, "2_playback"), (2, "3_edit"), (3, "4_overlay")] {
            tab = index
            await sleep(3)
            if index == 2 {
                // Edit: the takes' IN → OUT pieces on the timeline, cutting between camera A and B.
                for (index, take) in model.library.takes.sorted(by: { $0.number < $1.number }).enumerated() {
                    let role: CameraRole = index % 2 == 0 ? .a : .b
                    guard let file = role == .a ? take.camA : take.camB,
                          let length = try? await AVURLAsset(url: file).load(.duration).seconds, length > 0 else { continue }
                    let marks = take.marks ?? TakeMarks()
                    for span in (marks.isEmpty ? [0...length] : marks.spans(duration: length)) {
                        model.timeline.append(TimelineSegment(take: take.number, camera: role,
                                                              fileA: take.camA?.lastPathComponent, fileB: take.camB?.lastPathComponent,
                                                              inPoint: span.lowerBound, outPoint: min(span.upperBound, length), clipDuration: length,
                                                              label: [take.name, take.slate?.shortLabel].compactMap { $0 }.joined(separator: " · ")))
                    }
                }
                try? "takes \(model.library.takes.count) pieces \(model.timeline.segments.count)"
                    .write(to: out.appendingPathComponent("edit.log"), atomically: true, encoding: .utf8)
                await sleep(2)
            }
            await shot(name)
        }
        exit(0)
    }

    /// Debug only: `-sandboxTestDir <folder>` (an App Store build: APPSTORE + App Sandbox) writes what the sandbox
    /// allows – DeckLink driver, folders, the App Store product – and a picture of the License window.
    @MainActor
    func runSandboxTestIfRequested() async {
        guard let dir = UserDefaults.standard.string(forKey: "sandboxTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        NotificationCenter.default.post(name: License.neededNotification, object: nil)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let fm = FileManager.default
        func writable(_ folder: URL) -> Bool {
            let probe = folder.appendingPathComponent(".dcr-sandbox-probe")
            guard (try? Data("x".utf8).write(to: probe)) != nil else { return false }
            try? fm.removeItem(at: probe)
            return true
        }
        let documents = URL(fileURLWithPath: NSHomeDirectory()).path.contains("/Containers/")
            ? FolderAccess.moviesFolder.deletingLastPathComponent().appendingPathComponent("Documents")
            : fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        var log = ["sandboxed: \(FolderAccess.isSandboxed)",
                   "home: \(NSHomeDirectory())",
                   "movies: \(FolderAccess.moviesFolder.path) writable \(writable(FolderAccess.moviesFolder))",
                   "documents: \(documents.path) writable \(writable(documents))",
                   "projects root: \(projects.rootURL.path) projects \(projects.projects.count)",
                   "decklink driver: \(DLDeviceBrowser.isDriverInstalled) \(DLDeviceBrowser.driverVersion ?? "-")",
                   "license: \(License.shared.state) store \(License.shared.viaAppStore)"]
        #if APPSTORE
        log.append("store product: \(StorePurchase.shared.product.map { "\($0.id) \($0.displayPrice)" } ?? "none")")
        log.append("store message: \(StorePurchase.shared.message ?? "")")
        #endif
        if let window = NSApp.windows.first(where: { $0.title == "License" && $0.isVisible }), let view = window.contentView?.superview,
           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("sandbox_license.png"))
        }
        log.append("done")
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("sandbox.log"), atomically: true, encoding: .utf8)
        exit(0)
    }

    @MainActor
    func runTriggerTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "triggerTestDir"), let name = args.string(forKey: "triggerTestProject") else { return }
        let out = URL(fileURLWithPath: dir)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        let recorder = model.recorder
        let saved = (settings.cameraTrigger, settings.recDetectionA, settings.recDetectionB)
        let detection = CameraRecDetection(rawValue: args.string(forKey: "triggerTestDetection") ?? "") ?? .flag
        settings.recDetectionA = detection
        settings.recDetectionB = detection
        settings.cameraTrigger = .any
        recorder.channelA.setSDILog(out.appendingPathComponent("sdi_log_A.txt"))
        var log: [String] = ["detection: \(detection.rawValue)"]
        func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) {
                if condition() { return true }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return condition()
        }
        let started = await waitFor(20) { recorder.isRecording }
        log.append("auto start: \(started)  message: \(recorder.lastTakeMessage ?? "")")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        saveWindowPicture(to: out.appendingPathComponent("trigger_recording.png"))
        let stopped = await waitFor(20) { !recorder.isRecording }
        log.append("auto stop: \(stopped)")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let take = recorder.nextTake - 1
        if let slate = TakeSlateStore.load(folder: settings.recordFolderURL, take: take) {
            log.append("take \(take): A \(slate.timecodeA?.label ?? "no TC")  B \(slate.timecodeB?.label ?? "no TC")")
        }
        log.append("last take: \(recorder.lastTakeMessage ?? "")  error: \(recorder.errorMessage ?? "")")
        // REC in the app while the camera stands → warning on the picture.
        settings.cameraTrigger = .off
        _ = await waitFor(10) { recorder.channelA.signal.cameraRec == .stopped }
        recorder.startRecording()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        saveWindowPicture(to: out.appendingPathComponent("trigger_mismatch.png"))
        recorder.stopRecording()
        _ = await waitFor(10) { !recorder.isRecording }
        log.append("manual take \(recorder.nextTake - 1): \(recorder.lastTakeMessage ?? "")")
        recorder.channelA.setSDILog(nil)
        settings.cameraTrigger = saved.0
        settings.recDetectionA = saved.1
        settings.recDetectionB = saved.2
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-licenseTestDir <folder> -licenseTestFiles <a.dcrlicense|b.dcrlicense|…>` imports the files one
    /// after another into a licence installed in that folder (not the real one), writes result.txt and quits.
    @MainActor
    func runLicenseImportTestIfRequested() {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "licenseTestDir"), let files = args.string(forKey: "licenseTestFiles") else { return }
        let out = URL(fileURLWithPath: dir)
        let license = License(file: out.appendingPathComponent("installed.dcrlicense"))
        var log: [String] = []
        for path in files.split(separator: "|") {
            let problem = license.install(from: URL(fileURLWithPath: String(path)))
            log.append("\(URL(fileURLWithPath: String(path)).deletingLastPathComponent().lastPathComponent): "
                       + (problem ?? "installed") + " → \(license.state)")
        }
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-liveEditTestProject <name> -liveEditTestDir <folder>` opens the project, switches live edit on,
    /// records a take cut with the keys 2 / 1 (sent as key presses), saves pictures and the Edit sequences; quits.
    @MainActor
    func runLiveEditTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "liveEditTestDir"), let name = args.string(forKey: "liveEditTestProject") else { return }
        let out = URL(fileURLWithPath: dir)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        settings.cameraTrigger = .off
        let recorder = model.recorder
        var log: [String] = []
        func press(_ key: String) {
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: key,
                                               charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "1" ? 18 : 19)
            else { log.append("no window for key \(key)"); return }
            NSApp.postEvent(event, atStart: false)
        }
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        press("2"); await sleep(0.3)
        log.append("key 2 before live edit: liveCut=\(String(describing: recorder.liveCut)) camera=\(recorder.liveCamera)")
        recorder.setLiveEdit(true)
        await sleep(0.3)
        log.append("live edit on: liveCut=\(String(describing: recorder.liveCut))")
        press("1"); await sleep(0.5)
        log.append("after key 1: liveCut=\(String(describing: recorder.liveCut))")
        saveWindowPicture(to: out.appendingPathComponent("live_idle.png"))
        recorder.startRecording()
        log.append("recording: \(recorder.isRecording) error: \(recorder.errorMessage ?? "")")
        await sleep(1.5); press("2"); await sleep(0.5)
        log.append("after key 2: liveCut=\(String(describing: recorder.liveCut))")
        saveWindowPicture(to: out.appendingPathComponent("live_recording_cut2.png"))
        await sleep(1.0); press("1"); await sleep(0.05); press("2")   // quick 1-2: the 2 counts
        await sleep(1.5); press("1")
        await sleep(1.5)
        recorder.stopRecording()
        for _ in 0..<100 where recorder.isRecording { await sleep(0.1) }
        await sleep(2.0)
        log.append("last take: \(recorder.lastTakeMessage ?? "") error: \(recorder.errorMessage ?? "")")
        for sequence in model.timeline.sequences {
            log.append("sequence \(sequence.name) (current: \(sequence.id == model.timeline.currentID))")
            for seg in sequence.segments {
                log.append(String(format: "  %@ %.2f-%.2f of %.2f  %@", seg.camera.rawValue, seg.inPoint, seg.outPoint, seg.clipDuration, seg.file ?? "-"))
            }
        }
        recorder.setLiveEdit(false)
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-playbackLiveEditTestFolder <project folder> -playbackLiveEditTestDir <folder>` adds and opens the
    /// project, plays its first clip with both cameras on Playback and cuts it with 2 / 1 (key presses); saves
    /// pictures and the Edit sequences; quits.
    @MainActor
    func runPlaybackLiveEditTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "playbackLiveEditTestDir"),
              let folder = args.string(forKey: "playbackLiveEditTestFolder") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func finish() -> Never {
            try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func press(_ key: String) {
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: key,
                                               charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "1" ? 18 : 19)
            else { log.append("no window for key \(key)"); return }
            NSApp.postEvent(event, atStart: false)
        }
        await sleep(2)
        guard let entry = try? projects.addExisting(folder: URL(fileURLWithPath: folder)) else { log.append("cannot add project"); finish() }
        model.open(entry)
        await sleep(2)
        tab = 1
        await sleep(1.5)
        guard let take = model.library.takes.first(where: { $0.camA != nil && $0.camB != nil }) else { log.append("no clip with A and B"); finish() }
        let player = model.player
        player.load(take)
        player.loopClip = false
        player.loopInOut = false
        await sleep(1.5)
        log.append("clip \(take.name) duration \(String(format: "%.2f", player.duration)) available \(player.liveEditAvailable)")
        press("1"); await sleep(0.3)
        log.append("key 1 before live edit: liveCut=\(String(describing: player.liveCut))")
        player.setLiveEdit(true)
        press("2"); await sleep(0.3)
        log.append("live edit on, key 2 before play: liveCut=\(String(describing: player.liveCut))")
        // Pass 1: from 0.5 s, cut to 1 and back to 2, pause.
        player.seek(seconds: 0.5); await sleep(0.5)
        player.play(); await sleep(1.5)
        press("1"); await sleep(0.4)
        saveWindowPicture(to: out.appendingPathComponent("playback_cut1.png"))
        await sleep(1.1)
        press("2"); await sleep(1.0)
        player.pause(); await sleep(1.0)
        log.append("pass 1 paused at \(String(format: "%.2f", player.currentTime)); sequences \(model.timeline.sequences.count)")
        // Pass 2: played without a cut – no sequence.
        player.play(); await sleep(1.0); player.pause(); await sleep(1.0)
        log.append("pass 2 (no cut); sequences \(model.timeline.sequences.count)")
        // Pass 3: from 4.5 s to the end with one cut.
        player.seek(seconds: 4.5); await sleep(0.5)
        player.play(); await sleep(0.8)
        press("1")
        for _ in 0..<80 where player.isPlaying { await sleep(0.1) }
        await sleep(1.5)
        log.append("pass 3 ended at \(String(format: "%.2f", player.currentTime)); playing \(player.isPlaying)")
        for sequence in model.timeline.sequences {
            log.append("sequence \(sequence.name)")
            for seg in sequence.segments {
                log.append(String(format: "  %@ %.2f-%.2f of %.2f", seg.camera.rawValue, seg.inPoint, seg.outPoint, seg.clipDuration))
            }
        }
        player.setLiveEdit(false)
        log.append("live edit off: liveCut=\(String(describing: player.liveCut))")
        finish()
    }

    /// Debug only: `-editSpaceTestProject <name> -editSpaceTestDir <folder>` opens the project on Edit, gives the
    /// keyboard focus to a list and presses space (play) and space again (pause); writes result.txt; quits.
    @MainActor
    func runEditSpaceTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "editSpaceTestDir"), let name = args.string(forKey: "editSpaceTestProject") else { return }
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        await sleep(2)
        tab = 2
        await sleep(2)
        let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
        func tables(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables)
        }
        if let window, let table = window.contentView.flatMap(tables)?.first {
            log.append("focus to list: \(window.makeFirstResponder(table))")
        } else { log.append("no list found") }
        func space() {
            guard let window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        log.append("pieces \(editPlayer.pieces.count), playing \(editPlayer.isPlaying)")
        space(); await sleep(1.0)
        log.append("after space: playing \(editPlayer.isPlaying)")
        space(); await sleep(0.5)
        log.append("after second space: playing \(editPlayer.isPlaying)")
        try? log.joined(separator: "\n").write(to: URL(fileURLWithPath: dir).appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-shortcutsTestDir <folder>` creates a project there with simulated inputs and presses the plain
    /// keys (R, I, O, P, E, ⌘1 … ⌘4) – logs the tab, recording and IN / OUT after each; writes result.txt; quits.
    @MainActor
    func runShortcutsTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "shortcutsTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        guard let entry = try? projects.create(name: "Keys", director: "", dop: "", notes: "", location: out) else { exit(2) }
        model.open(entry)
        await sleep(3)
        let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
        func press(_ key: String, _ flags: NSEvent.ModifierFlags = []) async {
            let codes = ["s": 1, "r": 15, "i": 34, "o": 31, "p": 35, "e": 14, "1": 18, "2": 19, "3": 20, "4": 21]
            guard let window, let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                keyCode: UInt16(codes[key] ?? 0)) else { return }
            NSApp.postEvent(event, atStart: false)
            await sleep(1.2)
            let r = model.recorder
            log.append("\(flags.contains(.command) ? "⌘" : "")\(key.uppercased()) → tab \(tab), recording \(r.isRecording), marks \(String(describing: r.marks.spans(duration: r.elapsed)))")
        }
        tab = 0; await sleep(1)
        log.append("start: tab \(tab), recording \(model.recorder.isRecording)")
        await press("i")          // not recording: nothing
        await press("r")          // REC
        await press("i")
        await press("o")
        await press("r")          // STOP
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        log.append("after stop: recording \(model.recorder.isRecording)")
        await press("s")          // rehearsal
        await press("r")          // ignored during a rehearsal
        log.append("rehearsal \(model.recorder.isRehearsal)")
        await press("s")          // stop rehearsal
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        log.append("after rehearsal: recording \(model.recorder.isRecording)")
        await press("r"); await press("s")   // S ignored during a real take
        log.append("take running, rehearsal \(model.recorder.isRehearsal)")
        await press("r")
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        await press("p")
        await press("o")          // Playback: Set OUT, stays on Playback
        await press("e")
        await press("r")          // from Edit: back to Record, no recording
        await press("4", .command)
        await press("2", .command)
        await press("3", .command)
        await press("1", .command)
        // Clip report of the take (camera timecode on IN / OUT and per camera).
        model.library.refresh(); await sleep(1.5)
        for take in model.library.takes {
            log.append("take \(take.number): TC A \(take.slate?.timecodeA?.label ?? "-"), TC B \(take.slate?.timecodeB?.label ?? "-")")
        }
        for portrait in [false, true] {
            let options = ReportOptions(portrait: portrait, cameraNames: settings.cameraNames)
            let clips = await PDFReport.prepare(takes: model.library.takes, options: options)
            try? PDFReport.write(clips: clips, production: "Keys", options: options,
                                 to: out.appendingPathComponent(portrait ? "report_portrait.pdf" : "report.pdf"))
        }
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-focusTestDir <folder>` records a short take (simulated inputs), then checks the plain keys after a
    /// text field had the keyboard focus (return, esc, click outside, ⌘2), space on Playback with the clip list
    /// focused and the number keys as a Slovak keyboard sends them; writes result.txt; quits.
    @MainActor
    func runFocusTestIfRequested() async {
        guard let dir = UserDefaults.standard.string(forKey: "focusTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        guard let entry = try? projects.create(name: "Focus", director: "", dop: "", notes: "", location: out) else { exit(2) }
        model.open(entry)
        await sleep(3)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "Focus" }) else { exit(3) }
        func activate() async {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            await sleep(0.5)
        }
        func focus() -> String { window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil" }
        func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: false)
            await sleep(0.6)
        }
        func click(_ point: NSPoint) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                NSApp.postEvent(event, atStart: false)
            }
            await sleep(0.6)
        }
        func views<V: NSView>(_ type: V.Type, _ view: NSView?) -> [V] {
            guard let view, !view.isHiddenOrHasHiddenAncestor else { return [] }
            return ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { views(type, $0) }
        }
        func focusField() async {
            let field = views(NSTextField.self, window.contentView).first { $0.isEditable && $0.isEnabled }
            let ok = field.map { window.makeFirstResponder($0) } ?? false
            await sleep(0.4)
            log.append("  field focused \(ok), focus \(focus())")
        }
        func check(_ name: String, _ ok: Bool) { log.append("\(ok ? "OK   " : "FAIL ") \(name) (tab \(tab), focus \(focus()))") }

        await activate()
        log.append("key window \(NSApp.keyWindow === window), focus after opening the project: \(focus())")
        await press("r", 15); check("R starts REC", model.recorder.isRecording)
        await sleep(2)
        await press("r", 15)
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        model.library.refresh(); await sleep(1.5)
        for index in [1, 2, 3, 0] { tab = index; await sleep(1); log.append("focus on tab \(index): \(focus())") }

        await focusField(); await press("p", 35); check("P in a field is typed, not a shortcut", tab == 0)
        await press("\r", 36); await press("p", 35); check("return leaves the field, P → Playback", tab == 1)
        tab = 0; await sleep(0.8)
        await focusField(); await press("\u{1b}", 53); await press("e", 14); check("esc leaves the field, E → Edit", tab == 2)
        tab = 0; await sleep(0.8)
        await focusField()
        await click(NSPoint(x: window.frame.width * 0.25, y: window.contentLayoutRect.height * 0.75))
        await press("p", 35); check("click on the picture leaves the field, P → Playback", tab == 1)
        tab = 0; await sleep(0.8)
        await focusField(); await press("2", 19, .command); await press("e", 14); check("⌘2 from a field, then E → Edit", tab == 2)

        tab = 0; await sleep(0.5)
        UserDefaults.standard.set(true, forKey: "snapshotShowClips")
        tab = 1; await sleep(1.5)
        if model.player.take == nil, let take = model.library.takes.first { model.player.load(take); await sleep(1.5) }
        let list = views(NSTableView.self, window.contentView).first
        log.append("  text fields \(views(NSTextField.self, window.contentView).filter(\.isEditable).count), all \(NSApp.windows.map { views(NSTextField.self, $0.contentView).count })")
        log.append("  clips \(model.library.takes.count), list focused \(list.map { window.makeFirstResponder($0) } ?? false)")
        await press(" ", 49); check("space plays with the list focused", model.player.isPlaying)
        await press(" ", 49); check("space pauses", !model.player.isPlaying)
        await focusField()
        await press(" ", 49); check("space in the search field is typed", !model.player.isPlaying)
        await click(NSPoint(x: window.frame.width * 0.6, y: window.contentLayoutRect.height * 0.75))
        await press(" ", 49); check("space plays after a click outside the search field", model.player.isPlaying)
        if model.player.isPlaying { await press(" ", 49) }
        await focusField()
        await click(NSPoint(x: 12, y: 12))
        log.append("focus after a click in the corner: \(focus())")

        window.makeFirstResponder(nil)
        for (key, code, index) in [("+", 18, 0), ("ľ", 19, 1), ("š", 20, 2), ("č", 21, 3)] as [(String, UInt16, Int)] {
            await press(key, code, .command); check("Slovak ⌘\(index + 1)", tab == index)
        }
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-layoutTestDir <folder>` shows Record (simulated inputs) in many window sizes, with and without the
    /// camera settings, and logs how busy the main thread is and how often the picture width changes (a layout that
    /// flips between two sizes never settles); writes result.txt; quits.
    @MainActor
    func runLayoutTestIfRequested() async {
        guard let dir = UserDefaults.standard.string(forKey: "layoutTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        guard let entry = try? projects.create(name: "Layout", director: "", dop: "", notes: "", location: out) else { exit(2) }
        model.open(entry)
        await sleep(3)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "Layout" }) else { exit(3) }
        // -layoutTestSizes 1920x1080,1700x1000: only pictures of these sizes, without / with the camera settings.
        if let sizes = UserDefaults.standard.string(forKey: "layoutTestSizes") {
            for setup in [false, true] {
                settings.showCameraSetup = setup
                for text in sizes.split(separator: ",") {
                    let n = text.split(separator: "x").compactMap { Double($0) }
                    guard n.count == 2 else { continue }
                    window.setFrame(NSRect(x: 0, y: 0, width: n[0], height: n[1]), display: true)
                    await sleep(1)
                    let changes = CameraPanel.widthChanges
                    await sleep(0.5)
                    log.append(String(format: "setup %@ %@: window %.0f x %.0f, picture %.0f of %.0f, width changes %d", setup ? "on " : "off", "\(text)",
                                      window.frame.width, window.frame.height, CameraPanel.lastWidths.last ?? 0,
                                      (window.frame.width - RecordView.pictureGap) / 2, CameraPanel.widthChanges - changes))
                    if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("size\(text)\(setup ? "setup" : "").png"))
                    }
                }
            }
            try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        func cpu() -> Double {
            var info = thread_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    thread_info(pthread_mach_thread_np(pthread_self()), thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
                }
            }
            return Double(info.user_time.seconds + info.system_time.seconds)
                + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
        }
        var bad = 0
        for setup in [true, false] {
            settings.showCameraSetup = setup
            var sizes = [NSSize(width: 1487, height: 1340)]
            if UserDefaults.standard.bool(forKey: "layoutTestShort") { continue }   // only the pictures
            for w in [1100, 1300, 1487, 1700, 2000, 2400, 2560] { for h in [732, 820, 900, 1000, 1080, 1140, 1240, 1340] { sizes.append(NSSize(width: w, height: h)) } }
            for size in sizes {
                window.setFrame(NSRect(origin: NSPoint(x: 20, y: 20), size: size), display: true)
                await sleep(0.35)
                let changes = CameraPanel.widthChanges, busy = cpu(), start = Date()
                await sleep(0.4)
                let load = (cpu() - busy) / Date().timeIntervalSince(start) * 100
                let took = Date().timeIntervalSince(start)
                let flips = CameraPanel.widthChanges - changes
                if load > 50 || flips > 4 { bad += 1 }
                do {
                    log.append(String(format: "setup %@  window %.0f x %.0f (asked %.0f x %.0f): main thread %.0f %% (0.4 s took %.1f), width changes %d, last widths %@",
                                      setup ? "on " : "off", window.frame.width, window.frame.height, size.width, size.height, load, took, flips,
                                      CameraPanel.lastWidths.map { String(format: "%.1f", $0) }.joined(separator: " ")))
                    let full = (window.frame.width - RecordView.pictureGap) / 2
                    log.append(String(format: "PIC %@ %.0fx%.0f picture %.0f of %.0f = %.0f %%", setup ? "on " : "off", window.frame.width, window.frame.height,
                                      CameraPanel.lastWidths.last ?? 0, full, (CameraPanel.lastWidths.last ?? 0) / full * 100))
                    try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
                }
            }
            log.append("setup \(setup ? "on" : "off"): \(sizes.count) sizes")
        }
        log.append("bad sizes \(bad)")
        // Longer: the same windows with the camera settings on, idle and while recording.
        settings.showCameraSetup = true
        for (index, size) in [NSSize(width: 1487, height: 1340), NSSize(width: 2400, height: 1340), NSSize(width: 1487, height: 900), NSSize(width: 1100, height: 1000), NSSize(width: 1100, height: 720), NSSize(width: 1800, height: 1000)].enumerated() {
            window.setFrame(NSRect(origin: NSPoint(x: 20, y: 20), size: size), display: true)
            for recording in [false, true] {
                if recording { model.recorder.toggleRecording() }
                await sleep(1.5)
                let busy = cpu(), start = Date()
                var longest = 0.0
                for _ in 0..<250 { let t = Date(); await sleep(0.02); longest = max(longest, Date().timeIntervalSince(t) - 0.02) }
                log.append(String(format: "%.0f x %.0f %@: main thread %.0f %%, longest block %.0f ms", size.width, size.height,
                                  recording ? "recording" : "idle", (cpu() - busy) / Date().timeIntervalSince(start) * 100, longest * 1000))
            }
            model.recorder.toggleRecording()
            for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
            if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("window\(index).png"))
            }
        }
        // Everything that makes the rows longer: live edit, monitor sound, episodes; then one camera.
        settings.monitorEnabled = true
        settings.episodes = true
        model.recorder.setLiveEdit(true)
        for one in [false, true] {
            if one { model.recorder.setLiveEdit(false); settings.cameraBOn = false }
            for size in [NSSize(width: 1100, height: 720), NSSize(width: 1100, height: 1000), NSSize(width: 1300, height: 1100), NSSize(width: 1487, height: 900), NSSize(width: 1700, height: 1300)] {
                window.setFrame(NSRect(origin: NSPoint(x: 20, y: 20), size: size), display: true)
                await sleep(0.8)
                if !one { model.recorder.toggleRecording(); await sleep(1.2) }
                if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("window\(one ? "One" : "All")\(Int(size.width))x\(Int(size.height)).png"))
                }
                if !one { model.recorder.toggleRecording(); for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) } }
            }
        }
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-editLayoutTestDir <folder>` records two takes with simulated inputs, saves pictures of Edit in
    /// several window sizes – empty timeline, pieces, a selected piece, with and without the lists; quits.
    @MainActor
    func runEditLayoutTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "editLayoutTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        settings.slate.scene = "12A"; settings.slate.shot = "3"
        guard let entry = try? projects.create(name: "EditLayout", director: "", dop: "", notes: "", location: out) else { exit(2) }
        model.open(entry)
        await sleep(3)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "EditLayout" }), let view = window.contentView else { exit(3) }
        for _ in 0..<2 {
            model.recorder.toggleRecording(); await sleep(3)
            model.recorder.toggleRecording()
            for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
            await sleep(1)
        }
        tab = 2
        for filled in [false, true] {
            if filled {
                for take in model.library.takes.sorted(by: { $0.number < $1.number }) {
                    for role in CameraRole.allCases {
                        model.timeline.append(TimelineSegment(take: take.number, camera: role, fileA: take.camA?.lastPathComponent,
                                                              fileB: take.camB?.lastPathComponent, inPoint: 0.2, outPoint: 2.2, clipDuration: 3,
                                                              label: [take.name, take.slate?.shortLabel].compactMap { $0 }.joined(separator: " · ")))
                    }
                }
            }
            for lists in [false, true] {
                args.set(lists, forKey: "editShowClips"); args.set(lists, forKey: "editShowSequences")
                for size in [NSSize(width: 1920, height: 1080), NSSize(width: 1487, height: 900), NSSize(width: 1100, height: 752)] {
                    window.setFrame(NSRect(origin: .zero, size: size), display: true)
                    await sleep(1.5)
                    for clicked in filled ? [false, true] : [false] {
                        NotificationCenter.default.post(name: EditView.testSelect, object: clicked ? window : nil)
                        await sleep(0.7)
                        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                        view.cacheDisplay(in: view.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(
                            "size\(Int(size.width))\(filled ? clicked ? "-clicked" : "-pieces" : "-empty")\(lists ? "-lists" : "").png"))
                    }
                }
            }
        }
        exit(0)
    }

    /// Debug only: `-editRollTestDir <folder>` records a take with simulated inputs and drags the edges of three pieces
    /// with and without ⇧ (mouse events sent to the window); writes result.txt; quits.
    @MainActor
    func runEditRollTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "editRollTestDir") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        settings.deviceA = AppSettings.simulatedDeviceID
        settings.deviceB = AppSettings.simulatedDeviceID
        settings.cameraTrigger = .off
        guard let entry = try? projects.create(name: "EditRoll", director: "", dop: "", notes: "", location: out) else { exit(2) }
        model.open(entry)
        await sleep(3)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title == "EditRoll" }), let view = window.contentView else { exit(3) }
        model.recorder.toggleRecording(); await sleep(5)
        model.recorder.toggleRecording()
        for _ in 0..<100 where model.recorder.isRecording { await sleep(0.1) }
        await sleep(1)
        args.set(false, forKey: "editShowClips"); args.set(false, forKey: "editShowSequences")
        tab = 2
        window.setFrame(NSRect(x: 0, y: 0, width: 1920, height: 1080), display: true)
        model.library.setFolder(settings.playbackFolderURL)
        for _ in 0..<100 where model.library.takes.isEmpty { await sleep(0.1) }
        guard let take = model.library.takes.first else { exit(4) }
        let t = model.timeline
        for role in [CameraRole.a, .b, .a] {
            t.append(TimelineSegment(take: take.number, camera: role, fileA: take.camA?.lastPathComponent, fileB: take.camB?.lastPathComponent,
                                     inPoint: 1, outPoint: 3, clipDuration: 4, label: take.name))
        }
        await sleep(2)
        func state() -> String {
            t.segments.map { String(format: "%.2f-%.2f", $0.inPoint, $0.outPoint) }.joined(separator: " | ") + String(format: "  total %.4f", t.totalDuration)
        }
        func check(_ name: String, _ expected: [(Double, Double)]) {
            let ok = expected.count == t.segments.count && zip(expected, t.segments).allSatisfy { abs($0.0.0 - $0.1.inPoint) < 0.045 && abs($0.0.1 - $0.1.outPoint) < 0.045 }
            log.append("\(ok ? "OK  " : "FAIL") \(name): \(state())")
            try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        }
        /// Drags from just left (-4) / right (+4) of the start of piece `cut` by `seconds`.
        func drag(cut: Int, side: CGFloat, seconds: Double, shift: Bool, picture: String? = nil) async {
            let pps = CGFloat(Double(view.bounds.width - 32 - 24) / max(1, t.totalDuration))
            let edges = t.starts + [t.totalDuration]
            guard edges.indices.contains(cut) else { log.append("FAIL no cut \(cut)"); return }
            let from = NSPoint(x: 16 + CGFloat(edges[cut]) * pps + side, y: 130)
            func send(_ type: NSEvent.EventType, _ dx: CGFloat) async {
                guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: from.x + dx, y: from.y), modifierFlags: shift ? .shift : [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                NSApp.postEvent(e, atStart: false)
                await sleep(0.06)
            }
            // A window in the background does not get the first click: another app may have come to the front.
            for _ in 0..<50 where !(NSApp.isActive && window.isKeyWindow) {
                NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); await sleep(0.1)
            }
            await send(.leftMouseDown, 0)
            for i in 1...10 { await send(.leftMouseDragged, CGFloat(seconds) * pps * CGFloat(i) / 10) }
            if let picture, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(picture))
            }
            await send(.leftMouseUp, CGFloat(seconds) * pps)
            await sleep(0.6)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await sleep(0.5)
        check("start", [(1, 3), (1, 3), (1, 3)])
        await drag(cut: 1, side: -4, seconds: 0.5, shift: true, picture: "size-roll.png")
        check("shift, left side of cut 1, +0.5 s", [(1, 3.5), (1.5, 3), (1, 3)])
        await drag(cut: 1, side: 4, seconds: -1, shift: true)
        check("shift, right side of cut 1, -1 s", [(1, 2.5), (0.5, 3), (1, 3)])
        await drag(cut: 2, side: -4, seconds: 3, shift: true)
        check("shift, cut 2, +3 s: stops at the end of the clip", [(1, 2.5), (0.5, 4), (2, 3)])
        await drag(cut: 2, side: 4, seconds: -5, shift: true)
        check("shift, cut 2, -5 s: stops at the start of the right clip", [(1, 2.5), (0.5, 2), (0, 3)])
        for _ in 0..<4 { t.undo() }
        check("4 x undo", [(1, 3), (1, 3), (1, 3)])
        await drag(cut: 0, side: 4, seconds: 0.5, shift: true)
        check("shift, start of the edit: nothing", [(1, 3), (1, 3), (1, 3)])
        await drag(cut: 3, side: -4, seconds: -0.5, shift: true)
        check("shift, end of the edit: nothing", [(1, 3), (1, 3), (1, 3)])
        await drag(cut: 1, side: -4, seconds: -0.5, shift: false)
        check("no shift, OUT of piece 1, -0.5 s", [(1, 2.5), (1, 3), (1, 3)])
        await drag(cut: 1, side: 4, seconds: 0.5, shift: false)
        check("no shift, IN of piece 2, +0.5 s", [(1, 2.5), (1.5, 3), (1, 3)])
        await sleep(1)
        log.append(String(format: "movie %.3f s, timeline %.3f s", editPlayer.duration, t.totalDuration))
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-marksTestFolder <project folder> -marksTestDir <folder>` records a take with IN/OUT (simulated
    /// inputs) and saves the Record window while recording, then plays the take on Playback and saves that window;
    /// counts the sound that would go to the monitor (live and from the clip); writes result.txt; quits.
    @MainActor
    func runMarksAudioTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "marksTestDir"), let folder = args.string(forKey: "marksTestFolder") else { return }
        let out = URL(fileURLWithPath: dir)
        var log: [String] = []
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        await sleep(2)
        guard let entry = try? projects.addExisting(folder: URL(fileURLWithPath: folder)) else { exit(2) }
        model.open(entry)
        await sleep(2.5)
        settings.monitorEnabled = true
        settings.cameraTrigger = .off
        // Count the sound the monitor would get (no output device here).
        let counts = OSAllocatedUnfairLock(initialState: (live: 0, playback: 0, channels: 0))
        let liveA = model.recorder.channelA.onAudio
        model.recorder.channelA.onAudio = { audio in
            counts.withLock { $0.live += audio.sampleFrames }
            liveA?(audio)
        }
        let clipAudio = model.player.onMonitorAudio
        model.player.onMonitorAudio = { data, frames, channels in
            counts.withLock { $0.playback += frames; $0.channels = channels }
            clipAudio?(data, frames, channels)
        }
        let recorder = model.recorder
        recorder.startRecording()
        await sleep(1.0); recorder.markIn()
        await sleep(1.5); recorder.markOut()
        await sleep(1.0); recorder.markIn()
        await sleep(1.0)
        log.append(String(format: "recording %.2f s, marks %@", recorder.elapsed, String(describing: recorder.marks.spans(duration: recorder.elapsed))))
        saveWindowPicture(to: out.appendingPathComponent("record_marks.png"))
        await sleep(1.0)
        recorder.stopRecording()
        for _ in 0..<100 where recorder.isRecording { await sleep(0.1) }
        await sleep(2.5)
        log.append("live SDI sound frames while recording: \(counts.withLock { $0.live })")
        tab = 1
        await sleep(2)
        model.library.refresh()
        await sleep(1)
        guard let take = model.library.takes.max(by: { $0.number < $1.number }) else { log.append("no take"); exit(3) }
        model.player.load(take)
        await sleep(1.5)
        log.append("take \(take.name): duration \(String(format: "%.2f", model.player.duration)), marks \(String(describing: model.player.marks.spans(duration: model.player.duration)))")
        model.player.seek(seconds: 0.5); await sleep(0.5)
        model.player.play(); await sleep(2.0)
        saveWindowPicture(to: out.appendingPathComponent("playback_marks.png"))
        model.player.pause(); await sleep(0.5)
        let c = counts.withLock { $0 }
        log.append("clip sound frames to the monitor in 2 s: \(c.playback) (\(c.channels) ch)")
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Debug only: `-diskTestProject <name> -diskTestDir <folder>` opens the project, starts recording, writes
    /// `recording` into the folder and waits for the project's disk to be detached (from outside); then saves
    /// disk_alert.png and result.txt and quits.
    @MainActor
    func runDiskTestIfRequested() async {
        let args = UserDefaults.standard
        guard let dir = args.string(forKey: "diskTestDir"), let name = args.string(forKey: "diskTestProject") else { return }
        let out = URL(fileURLWithPath: dir)
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        guard let entry = projects.projects.first(where: { $0.project.name == name }) else { exit(2) }
        model.open(entry)
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        if args.bool(forKey: "diskTestRehearsal") {   // -diskTestRehearsal YES: a rehearsal instead of REC
            model.recorder.startRehearsal()
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            saveWindowPicture(to: out.appendingPathComponent("rehearsal_record.png"))
        } else {
            model.recorder.startRecording()
        }
        try? "\(model.recorder.isRecording) \(model.recorder.errorMessage ?? "")".write(to: out.appendingPathComponent("recording"), atomically: true, encoding: .utf8)
        if args.integer(forKey: "debugWriteDelay") > 0 {   // slow disk: no detach, pictures during and after the take
            if args.bool(forKey: "diskTestMarks") {
                // -diskTestMarks YES: two IN / OUT ranges during the take (IN 1 s, OUT 2 s, IN 3 s, OUT 4 s).
                for (delay, isIn) in [(1.0, true), (1.0, false), (1.0, true), (1.0, false)] {
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
                    if isIn { model.recorder.markIn() } else { model.recorder.markOut() }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            } else {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
            saveWindowPicture(to: out.appendingPathComponent("slow_write.png"))
            let during = model.recorder.writeWarning ?? "none"
            model.recorder.stopRecording()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            saveWindowPicture(to: out.appendingPathComponent("slow_after.png"))
            let stats = [model.recorder.channelA.stats, model.recorder.channelB.stats]
                .map { "written \($0.framesWritten) dropped(write) \($0.writerDropped)" }
            try? ([ "during: \(during)", "after: \(model.recorder.writeWarning ?? "none")",
                    "lastTake: \(model.recorder.lastTakeMessage ?? "")"] + stats)
                .joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        for _ in 0..<600 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if let alert = model.recorder.diskAlert, !alert.details.isEmpty, !model.recorder.isRecording { break }
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        saveWindowPicture(to: out.appendingPathComponent("disk_alert.png"))
        let alert = model.recorder.diskAlert
        let result = ["alert: \(alert.map { "\($0.volumeName) take \($0.take) after \($0.stoppedAfter)" } ?? "none")",
                      "state: \(model.recorder.state)", "lastTake: \(model.recorder.lastTakeMessage ?? "")",
                      "error: \(model.recorder.errorMessage ?? "")", "slate take now: \(settings.slate.take)"]
            + (alert?.details ?? [])
        try? result.joined(separator: "\n").write(to: out.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    @MainActor
    private func saveWindowPicture(to url: URL) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView else { return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif

/// What goes to the Blackmagic monitor (Project settings → Monitor output turns it on).
/// Its own view so the output state ("Sending 1080p25", "not connected" …) stays current.
private struct MonitorMenu: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var monitor: MonitorOutput

    var body: some View {
        let names = settings.cameraNames
        let title: String
        switch settings.monitorSource {
        case .a: title = "Monitor \(names.a)"
        case .b: title = "Monitor \(names.b)"
        case .both: title = "Monitor \(names.a)|\(names.b)"
        case .stackedRight, .stackedLeft: title = "Monitor \(names.a)/\(names.b)"
        }
        return Menu {
            Choices(settings: settings, monitor: monitor)
        } label: {
            Label(title, systemImage: monitor.failed ? "exclamationmark.triangle" : "display")
                .labelStyle(.titleAndIcon)
        }
        .help("What goes to the Blackmagic monitor – \(monitor.status)")
    }

    /// The menu's items: what is shown, then the output state.
    struct Choices: View {
        @ObservedObject var settings: AppSettings
        @ObservedObject var monitor: MonitorOutput

        var body: some View {
            let names = settings.cameraNames
            Picker("Show on the monitor", selection: $settings.monitorSource) {
                Text("Camera \(names.a)").tag(MonitorSource.a)
                if settings.twoCameras {
                    Text("Camera \(names.b)").tag(MonitorSource.b)
                    Text("Both side by side (\(names.a) | \(names.b))").tag(MonitorSource.both)
                    Text("Both stacked – monitor turned right (\(names.a) above \(names.b))").tag(MonitorSource.stackedRight)
                    Text("Both stacked – monitor turned left (\(names.a) above \(names.b))").tag(MonitorSource.stackedLeft)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Playback: keep the live cameras on the monitor", isOn: $settings.monitorPlaybackLive)
            Toggle("Live sound in the output", isOn: $settings.monitorAudioLive)
            Toggle("Clip sound in the output (Playback)", isOn: $settings.monitorAudioPlayback)
            Divider()
            Text(monitor.status)
        }
    }
}

/// The project name is shown centered in the toolbar; hide the default title on the left (macOS 15+).
private struct HiddenToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}

/// Help menu → DualCamRecorder Help (⌘?).
private struct LicenseMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("License…") { openWindow(id: "license") }
    }
}

private struct HelpMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Benjoni Video Assist Help") { openWindow(id: "help") }
            .keyboardShortcut("?", modifiers: [.command])
    }
}

// MARK: - macOS 13 (Ventura) compatibility

extension View {
    /// onChange with the old and the new value – the macOS 14 form, and on macOS 13 the older one
    /// (the value captured when the body was built is the old value).
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V, _ action: @escaping (V, V) -> Void) -> some View {
        if #available(macOS 14.0, *) {
            onChange(of: value, action)
        } else {
            onChange(of: value) { [value] new in action(value, new) }
        }
    }
}

extension AVSampleBufferDisplayLayer {
    /// Shows a frame (sampleBufferRenderer is macOS 14; macOS 13 enqueues on the layer itself).
    func show(_ sample: CMSampleBuffer) {
        if #available(macOS 14.0, *) {
            let renderer = sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sample)
        } else {
            if status == .failed { flush() }
            enqueue(sample)
        }
    }

    func clearPicture() {
        if #available(macOS 14.0, *) {
            sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        } else {
            flushAndRemoveImage()
        }
    }
}
