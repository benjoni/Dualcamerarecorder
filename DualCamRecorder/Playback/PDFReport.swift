//
//  PDFReport.swift
//  DualCamRecorder
//
//  Clip report as PDF, grouped by shooting day: A4 landscape, every day starts on a new page.
//  Each row: mid-clip picture of camera A (and B), clip number, scene / shot / take, good / MOS,
//  INT/EXT, day/night, file names, camera clip IDs, duration, IN / OUT / DUR, recording time, note
//  and (when filled in) each camera's setup – lens, stop, distance, height, tilt ….
//  Pages are SwiftUI views rendered into a vector PDF context with ImageRenderer.
//

import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

struct ReportOptions {
    /// nil = all shooting days
    var shootingDay: String?
    var includePictures = true
    var onlyGoodTakes = false
    /// A4 portrait instead of landscape.
    var portrait = false
    /// Camera names for column titles and file lines.
    var cameraNames = CameraNames()
    /// Camera setup lines under each clip (taller rows, one clip less per page).
    var cameraSetup = false

    var pageSize: CGSize { portrait ? CGSize(width: 595, height: 842) : CGSize(width: 842, height: 595) }
    /// Clips per page (portrait rows are taller but there is more height).
    var rowsPerPage: Int { portrait ? (cameraSetup ? 7 : 8) : (cameraSetup ? 5 : 6) }
}

/// Everything one PDF row needs (pictures already generated).
struct ReportClip: Identifiable {
    let take: Take
    var duration: Double = 0
    var fps: Double = 25
    var pictureA: CGImage?
    var pictureB: CGImage?
    var id: Int { take.number }
    var slate: SlateInfo? { take.slate }

    /// The camera's own timecode (camera A's, else camera B's), when the camera sent one.
    var cameraTimecode: TimecodeRange? { slate?.timecodeA ?? slate?.timecodeB }

    /// A time in the take as the camera's timecode ("10:02:14:08"), or from the start of the take without one.
    func timecode(at seconds: Double) -> String {
        if let tc = cameraTimecode { return tc.at(seconds: seconds, frameDuration: 1 / max(fps, 1)).string }
        return PDFReport.timecode(seconds, fps: fps)
    }
}

enum PDFReport {

    /// Shooting days present in `takes`, natural order ("" = clips without a day, last).
    static func days(in takes: [Take]) -> [String] {
        let days = Set(takes.map(\.shootingDay))
        return days.sorted { a, b in
            if a.isEmpty { return false }
            if b.isEmpty { return true }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    /// Loads durations and (optionally) mid-clip pictures, oldest day / clip first.
    static func prepare(takes: [Take], options: ReportOptions) async -> [ReportClip] {
        var selected = takes
        if let day = options.shootingDay { selected = selected.filter { $0.shootingDay == day } }
        if options.onlyGoodTakes { selected = selected.filter { $0.slate?.good == true } }
        let order = days(in: selected)
        selected.sort { a, b in
            let da = order.firstIndex(of: a.shootingDay) ?? 0, db = order.firstIndex(of: b.shootingDay) ?? 0
            return da != db ? da < db : a.number < b.number
        }

        var result: [ReportClip] = []
        for take in selected {
            var clip = ReportClip(take: take)
            if let url = take.camA ?? take.camB {
                let asset = AVURLAsset(url: url)
                clip.duration = ((try? await asset.load(.duration)) ?? .zero).seconds
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let fd = try? await track.load(.minFrameDuration), fd.seconds > 0 {
                    clip.fps = 1 / fd.seconds
                }
            }
            if options.includePictures {
                if let a = take.camA {
                    clip.pictureA = await ThumbnailCache.shared.image(url: a, modified: take.modified)?.reportCGImage
                }
                if let b = take.camB {
                    clip.pictureB = await ThumbnailCache.shared.image(url: b, modified: take.modified)?.reportCGImage
                }
            }
            result.append(clip)
        }
        return result
    }

    /// Writes the PDF. Must run on the main thread (SwiftUI rendering).
    @MainActor
    static func write(clips: [ReportClip], production: String, options: ReportOptions, to url: URL) throws {
        let pageSize = options.pageSize
        let rowsPerPage = options.rowsPerPage
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        // Pages: each shooting day starts a new page.
        var pages: [(day: String, clips: [ReportClip], dayPage: Int, dayPages: Int)] = []
        for day in days(in: clips.map(\.take)) {
            let dayClips = clips.filter { $0.take.shootingDay == day }
            let chunks = stride(from: 0, to: dayClips.count, by: rowsPerPage).map {
                Array(dayClips[$0..<min($0 + rowsPerPage, dayClips.count)])
            }
            for (i, chunk) in chunks.enumerated() {
                pages.append((day, chunk, i + 1, chunks.count))
            }
        }
        if pages.isEmpty { pages.append(("", [], 1, 1)) }

        let showB = clips.contains { $0.take.camB != nil }
        for (index, page) in pages.enumerated() {
            let view = ReportPage(production: production,
                                  day: page.day,
                                  dayClipCount: clips.filter { $0.take.shootingDay == page.day }.count,
                                  clips: page.clips,
                                  pictures: options.includePictures,
                                  portrait: options.portrait,
                                  showB: showB,
                                  names: options.cameraNames,
                                  cameraSetup: options.cameraSetup,
                                  pageNumber: index + 1,
                                  pageCount: pages.count,
                                  dayPage: page.dayPage,
                                  dayPages: page.dayPages)
                .frame(width: pageSize.width, height: pageSize.height)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: view)
            renderer.render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
    }

    /// Recording time ("21:15") with a look-alike ratio sign instead of the colon, so Preview's data
    /// detectors don't turn it into a clickable calendar event.
    static func clockTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened).replacingOccurrences(of: ":", with: "\u{2236}")
    }

    static func timecode(_ seconds: Double, fps: Double) -> String {
        let nominal = max(1, Int(fps.rounded()))
        let total = Int((seconds * fps).rounded())
        let s = total / nominal
        return String(format: "%02d:%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60, total % nominal)
    }
}

private extension NSImage {
    var reportCGImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}

// MARK: - Page layout

private struct ReportPage: View {
    let production: String
    let day: String
    let dayClipCount: Int
    let clips: [ReportClip]
    let pictures: Bool
    let portrait: Bool
    let showB: Bool
    var names = CameraNames()
    var cameraSetup = false
    let pageNumber: Int
    let pageCount: Int
    let dayPage: Int
    let dayPages: Int

    private var dayTitle: String { day.isEmpty ? "No shooting day" : "Shooting day \(day)" }

    private var dateRange: String {
        let dates = clips.compactMap { $0.slate?.recordedAt ?? $0.take.modified }
        guard let first = dates.min() else { return "" }
        return first.formatted(date: .long, time: .omitted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(production.isEmpty ? "Clip report" : production)
                        .font(.system(size: 18, weight: .bold))
                    Text("\(dayTitle)  ·  \(dateRange)  ·  \(dayClipCount) clip\(dayClipCount == 1 ? "" : "s")"
                         + (dayPages > 1 ? "  ·  page \(dayPage)/\(dayPages)" : ""))
                        .font(.system(size: 11))
                        .foregroundStyle(Color(white: 0.3))
                }
                Spacer()
                Text("Benjoni Video Assist")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.5))
            }
            .padding(.bottom, 8)
            Rectangle().fill(Color.black).frame(height: 1.5)

            // Column titles (landscape only – portrait rows label themselves)
            if !portrait {
                HStack(spacing: 10) {
                    if pictures {
                        // Picture columns have no title – the file lines name the camera.
                        Color.clear.frame(width: 104, height: 1)
                        if showB { Color.clear.frame(width: 104, height: 1) }
                    }
                    Text("Clip").frame(width: 46, alignment: .leading)
                    Text(clips.contains { $0.slate?.episode.isEmpty == false } ? "Ep / Scene / Shot / Take" : "Scene / Shot / Take")
                        .frame(width: 100, alignment: .leading)
                    Text("Files · Camera clip").frame(width: 170, alignment: .leading)
                    Text("Duration · IN / OUT").frame(width: 96, alignment: .leading)
                    Text("Note").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color(white: 0.4))
                .padding(.vertical, 5)
                Rectangle().fill(Color(white: 0.7)).frame(height: 0.5)
            }

            ForEach(clips) { clip in
                if portrait {
                    ReportRowPortrait(clip: clip, pictures: pictures, showB: showB, names: names, cameraSetup: cameraSetup)
                } else {
                    ReportRow(clip: clip, pictures: pictures, showB: showB, names: names, cameraSetup: cameraSetup)
                }
                Rectangle().fill(Color(white: 0.85)).frame(height: 0.5)
            }
            Spacer(minLength: 0)

            // Footer
            HStack {
                Text("Generated \(Date().formatted(date: .abbreviated, time: .shortened))")
                Spacer()
                Text("Page \(pageNumber) / \(pageCount)")
            }
            .font(.system(size: 8))
            .foregroundStyle(Color(white: 0.45))
        }
        .padding(28)
        .foregroundStyle(Color.black)
        .background(Color.white)
    }
}

private struct ReportRow: View {
    let clip: ReportClip
    let pictures: Bool
    let showB: Bool
    var names = CameraNames()
    var cameraSetup = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if pictures {
                picture(clip.pictureA, recorded: clip.take.camA != nil)
                if showB { picture(clip.pictureB, recorded: clip.take.camB != nil) }
            }
            VStack(alignment: .leading, spacing: 3) {
                columns
                if cameraSetup {
                    ReportSetupLines(clip: clip, names: names)
                }
            }
        }
        .padding(.vertical, 5)
        .frame(height: cameraSetup ? 90 : 74, alignment: .top)
    }

    private var columns: some View {
        let s = clip.slate
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: "%03d", clip.take.number)).font(.system(size: 14, weight: .bold))
                if s?.rehearsal == true { tag("REHEARSAL", Color.orange) }
                if s?.good == true { tag("★ GOOD", Color(red: 0.75, green: 0.55, blue: 0)) }
                if s?.mos == true { tag("MOS", Color(white: 0.4)) }
            }
            .frame(width: 46, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(s?.numbers ?? "– / – / –")
                    .font(.system(size: 13, weight: .semibold))
                Text([s?.location.rawValue ?? "", s?.timeOfDay.rawValue ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 8))
            }
            .frame(width: 100, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                fileLine(label(clip.take.camA, names.a), clip.take.camA?.lastPathComponent, s?.cameraClipA, s?.timecodeA)
                if showB {
                    fileLine(label(clip.take.camB, names.b), clip.take.camB?.lastPathComponent, s?.cameraClipB, s?.timecodeB)
                }
            }
            .frame(width: 170, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(PDFReport.timecode(clip.duration, fps: clip.fps)).font(.system(size: 9, weight: .semibold, design: .monospaced))
                if let m = clip.take.marks, !m.isEmpty {
                    let spans = m.spans(duration: clip.duration)
                    let lo = spans.first?.lowerBound ?? 0
                    let hi = spans.last?.upperBound ?? clip.duration
                    Text("IN \(clip.timecode(at: lo))").font(.system(size: 8, design: .monospaced))
                    Text("OUT \(clip.timecode(at: hi))").font(.system(size: 8, design: .monospaced))
                    Text("DUR \(PDFReport.timecode(m.totalDuration(duration: clip.duration), fps: clip.fps))\(spans.count > 1 ? " · \(spans.count)×" : "")")
                        .font(.system(size: 8, design: .monospaced))
                }
                if let rec = s?.recordedAt ?? Optional(clip.take.modified) {
                    Text(PDFReport.clockTime(rec)).font(.system(size: 8))
                        .foregroundStyle(Color(white: 0.35))
                }
            }
            .frame(width: 96, alignment: .leading)

            Text(s?.note ?? "")
                .font(.system(size: 9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(5)
        }
    }

    private func picture(_ image: CGImage?, recorded: Bool) -> some View {
        ZStack {
            Rectangle().fill(Color(white: recorded ? 0.9 : 0.96))
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                // Camera switched off for this take (only the other camera recorded).
                Text(recorded ? "—" : "CAM OFF").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color(white: 0.55))
            }
        }
        .frame(width: 104, height: 58.5)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    private func fileLine(_ cam: String, _ file: String?, _ cameraClip: String?, _ timecode: TimecodeRange?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(cam): \(file ?? "— camera off")").font(.system(size: 8, design: .monospaced)).lineLimit(1)
                .foregroundStyle(file == nil ? Color(white: 0.5) : Color.black)
            if let cameraClip, !cameraClip.isEmpty {
                Text("  cam clip \(cameraClip)").font(.system(size: 8, weight: .semibold, design: .monospaced)).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if let timecode {   // camera timecode of the first – last frame
                Text("  TC \(timecode.start.string) – \(timecode.end.string)").font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 7, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .foregroundStyle(Color.white)
            .background(RoundedRectangle(cornerRadius: 2).fill(color))
    }
}

/// A4 portrait row: pictures on the left, details stacked on the right.
private struct ReportRowPortrait: View {
    let clip: ReportClip
    let pictures: Bool
    let showB: Bool
    var names = CameraNames()
    var cameraSetup = false

    var body: some View {
        let s = clip.slate
        HStack(alignment: .top, spacing: 10) {
            if pictures {
                picture(clip.pictureA, recorded: clip.take.camA != nil)
                if showB { picture(clip.pictureB, recorded: clip.take.camB != nil) }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%03d", clip.take.number)).font(.system(size: 13, weight: .bold))
                    Text(s?.numbers ?? "– / – / –")
                        .font(.system(size: 12, weight: .semibold))
                    if s?.rehearsal == true { tag("REHEARSAL", Color.orange) }
                if s?.good == true { tag("★ GOOD", Color(red: 0.75, green: 0.55, blue: 0)) }
                    if s?.mos == true { tag("MOS", Color(white: 0.4)) }
                    Spacer(minLength: 0)
                    Text(([s?.location.rawValue ?? "", s?.timeOfDay.rawValue ?? ""].filter { !$0.isEmpty }
                          + [PDFReport.timecode(clip.duration, fps: clip.fps),
                             PDFReport.clockTime(s?.recordedAt ?? clip.take.modified)])
                            .joined(separator: " · "))
                        .font(.system(size: 8, design: .monospaced))
                }
                if let marks = inOut {
                    Text(marks).font(.system(size: 8, design: .monospaced))
                }
                line(label(clip.take.camA, names.a), clip.take.camA?.lastPathComponent, s?.cameraClipA, s?.timecodeA)
                if showB {
                    line(label(clip.take.camB, names.b), clip.take.camB?.lastPathComponent, s?.cameraClipB, s?.timecodeB)
                }
                if cameraSetup {
                    ReportSetupLines(clip: clip, names: names, lines: 2)
                }
                if let note = s?.note, !note.isEmpty {
                    Text(note).font(.system(size: 8.5)).lineLimit(cameraSetup ? 1 : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
        .frame(height: cameraSetup ? 92 : 78, alignment: .top)
    }

    /// "IN 00:00:08:10 · OUT 00:00:41:22 · DUR 00:00:33:12" (nil without marks)
    private var inOut: String? {
        guard let m = clip.take.marks, !m.isEmpty else { return nil }
        // Every range "IN – OUT", then the length of all together.
        let spans = m.spans(duration: clip.duration)
        let ranges = spans.map { clip.timecode(at: $0.lowerBound) + " – " + clip.timecode(at: $0.upperBound) }
        return (spans.count > 1 ? ranges : ["IN " + clip.timecode(at: spans.first?.lowerBound ?? 0),
                                            "OUT " + clip.timecode(at: spans.first?.upperBound ?? clip.duration)])
            .joined(separator: "  ·  ") + "  ·  DUR " + PDFReport.timecode(m.totalDuration(duration: clip.duration), fps: clip.fps)
    }

    private func picture(_ image: CGImage?, recorded: Bool) -> some View {
        ZStack {
            Rectangle().fill(Color(white: recorded ? 0.9 : 0.96))
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                // Camera switched off for this take (only the other camera recorded).
                Text(recorded ? "—" : "CAM OFF").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color(white: 0.55))
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    private func line(_ cam: String, _ file: String?, _ cameraClip: String?, _ timecode: TimecodeRange?) -> some View {
        HStack(spacing: 8) {
            Text("\(cam): \(file ?? "— camera off")").lineLimit(1)
                .foregroundStyle(file == nil ? Color(white: 0.5) : Color.black)
            if let cameraClip, !cameraClip.isEmpty {
                Text("cam clip \(cameraClip)").fontWeight(.semibold).lineLimit(1)
            }
            if let timecode {
                Text("TC \(timecode.start.string) – \(timecode.end.string)").fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .font(.system(size: 8, design: .monospaced))
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 7, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .foregroundStyle(Color.white)
            .background(RoundedRectangle(cornerRadius: 2).fill(color))
    }
}

/// "A  Lens 32mm · Stop T2.8 · Distance 3.2 m · Height 1.40 m · Tilt −5°" – one line per camera with a setup.
private struct ReportSetupLines: View {
    let clip: ReportClip
    var names = CameraNames()
    /// Portrait pages are narrower – a long setup wraps to a second line.
    var lines = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(CameraRole.allCases, id: \.self) { role in
                if let setup = clip.slate?.setup(role), !setup.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(label(role == .a ? clip.take.camA : clip.take.camB, names.name(role)))
                            .font(.system(size: 7.5, weight: .bold))
                            .padding(.horizontal, 3)
                            .background(RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.88)))
                        Text(setup.summary).font(.system(size: 8)).lineLimit(lines)
                    }
                }
            }
        }
    }
}

// MARK: - Export sheet

struct ExportPDFSheet: View {
    @ObservedObject var library: TakeLibrary
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var day: String = "*"          // "*" = all days
    @State private var includePictures = true
    @State private var onlyGood = false
    @State private var portrait = false
    @AppStorage("reportCameraSetup") private var includeSetup = true
    @State private var working = false
    @State private var error: String?

    private var days: [String] { PDFReport.days(in: library.takes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export clip report (PDF)").font(.title2.weight(.bold))
            Form {
                Picker("Shooting days", selection: $day) {
                    Text("All days").tag("*")
                    ForEach(days, id: \.self) { d in
                        Text(d.isEmpty ? "No shooting day" : "Day \(d)").tag(d)
                    }
                }
                Picker("Orientation", selection: $portrait) {
                    Text("Landscape").tag(false)
                    Text("Portrait").tag(true)
                }
                .pickerStyle(.segmented)
                Toggle("Include pictures (middle of each clip)", isOn: $includePictures)
                Toggle("Only good takes (★)", isOn: $onlyGood)
                Toggle("Camera settings (lens, stop, distance, height, tilt …)", isOn: $includeSetup)
                    .disabled(!selectedHaveSetup)
                LabeledContent("Clips") {
                    Text("\(selectedCount) clip\(selectedCount == 1 ? "" : "s") · \(previewOptions.rowsPerPage) per page")
                }
            }
            .formStyle(.grouped)
            .controlSize(.large)

            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if working {
                    ProgressView().controlSize(.small)
                    Text("Creating PDF…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Export…") { export() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(working || selectedCount == 0)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 560)
    }

    private var selectedTakes: [Take] {
        library.takes.filter { (day == "*" || $0.shootingDay == day) && (!onlyGood || $0.slate?.good == true) }
    }

    private var selectedCount: Int { selectedTakes.count }

    /// Some selected clip has a camera setup filled in.
    private var selectedHaveSetup: Bool {
        selectedTakes.contains { $0.slate.map { !$0.setupA.isEmpty || !$0.setupB.isEmpty } ?? false }
    }

    private var previewOptions: ReportOptions {
        ReportOptions(shootingDay: day == "*" ? nil : day, includePictures: includePictures,
                      onlyGoodTakes: onlyGood, portrait: portrait, cameraNames: settings.cameraNames,
                      cameraSetup: includeSetup && selectedHaveSetup)
    }

    private func export() {
        let production = settings.slate.production
        let dayPart = day == "*" ? "All days" : (day.isEmpty ? "No day" : "Day \(day)")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.directoryURL = library.folder ?? settings.recordFolderURL
        panel.nameFieldStringValue = "\(production.isEmpty ? "Clips" : ProjectStore.folderName(for: production)) – \(dayPart).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let options = previewOptions
        let takes = library.takes
        working = true
        error = nil
        Task { @MainActor in
            let clips = await PDFReport.prepare(takes: takes, options: options)
            do {
                try PDFReport.write(clips: clips, production: production, options: options, to: url)
                working = false
                NSWorkspace.shared.open(url)
                dismiss()
            } catch {
                working = false
                self.error = "Could not write the PDF: \(error.localizedDescription)"
            }
        }
    }
}

/// Camera name a file was recorded with (B007_… stays "B" after renaming camera B to C).
private func label(_ file: URL?, _ current: String) -> String {
    file.flatMap { TakeNaming.cameraName(in: $0.lastPathComponent) } ?? current
}
