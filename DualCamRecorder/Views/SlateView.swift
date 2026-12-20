//
//  SlateView.swift
//  DualCamRecorder
//
//  Clapperboard UI: a board-style summary plus the editable slate fields.
//

import SwiftUI

/// Black "clapperboard" summary: scene / shot / take in big digits.
struct SlateBoard: View {
    let slate: SlateInfo
    var recording = false
    /// Bigger board (recording tab).
    var large = false
    /// Series: an EP cell before SCENE (also shown whenever the slate has an episode).
    var showEpisode = false

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 8 : 6) {
            HStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { i in
                    Rectangle().fill(i.isMultiple(of: 2) ? Color.white : Color.black)
                }
            }
            .frame(height: large ? 14 : 10)
            .rotationEffect(.degrees(-2))
            HStack {
                Text(slate.production.isEmpty ? "PRODUCTION" : slate.production.uppercased())
                    .lineLimit(1)
                Spacer(minLength: 6)
                if !slate.shootingDay.isEmpty { Text("DAY \(slate.shootingDay)") }
            }
            .font(large ? .body.weight(.bold) : .caption.weight(.bold))
            HStack(alignment: .top, spacing: large ? 20 : 14) {
                if showEpisode || !slate.episode.isEmpty {
                    cell("EP", slate.episode.isEmpty ? "–" : slate.episode)
                }
                cell("SCENE", slate.scene.isEmpty ? "–" : slate.scene)
                cell("SHOT", slate.shot.isEmpty ? "–" : slate.shot)
                cell("TAKE", "\(slate.take)")
            }
            HStack(spacing: 8) {
                if slate.location != .none { Text(slate.location.rawValue) }
                if slate.timeOfDay != .none { Text(slate.timeOfDay.rawValue) }
                if slate.mos { Text("MOS") }
                if slate.good { Image(systemName: "star.fill").foregroundStyle(.yellow) }
            }
            .font(large ? .title2.weight(.bold) : .caption.weight(.semibold))
            HStack(alignment: .top, spacing: large ? 20 : 14) {
                person("DIRECTOR", slate.director)
                person("DOP", slate.cameraOperator)
            }
        }
        .foregroundStyle(.white)
        .padding(large ? 14 : 10)
        .frame(width: large ? 340 : 250, alignment: .leading)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(recording ? Color.red : Color.gray.opacity(0.5),
                                                         lineWidth: recording ? 2 : 1))
    }

    private func cell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: large ? 11 : 9, weight: .bold)).foregroundStyle(.gray)
            Text(value).font(.system(size: large ? 46 : 30, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
        }
    }

    private func person(_ title: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: large ? 11 : 9, weight: .bold)).foregroundStyle(.gray)
            Text(name.isEmpty ? "–" : name).font(large ? .body.weight(.semibold) : .caption.weight(.semibold))
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Editable slate fields.
/// `locked` freezes the fields that identify a take (used while recording); note and "good" stay editable.
struct SlateFields: View {
    @Binding var slate: SlateInfo
    var locked = false
    /// Custom setters (recording resets the take number when scene/shot change).
    var setEpisode: ((String) -> Void)?
    var setScene: ((String) -> Void)?
    var setShot: ((String) -> Void)?
    /// Bigger fields with larger text (recording tab).
    var large = false
    /// Fields grouped in the middle with larger text, also in the compact size (recording tab).
    var centered = false
    /// Series: an Episode field before Scene.
    var showEpisode = false

    /// Grouped layout (recording tab, both sizes).
    private var grouped: Bool { large || centered }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                field("Production", text: $slate.production).frame(maxWidth: grouped ? 180 : .infinity)
                field("Director", text: $slate.director).frame(maxWidth: grouped ? 180 : .infinity)
                field("DoP", text: $slate.cameraOperator).frame(maxWidth: grouped ? 180 : .infinity)
                field("Shooting day", text: $slate.shootingDay).frame(maxWidth: 140)
            }
            .disabled(locked)
            if grouped {
                // Scene · shot · take · EXT / DAY / MOS as one group, centered under the fields.
                GridRow {
                    HStack(alignment: .top, spacing: 16) {
                        if showEpisode { episodeField }
                        sceneField
                        shotField
                        takeField
                        extrasGroup
                    }
                    .gridCellColumns(4)
                    .gridCellAnchor(.top)
                }
                .disabled(locked)
            } else {
                GridRow {
                    if showEpisode {
                        HStack(alignment: .top, spacing: 10) { episodeField; sceneField }
                    } else {
                        sceneField
                    }
                    shotField
                    takeField
                    extrasGroup
                }
                .disabled(locked)
            }
            if grouped {
                // Note · Good take as one group, centered like the row above.
                GridRow {
                    HStack(alignment: .top, spacing: 10) {
                        field("Note", text: $slate.note).frame(width: large ? 420 : 380)
                        goodToggle
                    }
                    .gridCellColumns(4)
                    .gridCellAnchor(.top)
                }
            } else {
                GridRow {
                    field("Note", text: $slate.note)
                        .gridCellColumns(3)
                    goodToggle
                }
            }
        }
    }

    private var episodeField: some View {
        field("Episode", text: Binding(get: { slate.episode },
                                       set: { v in if let setEpisode { setEpisode(v) } else { slate.episode = v } }))
            .frame(maxWidth: grouped ? 75 : 110)
    }

    private var sceneField: some View {
        field("Scene", text: Binding(get: { slate.scene },
                                     set: { v in if let setScene { setScene(v) } else { slate.scene = v } }))
            .frame(maxWidth: grouped ? 75 : 110)
    }

    private var shotField: some View {
        field("Shot", text: Binding(get: { slate.shot },
                                    set: { v in if let setShot { setShot(v) } else { slate.shot = v } }))
            .frame(maxWidth: grouped ? 75 : 110)
    }

    private var takeField: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Take").font(grouped ? .body : .callout).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                styled(TextField("", value: $slate.take, format: .number))
                    .frame(width: grouped ? 80 : 56)
                Stepper("", value: $slate.take, in: 1...999).labelsHidden()
            }
        }
    }

    @ViewBuilder
    private var goodToggle: some View {
        let toggle = SegmentGroup {
            Toggle(isOn: $slate.good) {
                Label("Good take", systemImage: slate.good ? "star.fill" : "star")
            }
            .help("Good (circled) take")
        }
        if grouped {
            // An empty title line like the fields have, and the field's height (group padding 2 + 2):
            // the box sits exactly level with the Note field.
            VStack(alignment: .leading, spacing: 2) {
                Text(" ").font(.body)
                toggle.toggleStyle(SegmentToggleStyle(width: large ? 180 : 160, height: fieldHeight - 4))
            }
        } else {
            toggle
                .toggleStyle(SegmentToggleStyle(width: 150, minHeight: 30))
                .padding(.top, 14)
        }
    }

    /// Height of the text fields in the grouped layout (BigTextFieldStyle).
    private var fieldHeight: CGFloat { large ? 40 : 32 }

    /// EXT / DAY / MOS.
    @ViewBuilder
    private var extrasGroup: some View {
        if grouped {
            // An empty title line like the fields have, and the fields' height: level with Scene / Shot / Take.
            VStack(alignment: .leading, spacing: 2) {
                Text(" ").font(.body)
                HStack(spacing: 10) {
                    boxMenu(slate.location.title) {
                        Picker("", selection: $slate.location) {
                            ForEach(SlateInfo.Location.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    boxMenu(slate.timeOfDay.title) {
                        Picker("", selection: $slate.timeOfDay) {
                            ForEach(SlateInfo.TimeOfDay.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    mosToggle.toggleStyle(SegmentToggleStyle(width: large ? 106 : 96, height: fieldHeight - 4))
                }
            }
        } else {
            HStack(spacing: 10) {
                Picker("", selection: $slate.location) {
                    ForEach(SlateInfo.Location.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 90)
                Picker("", selection: $slate.timeOfDay) {
                    ForEach(SlateInfo.TimeOfDay.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 90)
                mosToggle.toggleStyle(SegmentToggleStyle(width: 86, height: 24))   // + 2 pt group padding = like EXT / DAY
            }
            .padding(.top, 14)
        }
    }

    private var mosToggle: some View {
        SegmentGroup {
            Toggle(isOn: $slate.mos) {
                Label("MOS", systemImage: "speaker.slash")
            }
            .help("Without sound")
        }
    }

    /// Pop-up menu drawn like the text fields next to it (same height, fill and border).
    private func boxMenu<Items: View>(_ title: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items().pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .frame(width: large ? 110 : 96, height: fieldHeight)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.gray.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(grouped ? .body : .callout).foregroundStyle(.secondary)
            styled(TextField(title, text: text))
        }
    }

    @ViewBuilder
    private func styled<Field: View>(_ field: Field) -> some View {
        if large {
            field.textFieldStyle(BigTextFieldStyle())
        } else if centered {
            field.textFieldStyle(BigTextFieldStyle(height: 32))
        } else {
            field.textFieldStyle(.roundedBorder)
        }
    }
}

/// Tall text field with larger text (rounded-border fields ignore larger fonts / sizes on macOS 26).
struct BigTextFieldStyle: TextFieldStyle {
    var height: CGFloat = 40

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.gray.opacity(0.35)))
    }
}

/// Slate section on the recording tab.
struct SlatePanel: View {
    @ObservedObject var controller: RecordingController
    @ObservedObject var settings: AppSettings
    var density = RecordDensity.large
    /// How much the two rows of fields may grow into the free room under them (1 = smallest).
    var roomScale: CGFloat = 1
    /// Lower window: small fields, the hint only as a tooltip.
    private var compact: Bool { density != .large }
    /// Two rows of small fields: lowest window, or a narrow one where the camera settings need the room.
    private var mini: Bool { density == .mini || (settings.showCameraSetup && width > 0 && width < Self.fullWidth) }
    /// The big fields (about 720 pt) with the narrowest camera settings on both sides.
    private static var fullWidth: CGFloat { 720 + 2 * (CameraSetupColumns.minWidth(3) + gap) }
    @State private var columns = 3
    /// Width of the camera settings on each side of the fields.
    @State private var setupWidth: CGFloat = CameraSetupColumns.minWidth(3)
    private static let gap: CGFloat = 16

    var body: some View {
        // Slate fields in the middle, the camera settings beside them: camera A on the left, B on the right.
        HStack(alignment: .center, spacing: Self.gap) {
            if settings.showCameraSetup {
                CameraSetupColumns(controller: controller, settings: settings, role: .a, columns: mini ? columns : 3, width: setupWidth)
            }
            Group {
                if mini { miniFields } else { fields }
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            if settings.showCameraSetup {
                CameraSetupColumns(controller: controller, settings: settings, role: .b, columns: mini ? columns : 3, width: setupWidth)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onValueChange(of: width) { _, _ in fit() }
        .onValueChange(of: mini) { _, _ in fit() }
        .onValueChange(of: roomScale) { _, _ in fit() }
        .onAppear { fit() }
    }

    @State private var width: CGFloat = 0

    /// Width of the two rows of fields at scale 1.
    private var miniWidth: CGFloat { settings.episodes ? 625 : 610 }
    /// As large as the height allows, but never wider than the place (beside the camera settings).
    private var scale: CGFloat {
        guard mini, width > 0 else { return 1 }
        let sides = settings.showCameraSetup ? 2 * (CameraSetupColumns.minWidth(columns) + Self.gap) : 0
        return max(1, min(roomScale, (width - sides) / miniWidth))
    }

    /// Camera settings as wide as the room beside the slate fields; in a low and wide window five columns (two rows).
    private func fit() {
        guard width > 0 else { return }
        let slate: CGFloat = mini ? miniWidth : 720
        var room = (width - slate) / 2 - Self.gap
        columns = room >= CameraSetupColumns.minWidth(5) ? 5 : 3
        let shown = mini ? columns : 3
        room -= slate * (scale - 1) / 2   // the larger fields take their part
        setupWidth = min(max(room, CameraSetupColumns.minWidth(shown)), CameraSetupColumns.maxWidth(shown))
    }

    /// Lowest window: everything in two rows, as high as two rows of the camera settings.
    private var miniFields: some View {
        VStack(spacing: 4 * scale) {
            HStack(alignment: .bottom, spacing: 8 * scale) {
                Group {
                    if settings.episodes { small("Ep.", Binding(get: { slate.episode }, set: { controller.setSlateEpisode($0) })).frame(width: 46 * scale) }
                    small("Scene", Binding(get: { slate.scene }, set: { controller.setSlateScene($0) })).frame(width: 58 * scale)
                    small("Shot", Binding(get: { slate.shot }, set: { controller.setSlateShot($0) })).frame(width: 58 * scale)
                    titled("Take") {
                        HStack(spacing: 2 * scale) {
                            TextField("", value: $settings.slate.take, format: .number).textFieldStyle(SetupFieldStyle(scale: scale)).frame(width: 42 * scale)
                            Stepper("", value: $settings.slate.take, in: 1...999).labelsHidden()
                                .controlSize(controlSize)
                                .frame(height: 24 * scale)   // never higher than the field: the titles stay level
                        }
                    }
                    if scale > 1 { largeChoices } else { choices }
                }
                .disabled(controller.slateLocked)
                if scale > 1 {
                    largeToggle($settings.slate.good, width: 40) { Image(systemName: settings.slate.good ? "star.fill" : "star") }
                        .help("Good (circled) take")
                    largeToggle($settings.showCameraSetup, width: 40) { Image(systemName: "camera.aperture") }
                        .help(Self.setupHint)
                } else {
                    Toggle(isOn: $settings.slate.good) { Image(systemName: settings.slate.good ? "star.fill" : "star") }
                        .toggleStyle(.button).help("Good (circled) take")
                    Toggle(isOn: $settings.showCameraSetup) { Image(systemName: "camera.aperture") }
                        .toggleStyle(.button).help(Self.setupHint)
                }
            }
            HStack(alignment: .bottom, spacing: 8 * scale) {
                Group {
                    small("Production", $settings.slate.production)
                    small("Director", $settings.slate.director)
                    small("DoP", $settings.slate.cameraOperator)
                    small("Day", $settings.slate.shootingDay).frame(maxWidth: 70 * scale)
                }
                .disabled(controller.slateLocked)
                small("Note", $settings.slate.note).layoutPriority(1).frame(minWidth: 130 * scale)
            }
            .frame(maxWidth: 900 * scale)
        }
        .help(slateHint)
    }

    private static let setupHint = "Camera Settings: lens, stop, distance, height, tilt … of both cameras beside the slate"

    private var controlSize: ControlSize { scale >= 1.6 ? .extraLarge : scale >= 1.3 ? .large : .regular }

    /// EXT / DAY / MOS as system controls (smallest size).
    @ViewBuilder
    private var choices: some View {
        Picker("", selection: $settings.slate.location) {
            ForEach(SlateInfo.Location.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        Picker("", selection: $settings.slate.timeOfDay) {
            ForEach(SlateInfo.TimeOfDay.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden().fixedSize()
        Toggle("MOS", isOn: $settings.slate.mos).toggleStyle(.button).help("Without sound")
    }

    /// The same drawn like the fields next to them – system controls do not come in every size.
    @ViewBuilder
    private var largeChoices: some View {
        largeMenu(settings.slate.location.title) {
            Picker("", selection: $settings.slate.location) {
                ForEach(SlateInfo.Location.allCases) { Text($0.title).tag($0) }
            }
        }
        largeMenu(settings.slate.timeOfDay.title) {
            Picker("", selection: $settings.slate.timeOfDay) {
                ForEach(SlateInfo.TimeOfDay.allCases) { Text($0.title).tag($0) }
            }
        }
        largeToggle($settings.slate.mos, width: 52) { Text("MOS") }.help("Without sound")
    }

    private func largeMenu<Items: View>(_ title: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items().pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 4 * scale) {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9 * scale))
            }
            .font(.system(size: 12 * scale))
            .padding(.horizontal, 8 * scale)
            .frame(width: 90 * scale, height: 24 * scale)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.gray.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func largeToggle<Title: View>(_ isOn: Binding<Bool>, width: CGFloat, @ViewBuilder label: () -> Title) -> some View {
        Toggle(isOn: isOn) { label().font(.system(size: 12 * scale)) }
            .toggleStyle(SegmentToggleStyle(width: width * scale, height: 24 * scale))
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.2)))
    }

    /// Frozen values of the running take while recording.
    private var slate: SlateInfo { controller.recordingSlate ?? settings.slate }

    private func small(_ title: String, _ text: Binding<String>) -> some View {
        titled(title) { TextField(title, text: text).textFieldStyle(SetupFieldStyle(scale: scale)) }
    }

    private func titled<Field: View>(_ title: String, @ViewBuilder _ field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(scale == 1 ? .caption : .system(size: 10 * min(scale, 1.4))).foregroundStyle(.secondary).lineLimit(1)
                .padding(.leading, SetupFieldStyle.inset * scale)
            field()
        }
    }

    private var fields: some View {
            VStack(alignment: .center, spacing: 6) {
                HStack {
                    Text("Slate").font(.title3.weight(.semibold))
                    if !compact {
                        Text(slateHint).font(.callout).foregroundStyle(.secondary)
                    }
                    Toggle(isOn: $settings.showCameraSetup) {
                        Label("Camera Settings", systemImage: "camera.aperture")
                    }
                    .toggleStyle(.button)
                    .fixedSize()
                    .padding(.leading, 8)
                    .help("Shows lens, stop, distance, height, tilt … of both cameras beside the slate – saved with every clip and printed in the PDF report")
                }
                .help(compact ? slateHint : "")
                SlateFields(slate: $settings.slate,
                            locked: controller.slateLocked,
                            setEpisode: { controller.setSlateEpisode($0) },
                            setScene: { controller.setSlateScene($0) },
                            setShot: { controller.setSlateShot($0) },
                            large: !compact, centered: true, showEpisode: settings.episodes)
                    .font(compact ? .title3 : .title2)
            }
    }

    private var slateHint: String {
        controller.isRecording
            ? "\(settings.episodes ? "Episode / scene" : "Scene") / shot / take are locked while recording – note and “good take” can still be changed."
            : "Take goes up by 1 after each recording; changing \(settings.episodes ? "episode, scene" : "scene") or shot resets it to 1."
    }
}

/// Sheet for editing a recorded take's slate in the playback tab.
struct SlateEditSheet: View {
    @State var slate: SlateInfo
    let takeName: String
    /// Series project (or the take has an episode): Episode field.
    var showEpisode = false
    let onSave: (SlateInfo) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Slate – \(takeName)").font(.title3.weight(.bold))
            HStack(alignment: .top, spacing: 16) {
                SlateBoard(slate: slate, showEpisode: showEpisode)
                VStack(alignment: .leading, spacing: 10) {
                    SlateFields(slate: $slate, showEpisode: showEpisode)
                    HStack(spacing: 10) {
                        Text("Camera clip #").foregroundStyle(.secondary).fixedSize()
                        Text("A")
                        TextField("A001C0001", text: $slate.cameraClipA)
                            .textFieldStyle(.roundedBorder).font(.body.monospaced()).frame(width: 170)
                        Text("B").padding(.leading, 6)
                        TextField("B001C0001", text: $slate.cameraClipB)
                            .textFieldStyle(.roundedBorder).font(.body.monospaced()).frame(width: 170)
                        Text("empty = camera did not record").font(.callout).foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    HStack(spacing: 10) {
                        Text("Card #").foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                        Text("A")
                        TextField("A001", text: $slate.cardA)
                            .textFieldStyle(.roundedBorder).font(.body.monospaced()).frame(width: 170)
                        Text("B").padding(.leading, 6)
                        TextField("B001", text: $slate.cardB)
                            .textFieldStyle(.roundedBorder).font(.body.monospaced()).frame(width: 170)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading) {
                            Text("Camera A").font(.callout.weight(.semibold))
                            CameraSetupFields(setup: $slate.setupA)
                        }
                        VStack(alignment: .leading) {
                            Text("Camera B").font(.callout.weight(.semibold))
                            CameraSetupFields(setup: $slate.setupB)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    slate.setupA = slate.setupA.completed
                    slate.setupB = slate.setupB.completed
                    onSave(slate)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        // Wide enough for the slate board, both cameras' setup fields and the clip numbers – a narrower sheet
        // cut its left and right edges off.
        .frame(minWidth: 1100)
    }
}
