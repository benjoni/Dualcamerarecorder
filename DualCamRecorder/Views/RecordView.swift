//
//  RecordView.swift
//  DualCamRecorder
//

import SwiftUI
import AppKit

/// How much room the controls on Record take. The pictures come first: they get the full width of the window whenever
/// its height allows it, and the controls take the largest size that fits under them.
enum RecordDensity {
    case large, small, mini

    static func fitting(_ size: CGSize, cameras: Int) -> RecordDensity {
        let panel = (size.width - RecordView.pictureGap) / CGFloat(cameras)
        let picture = panel * 9 / 16
        let titles: CGFloat = panel < 830 ? 34 : 0   // the title row breaks in two
        let room = size.height - picture - titles
        return room >= 672 ? .large : room >= 510 ? .small : .mini
    }

    /// Size of the two-row slate (1 = smallest): it grows into the room that stays free under it, so the pictures and
    /// the row with REC keep their place. In steps, so resizing the window does not lay it out again for every point.
    static func slateScale(_ size: CGSize, cameras: Int) -> CGFloat {
        guard fitting(size, cameras: cameras) == .mini else { return 1 }
        let panel = (size.width - RecordView.pictureGap) / CGFloat(cameras)
        // 285: everything else under the pictures, with an error line and some air; 81: the slate at 1.
        let free = size.height - panel * 9 / 16 - (panel < 830 ? 34 : 0) - 285
        return min(1.8, max(1, (free / 81 * 20).rounded(.down) / 20))
    }
}

struct RecordView: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var settings: AppSettings
    @ObservedObject var backup: BackupManager
    /// Only the two camera pictures, nothing else (toggled with ⌘F).
    var screensOnly = false
    /// Size of everything that is not a picture: the largest one that still leaves the pictures their full width.
    @State private var density = RecordDensity.small
    @State private var slateScale: CGFloat = 1
    private var compact: Bool { density != .large }
    private var mini: Bool { density == .mini }
    /// Width for the buttons and the timer.
    @State private var barWidth: CGFloat = 0

    /// Live edit's 1 / 2 buttons and the monitor sound make the row of buttons longer.
    private var barExtras: CGFloat { (controller.liveEdit ? 124 : 0) + (settings.monitorEnabled ? 218 : 0) }
    /// Buttons and timer do not fit in one row: leave out IN / OUT and the timeline next to the timer.
    private var shortBar: Bool { compact && barWidth > 0 && (mini ? 1026 : 964) + barExtras > barWidth }
    /// Still too long (narrowest window with everything on): a little smaller, never over the edge.
    private var barScale: CGFloat {
        guard barWidth > 0 else { return 1 }
        return min(1, barWidth / ((shortBar ? 812 : mini ? 1026 : compact ? 964 : 776) + barExtras))
    }

    var body: some View {
        if screensOnly {
            screensOnlyBody
        } else {
            normalBody
        }
    }

    /// Both pictures filling the window; shortcuts (R, I, O) keep working.
    private var screensOnlyBody: some View {
        // Pictures as large as possible: up to the window edges and right next to each other
        // (when the height limits them, A sits on the right of its half and B on the left).
        let both = settings.isCameraOn(.a) && settings.isCameraOn(.b)
        return HStack(spacing: Self.pictureGap) {
            if settings.isCameraOn(.a) {
                VStack(alignment: both ? .trailing : .center, spacing: 4) {
                    CameraScreen(channel: controller.channelA, showWaveform: settings.showWaveform, mask: settings.maskA,
                                 rehearsal: controller.isRehearsal, liveCut: controller.liveCut == .a ? "1" : nil)
                    CameraInfoBar(settings: settings, role: .a, editable: false)
                }
                .frame(maxWidth: .infinity, alignment: both ? .trailing : .center)
            }
            if settings.isCameraOn(.b) {
                VStack(alignment: both ? .leading : .center, spacing: 4) {
                    CameraScreen(channel: controller.channelB, showWaveform: settings.showWaveform, mask: settings.maskB,
                                 rehearsal: controller.isRehearsal, liveCut: controller.liveCut == .b ? "2" : nil)
                    CameraInfoBar(settings: settings, role: .b, editable: false)
                }
                .frame(maxWidth: .infinity, alignment: both ? .leading : .center)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                FrameRateMismatchBanner(a: controller.channelA, b: controller.channelB, settings: settings)
                WriteWarningBanner(recorder: controller)
            }
        }
        .background(Color.black)
        .background {
            ZStack {
                ShortcutButton(key: "r", modifiers: [.command]) { controller.toggleRecording() }
                ShortcutButton(key: "i", modifiers: [.command]) { controller.markIn() }
                ShortcutButton(key: "o", modifiers: [.command]) { controller.markOut() }
                ShortcutButton(key: "1", modifiers: [.option]) { controller.toggleCamera(.a) }
                ShortcutButton(key: "2", modifiers: [.option]) { controller.toggleCamera(.b) }
            }
        }
    }

    private var normalBody: some View {
        VStack(spacing: mini ? 7 : 12) {
            // The pictures go up to the window edges and right next to each other.
            HStack(alignment: .top, spacing: Self.pictureGap) {
                if settings.isCameraOn(.a) {
                    CameraPanel(controller: controller, channel: controller.channelA, settings: settings, showWaveform: settings.showWaveform, compact: compact)
                }
                if settings.isCameraOn(.b) {
                    CameraPanel(controller: controller, channel: controller.channelB, settings: settings, showWaveform: settings.showWaveform, compact: compact)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: settings.cameraAOn)
            .animation(.easeInOut(duration: 0.2), value: settings.cameraBOn)
            .padding(.horizontal, -(compact ? 10 : 16))   // cancels the window padding for the pictures
            .background {
                ZStack {
                    ShortcutButton(key: "1", modifiers: [.option]) { controller.toggleCamera(.a) }
                    ShortcutButton(key: "2", modifiers: [.option]) { controller.toggleCamera(.b) }
                }
            }
            FrameRateMismatchBanner(a: controller.channelA, b: controller.channelB, settings: settings)
            WriteWarningBanner(recorder: controller)
            Divider()
            transportBar
            Divider()
            SlatePanel(controller: controller, settings: settings, density: density, roomScale: slateScale)
                .tourAnchor(.slate)
            Divider()
            if mini { filesAndDiskLine } else { filesAndDisk }
            if let error = controller.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 140)   // clear of "Made by BENJONI" and "Benjoni Video Assist" in the corners
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.vertical, mini ? 7 : compact ? 10 : 16)
        // The size of the window, never of the content – the density must not depend on its own result.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: RecordDensity.self) { [cameras = settings.isCameraOn(.a) && settings.isCameraOn(.b) ? 2 : 1] in
            RecordDensity.fitting($0.size, cameras: cameras)
        } action: { density = $0 }
        .onGeometryChange(for: CGFloat.self) { [cameras = settings.isCameraOn(.a) && settings.isCameraOn(.b) ? 2 : 1] in
            RecordDensity.slateScale($0.size, cameras: cameras)
        } action: { slateScale = $0 }
    }

    /// REC/STOP, IN and OUT side by side with the same height; timer and IN/OUT times below.
    private var transportBar: some View {
        let recording: Bool = {
            if case .recording = controller.state { return true }
            return false
        }()
        let buttonHeight: CGFloat = mini ? 30 : compact ? 34 : 48
        let sync = Group {
            if settings.isCameraOn(.a) && settings.isCameraOn(.b) {
                TimecodeSyncLabel(a: controller.channelA.signal, b: controller.channelB.signal,
                                  nameA: settings.cameraNames.a, nameB: settings.cameraNames.b)
            }
        }
        let inOut = Text("IN \(DisplayFormat.mark(controller.marks.inPoint))  ·  OUT \(DisplayFormat.mark(controller.marks.outPoint))"
                         + (controller.marks.ranges.count > 1 ? "  ·  \(controller.marks.ranges.count) ranges" : ""))
        let clock = Group {
            // Timer and timeline lie over a place of a fixed size: running, they do not start a new layout of the window.
            Text("00:00:00")
                .font(TakeTimer.font(compact: compact))
                .hidden()
                .overlay { TakeTimer(progress: controller.progress, recording: controller.isRecording, compact: compact).fixedSize() }
        }
        let timeline = Color.clear
            .frame(width: mini ? 170 : compact ? 260 : 340, height: mini ? 8 : compact ? 10 : 14)
            .overlay {
                TakeTimeline(progress: controller.progress, recording: controller.isRecording, marks: controller.marks,
                             height: mini ? 8 : compact ? 10 : 14)
            }
        let timer = VStack(spacing: compact ? 2 : 10) {
            clock
            inOut
                .font(.system(compact ? .callout : .title3, design: .monospaced))
                .foregroundStyle(.secondary)
            // The take so far, with its IN–OUT ranges.
            timeline
            sync
        }
        let buttons = HStack(alignment: .center, spacing: 10) {
                // Idle: grey with a coloured edge. Running: filled with the colour, shows STOP until it is stopped.
                TransportButton(icon: "record.circle", title: "REC", color: .red,
                                active: controller.isRecording && !controller.isRehearsal,
                                stopping: isStopping, compact: compact, height: buttonHeight) {
                    controller.toggleRecording()
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(isStopping || controller.isRehearsal)
                .tourAnchor(.rec)

                // Rehearsal: only the app records (the cameras do not); the take is marked "Rehearsal".
                TransportButton(icon: "theatermasks", title: "REHEARSAL", color: .orange,
                                active: controller.isRehearsal,
                                stopping: isStopping, compact: compact, height: buttonHeight) {
                    if controller.isRehearsal { controller.toggleRecording() } else { controller.startRehearsal() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(isStopping || (controller.isRecording && !controller.isRehearsal))
                .tourAnchor(.rehearsal)
                .help("Rehearsal (S, ⇧⌘R): both pictures are recorded only by the app, marked as a rehearsal – no take number, the cameras' clip numbers stay. STOP ends it.")

                Group {
                    Button { controller.markIn() } label: {
                        Text("IN").font((compact ? Font.title3 : .title2).weight(.bold)).frame(width: compact ? 70 : 90, height: buttonHeight)
                    }
                    .keyboardShortcut("i", modifiers: [.command])
                    .help("Set IN at the current take time (I) – after an OUT it starts another range")
                    Button { controller.markOut() } label: {
                        Text("OUT").font((compact ? Font.title3 : .title2).weight(.bold)).frame(width: compact ? 70 : 90, height: buttonHeight)
                    }
                    .keyboardShortcut("o", modifiers: [.command])
                    .help("Set OUT at the current take time (O) – closes the range")
                }
                .buttonStyle(.bordered)
                .disabled(!recording)
                .tourAnchor(.inOut)

                Button { controller.clearMarks() } label: { Image(systemName: "xmark.circle").font(.title2) }
                    .buttonStyle(.borderless)
                    .help("Remove the last IN / OUT range")
                    .disabled(!recording || controller.marks.isEmpty)

                LiveEditControls(controller: controller, settings: settings, compact: compact, height: buttonHeight)
                    .tourAnchor(.liveEdit)
                if settings.monitorEnabled {
                    MonitorSoundControl(title: "Monitor sound", isOn: $settings.monitorAudioLive,
                                        volume: $settings.monitorAudioLiveVolume,
                                        help: "Live sound in the Blackmagic monitor output – the sound as it is recorded (audio interface, else camera \(settings.cameraNames.a)'s SDI sound); on / off and volume")
                        .padding(.leading, 8)
                }
        }
        return Group {
            if mini || shortBar {
                // One low row: time over the sync of the cameras, IN / OUT over the timeline.
                HStack(spacing: 14) {
                    buttons
                    VStack(spacing: 0) { clock; sync.font(.caption) }
                    if !shortBar {
                        VStack(spacing: 4) {
                            inOut.font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.7).frame(width: 200)
                            timeline
                        }
                    }
                }
            } else if compact {
                // One row: buttons, then the timer with IN / OUT.
                HStack(spacing: 24) { buttons; timer }
            } else {
                VStack(spacing: 10) { buttons; timer }
            }
        }
        .fixedSize(horizontal: true, vertical: false)   // buttons never squeezed to an icon
        .scaleEffect(barScale)
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
    }

    /// Next / recording file names and disk info, at the bottom under the slate.
    private var filesAndDisk: some View {
        VStack(spacing: 6) {
            Text(takeLabel).font(.body).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            // "Interface + cameras": the camera meters show the SDI sound, so the interface gets its own line.
            // ("Interface only" shows the interface under each camera instead.)
            if settings.audioInterfaceMode == .withSDI {
                AudioInterfaceStatus(audio: controller.audioInterface, delayMs: settings.audioInterfaceDelayMs)
                    .font(.callout)
            }
            HStack(spacing: 12) {
                Image(systemName: "internaldrive")
                DiskSpaceLabel(progress: controller.progress, controller: controller)
                Text(settings.recordFolderPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 300)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([settings.recordFolderURL])
                }
                if let status = backup.shortStatus {
                    Label(status, systemImage: backup.isProblem ? "externaldrive.badge.xmark" : "externaldrive.badge.checkmark")
                        .foregroundStyle(backup.isProblem ? Color.red : Color.secondary)
                }
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity)
    }

    /// Low window: file names and disk in one line.
    private var filesAndDiskLine: some View {
        HStack(spacing: 10) {
            Text(takeLabel).lineLimit(1).truncationMode(.tail).help(takeLabel).layoutPriority(-1)
            if settings.audioInterfaceMode == .withSDI {
                AudioInterfaceStatus(audio: controller.audioInterface, delayMs: settings.audioInterfaceDelayMs).lineLimit(1)
            }
            DiskSpaceLabel(progress: controller.progress, controller: controller, short: true).fixedSize()
            Button { NSWorkspace.shared.activateFileViewerSelecting([settings.recordFolderURL]) } label: { Image(systemName: "folder") }
                .buttonStyle(.borderless)
                .help("Show in Finder: \(settings.recordFolderPath)")
            if let status = backup.shortStatus {
                Image(systemName: backup.isProblem ? "externaldrive.badge.xmark" : "externaldrive.badge.checkmark")
                    .foregroundStyle(backup.isProblem ? Color.red : Color.secondary)
                    .help(status)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 150)   // clear of the names in the corners
        .frame(maxWidth: .infinity)
    }

    private var isStopping: Bool {
        if case .stopping = controller.state { return true }
        return false
    }

    /// Space between the two camera pictures.
    static let pictureGap: CGFloat = 12


    /// Two-camera projects: switch camera A or B off for a while – the other fills the screen and records alone.
    private var takeLabel: String {
        var parts: [String] = []
        let names = settings.cameraNames
        let roles = controller.isRecording
            ? CameraRole.allCases.filter { controller.channel($0).isRecording }
            : settings.activeRoles
        if let active = controller.activeTake {
            let files = roles.map { TakeNaming.fileName(take: active, role: $0, slate: controller.recordingSlate, names: names) }
            parts.append("Recording " + files.joined(separator: " + "))
        } else {
            let files = roles.map { TakeNaming.fileName(take: controller.nextTake, role: $0, slate: settings.slate, names: names) }
            parts.append("Next files: " + files.joined(separator: " + "))
        }
        if let offset = controller.lastStartOffsetMs, !controller.isRecording {
            parts.append(String(format: "start offset B−A: %+.1f ms", offset))
        }
        if let msg = controller.lastTakeMessage, !controller.isRecording { parts.append(msg) }
        return parts.joined(separator: " · ")
    }
}

/// Time of the running take.
private struct TakeTimer: View {
    @ObservedObject var progress: RecordingProgress
    let recording: Bool
    let compact: Bool

    var body: some View {
        Text(DisplayFormat.duration(progress.elapsed))
            .font(Self.font(compact: compact))
            .foregroundStyle(recording ? .red : .primary)
    }

    static func font(compact: Bool) -> Font { .system(size: compact ? 24 : 30, weight: .semibold, design: .monospaced) }
}

/// The take so far with its IN–OUT ranges.
private struct TakeTimeline: View {
    @ObservedObject var progress: RecordingProgress
    let recording: Bool
    let marks: TakeMarks
    let height: CGFloat

    var body: some View {
        MarksTimeline(duration: recording ? progress.elapsed : 0, marks: marks,
                      position: recording ? progress.elapsed : nil, height: height)
    }
}

/// Free space and the recording time left on the disk.
private struct DiskSpaceLabel: View {
    @ObservedObject var progress: RecordingProgress
    let controller: RecordingController
    /// Free space and time only, in one text.
    var short = false

    var body: some View {
        if short {
            Text("Free: \(DisplayFormat.bytes(progress.freeBytes)) · \(DisplayFormat.remaining(controller.estimatedRemaining)) left")
        } else {
            full
        }
    }

    private var full: some View {
        Group {
            Text("Free: \(DisplayFormat.bytes(progress.freeBytes)) of \(DisplayFormat.bytes(progress.totalBytes))")
            if let free = progress.freeBytes, let total = progress.totalBytes, total > 0 {
                ProgressView(value: Double(total - free), total: Double(total))
                    .frame(width: 160)
                    .tint(Double(free) / Double(total) < 0.1 ? .red : .accentColor)
            }
            Text("Recording time left: \(DisplayFormat.remaining(controller.estimatedRemaining))")
                .foregroundStyle(.secondary)
        }
    }
}

/// Device picker + live preview + status for one camera.
struct CameraPanel: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var channel: CameraChannel
    @ObservedObject var settings: AppSettings
    var showWaveform = false
    var compact = false
    /// Width of the picture: title row and stats line up with it, everything centered
    /// (with one camera the picture is limited by the window height and does not fill the width).
    @State private var pictureWidth: CGFloat?
    @State private var headerRows = 2

    /// "Camera A" title. With two cameras it is an ON / OFF button; a camera that is off has no panel,
    /// so its OFF button is shown next to the title of the camera that is still on.
    @ViewBuilder
    private var cameraTitles: some View {
        let role = channel.role
        if settings.twoCameras {
            let other: CameraRole = role == .a ? .b : .a
            HStack(spacing: 8) {
                if other == .a && !settings.isCameraOn(.a) { CameraTitleButton(controller: controller, settings: settings, role: .a) }
                CameraTitleButton(controller: controller, settings: settings, role: role)
                if other == .b && !settings.isCameraOn(.b) { CameraTitleButton(controller: controller, settings: settings, role: .b) }
                if !settings.isCameraOn(other) {
                    Text("Only \(settings.cameraNames.name(role)) records").font(.callout).foregroundStyle(.orange)
                }
            }
        } else {
            Text("Camera \(settings.cameraNames.name(role))").font(.title3.weight(.bold))
        }
    }

    /// Camera on this input (input device is chosen in Project settings).
    private var cameraPicker: some View {
        Picker("", selection: Binding(
            get: { settings.cameraNames.name(channel.role) },
            set: { controller.setCameraName($0, for: channel.role) })) {
            ForEach(settings.cameraChoices(for: channel.role)) { camera in
                Text(camera.title).tag(TakeNaming.sanitize(camera.name))
            }
        }
        .labelsHidden()
        .fixedSize()   // "C · Ronin 4D" never cut
        .disabled(controller.isRecording)
        .help("Camera on this input – its name starts the file name (C → C007_S12_SH3B_T04.MOV). The list is in Project settings.")
    }

    /// Flip · Flop · Mask · LUT.
    private var picturButtons: some View {
        HStack {
            FlipFlopButtons(settings: settings, role: channel.role, locked: controller.isRecording)
            FrameMaskButton(settings: settings, role: channel.role, locked: controller.isRecording)
            LUTButton(settings: settings, role: channel.role, locked: controller.isRecording)
        }
        .fixedSize()
    }

    /// "Card" · card number · "Cam clip" · clip number field · stepper.
    private func clipNumber(minFieldWidth: CGFloat) -> some View {
        HStack {
            Text("Card").font(.caption).foregroundStyle(.secondary).fixedSize()
            TextField("A001", text: cardBinding)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .frame(width: 70)
                .disabled(controller.isRecording)
                .help("Number of the memory card in this camera (e.g. A001) – stays for the next takes; saved with every clip, in CLIPLOG.CSV and on the phone slate.")
            Text("Cam clip").font(.caption).foregroundStyle(.secondary).fixedSize()
            TextField("A001C0001", text: cameraClipBinding)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .frame(minWidth: minFieldWidth, idealWidth: 190, maxWidth: 230)
                .disabled(controller.isRecording)
                .help("Clip name in the camera's own recording (e.g. A001C0023). Its last number goes up by 1 after every take; saved with the clip.")
            Stepper("",
                    onIncrement: { cameraClipBinding.wrappedValue = CameraClipID.next(cameraClipBinding.wrappedValue) },
                    onDecrement: { cameraClipBinding.wrappedValue = CameraClipID.previous(cameraClipBinding.wrappedValue) })
                .labelsHidden()
                .disabled(controller.isRecording)
        }
    }

    var body: some View {
        VStack(alignment: panelAlignment.horizontal, spacing: 8) {
            // One row when there is room; in a narrower window two or three. The number of rows comes only from the
            // width of the panel, never from the picture: more rows make the picture smaller, and a row count that
            // followed the picture flipped back and forth without end (the app froze at some window sizes).
            Group {
                switch headerRows {
                case 1:
                    HStack {
                        cameraTitles
                            .fixedSize()   // never squeezed, even when the picture is narrow
                        Spacer(minLength: 12)
                        cameraPicker
                        picturButtons
                        clipNumber(minFieldWidth: 150)
                    }
                case 2:
                    VStack(spacing: 6) {
                        HStack {
                            cameraTitles.fixedSize()
                            Spacer(minLength: 12)
                            cameraPicker
                        }
                        HStack {
                            picturButtons
                            Spacer(minLength: 8)
                            clipNumber(minFieldWidth: 110)
                        }
                    }
                default:
                    // Narrow window: the clip number has its own row.
                    VStack(spacing: 6) {
                        HStack {
                            cameraTitles.fixedSize()
                            Spacer(minLength: 4)
                            cameraPicker
                            picturButtons
                        }
                        HStack { clipNumber(minFieldWidth: 90); Spacer(minLength: 0) }
                    }
                }
            }
            .padding(.horizontal, Self.textInset)
            .tourAnchor(.camera, enabled: channel.role == .a || !settings.isCameraOn(.a))
            // As wide as the picture, but never narrower than its rows need.
            .frame(maxWidth: pictureWidth.map { max($0, headerWidth(rows: headerRows)) } ?? .infinity)

            CameraScreen(channel: channel, showWaveform: showWaveform, mask: settings.mask(channel.role),
                         rehearsal: controller.isRehearsal,
                         liveCut: controller.liveCut == channel.role ? (channel.role == .a ? "1" : "2") : nil)
                .overlay(alignment: .bottomLeading) {
                    let o = settings.orientation(channel.role)
                    if o.isTurned {
                        Text(o.label).font(.caption.weight(.heavy)).foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.yellow, in: RoundedRectangle(cornerRadius: 4))
                            .padding(8)
                            .help("The picture is turned – also in the recorded file")
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                    pictureWidth = $0
                    #if DEBUG
                    Self.widthChanges += 1
                    Self.lastWidths = Self.lastWidths.suffix(3) + [$0]
                    #endif
                }

            CameraInfoBar(settings: settings, role: channel.role)
                .padding(.horizontal, Self.textInset)
                .frame(maxWidth: pictureWidth ?? .infinity)

            VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                Text(channel.format?.displayString ?? "Format: —")
                    .font(.system(compact ? .callout : .body, design: .monospaced))
                    .lineLimit(1).truncationMode(.tail)
                // "Audio interface only": the files get the Focusrite's sound, so its meter replaces the camera's.
                ChannelMetersView(meters: channel.meters, compact: compact,
                                  interface: settings.audioInterfaceMode == .insteadOfSDI ? controller.audioInterface : nil)
                if let error = channel.lastError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
            .padding(.horizontal, Self.textInset)
            // At least as wide as the numbers – a small picture must not wrap them (that would shrink it further).
            .frame(maxWidth: pictureWidth.map { max($0, Self.infoMinWidth) } ?? .infinity, alignment: .leading)
        }
        // Two cameras: A to the right of its half, B to the left – the pictures meet in the middle.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: panelAlignment)
        .onGeometryChange(for: Int.self) { [one = headerWidth(rows: 1), two = headerWidth(rows: 2)] in
            $0.size.width >= one ? 1 : $0.size.width >= two ? 2 : 3
        } action: { headerRows = $0 }
    }

    /// Width the title rows need (with their insets): camera name and picker vary, the rest is fixed.
    private func headerWidth(rows: Int) -> CGFloat {
        guard rows == 1 else { return rows == 2 ? 620 : 520 }
        let name = settings.cameraNames.name(channel.role)
        let title = settings.cameraChoices(for: channel.role).first { TakeNaming.sanitize($0.name) == name }?.title ?? name
        let width = { (text: String, size: CGFloat) in
            (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold)]).width
        }
        // The other camera is off: its button and "Only A records" stand in the row too.
        let other: CGFloat = settings.twoCameras && !settings.isCameraOn(channel.role == .a ? .b : .a) ? 280 : 0
        return 740 + width(title, 13) + width(name, 15) + other
    }

    private var panelAlignment: Alignment {
        guard settings.isCameraOn(.a) && settings.isCameraOn(.b) else { return .center }
        return channel.role == .a ? .trailing : .leading
    }

    /// Text above and below the picture stays this far from the window edge.
    static let textInset: CGFloat = 8

    /// Camera's internal clip name (frozen value of the running take while recording).
    private var cameraClipBinding: Binding<String> {
        let role = channel.role
        return Binding(
            get: {
                if let frozen = controller.recordingSlate { return frozen.cameraClip(role) }
                return controller.settings.slate.cameraClip(role)
            },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if role == .a { controller.settings.slate.cameraClipA = trimmed }
                else { controller.settings.slate.cameraClipB = trimmed }
            })
    }

    /// Card number in this camera (frozen value of the running take while recording).
    private var cardBinding: Binding<String> {
        let role = channel.role
        return Binding(
            get: {
                if let frozen = controller.recordingSlate { return frozen.card(role) }
                return controller.settings.slate.card(role)
            },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if role == .a { controller.settings.slate.cardA = trimmed }
                else { controller.settings.slate.cardB = trimmed }
            })
    }

    static let infoMinWidth: CGFloat = 460

    #if DEBUG
    /// For -layoutTestDir: changes of the picture width (a settled layout has none).
    static var widthChanges = 0
    static var lastWidths: [CGFloat] = []
    #endif
}

/// Audio meter + captured / written / dropped frames – observes only the 10 Hz meters of the input.
struct ChannelMetersView: View {
    @ObservedObject var meters: ChannelMeters
    var compact: Bool
    /// Set: the audio interface's channels are shown instead of the camera's SDI sound.
    var interface: AudioInterfaceCapture? = nil

    var body: some View {
        let stats = meters.stats
        if let interface {
            InterfaceChannelMeters(audio: interface)
        } else {
            AudioMeter(db: meters.audioLevelDB)
        }
        // Frame counts only when frames were lost – otherwise the space goes to the picture.
        if stats.inputDropped > 0 || stats.writerDropped > 0 {
            HStack(spacing: 14) {
                inlineStat("Dropped in", stats.inputDropped, alert: stats.inputDropped > 0)
                inlineStat("Dropped write", stats.writerDropped, alert: stats.writerDropped > 0)
                inlineStat("Captured", stats.framesCaptured)
                inlineStat("Written", stats.framesWritten)
            }
            .font(.callout)
            .lineLimit(1)
        }
    }

    private func inlineStat(_ title: String, _ value: Int, alert: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text("\(value)").font(.system(.callout, design: .monospaced).weight(.semibold))
                .foregroundStyle(alert ? .red : .primary)
        }
        .fixedSize()
    }
}

/// Live picture of one camera with REC / signal badges and the red recording frame.
struct CameraScreen: View {
    @ObservedObject var channel: CameraChannel
    var showWaveform = false
    var mask = FrameMask()
    /// The take is a rehearsal: orange frame and badge, no "camera is not recording" warning.
    var rehearsal = false
    /// Live edit: this camera is in the cut – green frame and a "CUT 1" badge (key of the camera).
    var liveCut: String? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            PreviewView(renderer: channel.preview)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                // No picture: the BENJONI logo on black instead of an empty / frozen screen.
                .overlay {
                    if !channel.hasSource || !channel.hasSignal {
                        GeometryReader { geo in
                            BenjoniLogo()
                                .fill(Color.white.opacity(0.3))
                                .frame(height: geo.size.height * 0.32)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .background(Color.black)
                    }
                }
                .overlay { if channel.hasSource && channel.hasSignal { CameraSignalOverlay(signal: channel.signal, appRecording: channel.isRecording && !rehearsal) } }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                // Luma waveform over the lower part of the picture.
                .overlay {
                    if showWaveform { WaveformOverlay(model: channel.preview.waveform) }
                }
                // Red frame around the picture while this camera is recording.
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(rehearsal ? Color.orange : Color.red, lineWidth: 4)
                        .opacity(channel.isRecording ? 1 : 0)
                        .animation(.easeInOut(duration: 0.15), value: channel.isRecording)
                )
                // Live edit: green frame inside the red one around the camera in the cut.
                .overlay(
                    RoundedRectangle(cornerRadius: channel.isRecording ? 3 : 6)
                        .strokeBorder(Color.liveCut, lineWidth: 5)
                        .padding(channel.isRecording ? 4 : 0)
                        .opacity(liveCut != nil ? 1 : 0)
                )
            HStack(spacing: 6) {
                if channel.isRecording {
                    Badge(text: rehearsal ? "● REHEARSAL" : "● REC", color: rehearsal ? .orange : .red)
                }
                if let liveCut {
                    Badge(text: "▶ CUT \(liveCut)", color: .liveCut)
                }
                if !channel.hasSource {
                    Badge(text: "Unassigned", color: .gray)
                } else if !channel.hasSignal {
                    Badge(text: "No signal", color: .orange)
                }
            }
            .padding(8)
        }
    }
}

/// Info bar under a camera's picture: who is on the camera (operator, focus puller …), typed in by hand.
/// Saved with the project, shown also on the Blackmagic monitor; not in the recorded file.
struct CameraInfoBar: View {
    @ObservedObject var settings: AppSettings
    let role: CameraRole
    /// Screens-only view (⌘F): the text only, no field (and nothing when it is empty).
    var editable = true

    var body: some View {
        let text = settings.info(role)
        if editable || !text.isEmpty {
            HStack(spacing: 10) {
                Text(settings.cameraNames.name(role))
                    .font(.callout.weight(.heavy))
                    .foregroundStyle(.yellow)
                    .fixedSize()
                if editable {
                    TextField("Info – e.g. Operator: John Doe · Focus puller: Rebeca Doe",
                              text: Binding(get: { settings.info(role) }, set: { settings.setInfo($0, for: role) }))
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .foregroundStyle(.white)
                } else {
                    Text(text).font(.callout).foregroundStyle(.white).lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.12)))
            .help("Info bar of camera \(settings.cameraNames.name(role)): who is on it (operator, focus puller …). Saved with the project and shown on the Blackmagic monitor too – not in the recorded file.")
        }
    }
}

/// Camera title that switches the camera on / off (two-camera projects, ⌥1 / ⌥2).
struct CameraTitleButton: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var settings: AppSettings
    let role: CameraRole

    var body: some View {
        let on = settings.isCameraOn(role)
        Button { controller.toggleCamera(role) } label: {
            HStack(spacing: 6) {
                Text("Camera \(settings.cameraNames.name(role))")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                Text(on ? "ON" : "OFF")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(on ? Color.green : Color.red)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? Color.green : Color.red, lineWidth: 1))
            }
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.18)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(controller.isRecording)
        .help("Camera \(settings.cameraNames.name(role)) on / off (⌥\(role == .a ? 1 : 2)) – the other camera fills the screen and records alone")
    }
}

/// Lens / stop / distance / height / tilt … of one camera in one compact row (never wider than the picture).
/// Kept for the next takes until changed; locked while recording (the running take keeps its values).
struct CameraSetupFields: View {
    @Binding var setup: CameraSetup
    var locked = false
    /// In columns with the camera's name on the left (Record); nil: one or two rows as wide as the place (Playback).
    var shape: Columns?
    @FocusState private var focused: Int?
    @State private var oneRow = false

    struct Columns {
        let name: String
        let columns: Int
        let width: CGFloat
    }

    /// Width from which all the fields fit in one row, and the fixed height of a row.
    private static let oneRowWidth: CGFloat = 620
    private static let rowHeight: CGFloat = 42

    var body: some View {
        Group {
            if let shape { grid(shape) } else { rows }
        }
        .disabled(locked)
        // Leaving a field (or ↵) adds the unit to a bare number (5600 → 5600K).
        .onValueChange(of: focused) { old, _ in
            if let old { complete(old) }
        }
        .help(locked ? "Camera settings are locked while recording" : "Camera settings – kept for the next takes, saved with the clip, printed in the PDF report")
    }

    private var rows: some View {
        // One row when the picture is wide enough, otherwise lens … tilt / filter … WB.
        // The fields lie over an empty area of a fixed height, so they never take part in the layout of the window:
        // measuring them (ViewThatFits with 18 text fields) with every change of the meters blocked the main thread.
        Color.clear
            .frame(height: oneRow ? Self.rowHeight : Self.rowHeight * 2 + 4)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topLeading) {
                if oneRow {
                    row(0..<CameraSetup.fields.count, clear: true)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        row(0..<5, clear: false)
                        row(5..<CameraSetup.fields.count, clear: true)
                    }
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= Self.oneRowWidth } action: { oneRow = $0 }
    }

    private func complete(_ index: Int) {
        let key = CameraSetup.fields[index].0
        let value = CameraSetup.completed(setup[keyPath: key], field: key)
        if value != setup[keyPath: key] { setup[keyPath: key] = value }
    }

    private func row(_ range: Range<Int>, clear: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(range), id: \.self) { index in
                field(index)
                .frame(minWidth: index == 0 ? 90 : 52, maxWidth: index == 0 ? (oneRow ? 110 : 160) : 80)
                .frame(height: Self.rowHeight)
                .layoutPriority(index == 0 ? 1 : 0)   // the lens first, the others share the rest – never wider than the picture
            }
            if clear { clearButton.padding(.bottom, 3) }
        }
    }

    private func field(_ index: Int) -> some View {
        let f = CameraSetup.fields[index]
        return VStack(alignment: .leading, spacing: 2) {
            // Same left inset as the text inside the field, so the title sits right above the value.
            Text(f.1).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .padding(.leading, SetupFieldStyle.inset)
            TextField(f.2, text: Binding(get: { setup[keyPath: f.0] }, set: { setup[keyPath: f.0] = $0 }))
                .textFieldStyle(SetupFieldStyle())
                .focused($focused, equals: index)
                .onSubmit { complete(index) }
        }
    }

    private var clearButton: some View {
        Button { setup = CameraSetup() } label: { Image(systemName: "xmark.circle") }
            .buttonStyle(.borderless)
            .help("Clear the camera settings")
            .disabled(locked || setup.isEmpty)
    }

    // MARK: - Columns (Record)

    static let gap: CGFloat = 4
    static let tagWidth: CGFloat = 22

    private func grid(_ shape: Columns) -> some View {
        let count = CameraSetup.fields.count
        let rows = (count + shape.columns - 1) / shape.columns
        let fieldWidth = (shape.width - Self.tagWidth - CGFloat(shape.columns) * Self.gap) / CGFloat(shape.columns)
        return Color.clear
            .frame(width: shape.width, height: CGFloat(rows) * Self.rowHeight + CGFloat(rows - 1) * Self.gap)
            .overlay(alignment: .topLeading) {
                HStack(alignment: .top, spacing: Self.gap) {
                    VStack(spacing: 6) {
                        Text(shape.name).font(.callout.weight(.heavy)).foregroundStyle(.yellow)
                            .lineLimit(1).minimumScaleFactor(0.5)
                        clearButton
                    }
                    .padding(.top, 18)
                    .frame(width: Self.tagWidth)
                    VStack(alignment: .leading, spacing: Self.gap) {
                        ForEach(0..<rows, id: \.self) { r in
                            HStack(spacing: Self.gap) {
                                ForEach(Array(r * shape.columns..<min((r + 1) * shape.columns, count)), id: \.self) { index in
                                    field(index).frame(width: fieldWidth, height: Self.rowHeight)
                                }
                            }
                        }
                    }
                }
            }
    }
}

/// Camera settings of one camera in columns beside the slate fields on Record – not under the picture, which would
/// get smaller. Empty place of the same width when the camera is off, so the middle stays in the middle.
struct CameraSetupColumns: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var settings: AppSettings
    let role: CameraRole
    let columns: Int
    let width: CGFloat

    static func minWidth(_ columns: Int) -> CGFloat { width(columns, field: 56) }
    static func maxWidth(_ columns: Int) -> CGFloat { width(columns, field: 110) }
    private static func width(_ columns: Int, field: CGFloat) -> CGFloat {
        CameraSetupFields.tagWidth + CGFloat(columns) * (field + CameraSetupFields.gap)
    }

    var body: some View {
        if settings.isCameraOn(role) {
            CameraSetupFields(setup: binding, locked: controller.isRecording,
                              shape: .init(name: settings.cameraNames.name(role), columns: columns, width: width))
        } else {
            Color.clear.frame(width: width, height: 1)
        }
    }

    /// Frozen values of the running take while recording.
    private var binding: Binding<CameraSetup> {
        Binding(
            get: { (controller.recordingSlate ?? settings.slate).setup(role) },
            set: { value in
                if role == .a { settings.slate.setupA = value } else { settings.slate.setupB = value }
            })
    }
}

/// Small field with a known text inset (the system rounded border field has its own).
struct SetupFieldStyle: TextFieldStyle {
    static let inset: CGFloat = 6
    /// Larger field with larger text (the slate in a window with room under it).
    var scale: CGFloat = 1

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(scale == 1 ? .callout : .system(size: 12 * scale))
            .padding(.horizontal, Self.inset * scale)
            .frame(height: 24 * scale)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.gray.opacity(0.35)))
    }
}

/// Flip (upside down) / flop (mirrored) of one input – for a camera mounted upside down or shooting through a mirror.
/// Turns the picture on the screen, the monitor, the phones and in the recorded file; locked while recording.
struct FlipFlopButtons: View {
    @ObservedObject var settings: AppSettings
    var role: CameraRole
    var locked: Bool

    var body: some View {
        let o = settings.orientation(role)
        HStack(spacing: 2) {
            toggle("Flip", systemImage: "arrow.up.and.down", on: o.flip,
                   help: "Flip – turn the picture upside down (camera mounted upside down). Also in the recorded file.") {
                var n = o; n.flip.toggle(); settings.setOrientation(n, for: role)
            }
            toggle("Flop", systemImage: "arrow.left.and.right", on: o.flop,
                   help: "Flop – mirror the picture left ↔ right (shooting through a mirror). Also in the recorded file.") {
                var n = o; n.flop.toggle(); settings.setOrientation(n, for: role)
            }
        }
        .disabled(locked)
    }

    private func toggle(_ title: String, systemImage: String, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleOnly)
                .fontWeight(on ? .bold : .regular)
                .frame(minWidth: 30)
                .foregroundStyle(on ? Color.black : Color.primary)
        }
        .buttonStyle(.bordered)
        .tint(on ? .yellow : nil)
        .background(on ? RoundedRectangle(cornerRadius: 5).fill(Color.yellow) : nil)
        .help(help)
        .accessibilityLabel(title)
    }
}

/// REC / REHEARSAL: grey with a coloured edge when idle; filled with the colour and showing STOP while it runs.
/// Draws its own background so the colours stay the same when the window is not active.
private struct TransportButton: View {
    let icon: String
    let title: String
    let color: Color
    let active: Bool
    let stopping: Bool
    let compact: Bool
    let height: CGFloat
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: active ? "stop.fill" : icon)
                    .font(.system(size: compact ? 20 : 26))
                Text(active ? (stopping ? "Saving…" : "STOP") : title)
                    .font((compact ? Font.title3 : .title2).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8)
            .frame(width: compact ? 150 : 190, height: height)
            .foregroundStyle(active ? Color.white : color)
            .background(active ? color : Color(white: 0.22), in: shape)
            .overlay(shape.strokeBorder(color, lineWidth: 2.5))
            .contentShape(shape)
            .opacity(isEnabled || active ? 1 : 0.35)
        }
        .buttonStyle(.plain)
    }
}

/// Record tab: the audio interface's level (one small meter per channel) or a red note when it is missing.
struct AudioInterfaceStatus: View {
    @ObservedObject var audio: AudioInterfaceCapture
    var delayMs: Int

    var body: some View {
        if let running = audio.running {
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").foregroundStyle(.secondary)
                Text(running.name).foregroundStyle(.secondary).lineLimit(1)
                VStack(spacing: 2) {
                    ForEach(Array(audio.levelsDB.enumerated()), id: \.offset) { index, db in
                        HStack(spacing: 4) {
                            Text("\(index + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            AudioMeter(db: db).frame(width: 90)
                        }
                    }
                }
                if delayMs != 0 {
                    Text(delayMs > 0 ? "+\(delayMs) ms" : "\(delayMs) ms").foregroundStyle(.orange)
                }
            }
            .help("Sound from the audio interface goes into the files of both cameras")
        } else {
            Label(audio.problem ?? "Audio interface not connected", systemImage: "mic.slash.fill")
                .foregroundStyle(.red)
        }
    }
}

/// Under each camera picture in "Audio interface only": one meter per Focusrite channel (1, 2 …), as wide as the
/// camera meter it replaces; red note when the interface is missing.
struct InterfaceChannelMeters: View {
    @ObservedObject var audio: AudioInterfaceCapture

    var body: some View {
        if audio.running != nil {
            VStack(spacing: 2) {
                ForEach(Array(audio.levelsDB.enumerated()), id: \.offset) { index, db in
                    HStack(spacing: 6) {
                        Text("\(index + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 10)
                        AudioMeter(db: db)
                    }
                }
            }
            .help("Sound from \(audio.running?.name ?? "the audio interface") – recorded into this camera's file")
        } else {
            HStack(spacing: 6) {
                Image(systemName: "mic.slash.fill")
                Text("Audio interface not connected").lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.red)
        }
    }
}

extension Color {
    /// Live edit: the camera in the cut (Record pictures, buttons 1 / 2, Blackmagic monitor).
    static let liveCut = Color(red: 0.1, green: 0.85, blue: 0.25)
}

/// LIVE EDIT on / off and the cut buttons 1 (camera A) and 2 (camera B), also on the keys 1 / 2.
private struct LiveEditControls: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var settings: AppSettings
    let compact: Bool
    let height: CGFloat

    var body: some View {
        LiveEditButtons(isOn: Binding(get: { controller.liveEdit }, set: { controller.setLiveEdit($0) }),
                        available: controller.liveEditAvailable, locked: controller.isRecording,
                        cut: controller.liveCut, names: settings.cameraNames, compact: compact, height: height,
                        help: "Live edit: cut between the cameras with 1 and 2 while recording – the cut is saved as a sequence in Edit. Recordings and Playback stay as they are.",
                        cutTo: { controller.cut(to: $0) })
        .padding(.leading, 8)
    }
}

/// LIVE EDIT toggle and, while it is on, the 1 / 2 buttons (camera in the cut lit) – Record and Playback.
struct LiveEditButtons: View {
    @Binding var isOn: Bool
    let available: Bool
    /// Cannot be switched (recording): stays as it is.
    var locked = false
    let cut: CameraRole?
    let names: CameraNames
    let compact: Bool
    let height: CGFloat
    let help: String
    let cutTo: (CameraRole) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Toggle(isOn: $isOn) {
                Label("LIVE EDIT", systemImage: "scissors")
                    .font((compact ? Font.callout : .body).weight(.bold))
                    .frame(height: height - 12)
            }
            .toggleStyle(.button)
            .tint(.liveCut)
            .disabled(!available)
            .allowsHitTesting(!locked)   // stays green while recording, cannot be switched
            .help(available ? help : "Live edit needs both cameras.")
            if cut != nil {
                ForEach([CameraRole.a, .b], id: \.self) { role in
                    let key = role == .a ? "1" : "2"
                    let on = cut == role
                    Button { cutTo(role) } label: {
                        VStack(spacing: 0) {
                            Text(key).font((compact ? Font.title3 : .title2).weight(.heavy))
                            Text(names.name(role)).font(.caption2.weight(.semibold)).lineLimit(1)
                        }
                        .frame(width: compact ? 46 : 56, height: height)
                        .foregroundStyle(on ? Color.black : Color.liveCut)
                        .background(on ? Color.liveCut : Color(white: 0.22), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.liveCut, lineWidth: 2))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("Cut to camera \(names.name(role)) (\(key))")
                }
            }
        }
    }
}
