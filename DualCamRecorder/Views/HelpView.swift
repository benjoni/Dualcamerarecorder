//
//  HelpView.swift
//  DualCamRecorder
//
//  Help window (Help menu / toolbar, ⌘?): all keyboard shortcuts, badges and symbols, monitor output, file names.
//

import SwiftUI

struct HelpView: View {
    var body: some View {
        ScrollView {
            Self.content
        }
        .frame(minWidth: 640, idealWidth: 720, minHeight: 520, idealHeight: 760)
    }

    /// Everything the window shows (also drawn by the debug snapshot).
    static var content: some View { HelpView().sections }

    private var sections: some View {
            VStack(alignment: .leading, spacing: 22) {
                Text("Benjoni Video Assist Help").font(.largeTitle.weight(.bold))

                section("General") {
                    key("⌘N", "New project (project list)")
                    key("⌥⌘,", "Project settings – inputs, camera list, monitor output, codec, audio, backup")
                    key("⌘,", "App settings – projects location, live view on phones, DeckLink devices")
                    key("⇧⌘W", "Waveform over the pictures")
                    key("⌘F", "Screens only / show all controls (a low window also gets a compact Record tab by itself)")
                    key("R  P  E", "Record / Playback / Edit (not while typing in a field; on the Record tab R is REC / STOP, S is REHEARSAL)")
                    key("⌘1 … ⌘4", "Record / Playback / Edit / Overlay")
                    key("⌘?", "This help")
                }

                section("Record") {
                    key("R  (⌘R)", "REC / STOP (not while typing in a field)")
                    key("S  (⇧⌘R)", "REHEARSAL / STOP (not while typing in a field)")
                    key("I  O  (⌘I  ⌘O)", "IN / OUT at the current take time (while recording)")
                    key("⌥1  ⌥2", "Camera A / B on or off – not while recording; the other camera records alone")
                    key("1  2", "Live edit: cut to camera A / B (also the buttons 1 and 2 next to IN / OUT; not while typing in a field)")
                    term("LIVE EDIT", "Button next to IN / OUT (both cameras on): cut between the cameras while recording with 1 and 2 – also before REC to choose the camera the take starts with. The camera in the cut has a green frame and ▶ CUT 1 / 2, also on the Blackmagic monitor. After STOP the cut is a new sequence in Edit (“Live edit · Clip 014 · …”), shown at once. Both recordings and Playback stay as they are. Two presses within 0.2 s count as one cut (the second one). Cannot be switched on or off while recording")
                    term("A · Venice ▾", "Menu above each picture: which camera of the project's camera list is on this input. Its name starts the file names (C → C007_…); the camera the other input uses is not offered")
                    term("Camera list", "Project settings: name + model of every camera (A Venice, B Venice, C Ronin 4D …). Add camera / ⊖ removes; renaming a camera renames the input using it")
                    term("Flip  Flop", "Buttons above each picture: Flip turns the picture upside down (camera mounted upside down), Flop mirrors it left ↔ right (shot through a mirror); both = turned by 180°. The screen, monitor, phones and the recorded file are turned; yellow FLIP / FLOP on the picture. Saved in the project, locked while recording")
                    term("Mask", "Button above each picture (Record): bars cropping the picture to 1.85, 2:1, 2.35 or a custom ratio (e.g. 1.33, 2.39), with opacity (100 % = black, less = the picture under them darkened). Per camera, saved in the project. Recorded into the file and shown on the monitor and the phones – Playback and Edit show the clip as recorded")
                    term("LUT", "Button above each picture on the Record tab: put the picture through a LUT – pick one of the imported LUTs or Off. Import LUTs… takes several .cube files at once (3D or 1D, from DaVinci Resolve or the camera maker); you can also drop them on the list. Per camera, saved in the project. Recorded into the file (also on the waveform, the monitor and the phones), so Playback and Edit show the clip with it; cannot be changed while recording. Off records the picture as the camera sends it")
                    term("Timecode", "The camera's timecode from the SDI signal (RP188 / VITC) – bottom right of the picture. Written into the recorded file as its timecode track (editors find the source timecode), TC IN – OUT in Playback, CSV and the PDF report. Under the timer: whether the timecode of both cameras is in sync")
                    term("CAM REC  CAM STBY", "The camera itself is recording / standing – from the record flag it sends (Blackmagic cameras: in the timecode user bits – Project settings → \"Blackmagic\"), or from a running Rec Run timecode. Orange warning when the app records and the camera does not, or the other way round. Project settings → Record with the camera: REC / STOP of the camera starts and stops the app")
                    term("Time axis", "Under the timer while recording: the take so far (grey) with its IN–OUT ranges in yellow – the red line is now. The same ranges come with the clip to Playback")
                    term("Monitor sound", "Next to LIVE EDIT (when the Blackmagic monitor is on): the live sound in the monitor output – on / off and volume. It is the sound as it is recorded: the audio interface when it is used, else camera A's SDI sound")
                    term("Waveform", "⇧⌘W: measures the camera's signal before the LUT and the mask – the LUT changes the look on the screen, not the waveform")
                    term("Camera Settings", "Button next to Slate: fields of camera A on the left and camera B on the right of the slate. A bare number gets its unit when you leave the field (or ↵ / REC): Lens 32 → 32mm, Stop 2.8 → T2.8, Distance / Height 3.2 → 3.2 m, Tilt / Shutter 180 → 180°, WB 5600 → 5600K. Text with its own unit (AWB, 1/50, 10 ft) stays; ISO and Filter are not changed")
                }

                section("Playback") {
                    key("Space", "Play / pause")
                    key("←  →", "One frame back / forward")
                    key("↑  ↓", "Previous / next clip (also ⌘←  ⌘→)")
                    key("I  O", "Set IN / OUT at the current frame")
                    key("⌘L", "Show / hide the clip list")
                    key("⇧A  ⇧B", "Add IN → OUT of camera A / B to the edit (no IN / OUT: whole clip)")
                    key("⇧⌘P", "Export PDF clip report – IN / OUT and every camera's first – last frame in the camera's timecode (when the camera sends one)")
                    key("1  2", "Live edit: cut to camera A / B while the clip plays")
                    term("Time axis", "Under the slider: the clip with its IN–OUT ranges in yellow – as set while recording or here – and the red playhead. Click or drag on it to jump")
                    term("LIVE EDIT", "Next to Speed (clip with both cameras): cut the clip while it plays with 1 and 2 (or the buttons) – before Play they choose the camera it starts with. Every playing with at least one cut (Play → Pause, OUT, the end or a jump) becomes a new sequence in Edit with just the part played; the clip stays as it is. The camera in the cut has a green frame, also on the Blackmagic monitor")
                    term("Monitor  CLIP | LIVE", "Left, when the Blackmagic monitor is on: CLIP sends the clip played here to the monitor; LIVE keeps the live cameras on the monitor while you watch the clip on the Mac. Sound: on / off and volume of the monitor's sound (the clip's – the camera you hear, Audio A else B – or with LIVE the live sound)")
                }

                section("Edit") {
                    key("+  ↵", "Clip list: add the clip of this camera to the end (IN → OUT, or the whole clip); also double-click")
                    key("⌘L", "Show / hide the clip list")
                    key("⌘K", "Show / hide the sequences (several cut passages)")
                    key("⌥⌘N", "New sequence")
                    key("Space", "Play / pause the whole edit – also when the clip list or the sequences have the keyboard focus")
                    key("←  →", "One frame back / forward")
                    key("↑  ↓", "Start of this or previous piece / next piece")
                    key("⌥←  ⌥→", "Move the selected piece earlier / later (or drag it)")
                    key("⌫", "Remove the selected piece – the recording stays")
                    key("⌘Z", "Undo the last change")
                    term("Edges", "Drag the left / right edge of a piece to move its IN / OUT. The left edge follows the mouse and the pieces after it close up when you let go; the picture shows the exact frame at the edge you drag (the new first / last frame)")
                    term("⇧ Edges", "Hold Shift and drag the edge between two pieces to move the cut: one piece gets longer, the other shorter by the same time, the length of the edit stays. The picture shows the frame at the edge you grabbed – the last one of the left piece or the first one of the right piece. It stops where one of the clips ends")
                    term("Delete clip", "Playback: right-click the clip in the clip list → Move to Trash… – both camera files, the slate and IN / OUT go to the Trash (they can be put back). The confirmation names the sequences that use the clip")
                    term("Playhead", "Click or drag on the ruler above the pieces (or on the empty part of the timeline) – the playhead follows the mouse; drag it by its red handle on the ruler, also over the pieces. Its line over the pieces does not catch the mouse, so the edges of a piece can always be grabbed")
                    term("Sequences", "Right side: several cut passages – New starts an empty one; a take cut with LIVE EDIT adds its own. Click shows it on the timeline, double-click renames, right-click: Rename / Duplicate / Delete (the last one is only cleared). Clips are added to the sequence shown; Undo works within it")
                    term("Export MOV…", "The sequence shown, file name <project>_<sequence>.mov; “Clip info in picture” burns in clip and camera")
                    term("EDIT.JSON", "The edit – all sequences – saved in the project folder")
                }

                section("Projects and license") {
                    term("Edit…  Open", "Project list: Edit… changes name, director, DoP and notes and has Show in Finder and Remove from list… (asks first; the folder and its clips stay on the disk – open it again with Open folder as project…). Open or double-click opens the project")
                    #if APPSTORE
                    term("License…", "Benjoni Video Assist menu: Buy Lifetime License (once, with your Apple Account – for all your Macs, never expires), Restore Purchases, and Import License… for a .dcrlicense file (or drop the file on the window). Without a license everything works for \(License.trialDays) days from the first launch, with the Benjoni Video Assist logo in the picture – screen, monitor, phones and the recording; then REC needs a license (the cameras still show live)")
                    #else
                    term("License…", "Benjoni Video Assist menu: the ID of this Mac, Buy a License… (the shop on the website, with this ID filled in) and Import License… for the .dcrlicense file that comes by e-mail (or drop the file on the window). A license is for one Mac and never expires. Without a license everything works for \(License.trialDays) days from the first launch, with the Benjoni Video Assist logo in the picture – screen, monitor, phones and the recording; then REC needs a license (the cameras still show live)")
                    term("Check for Updates…", "Benjoni Video Assist menu: is there a newer version on the website? The app also looks once a day (App settings → Updates) and shows what is new with Download – never while recording. Replace the app with the downloaded one; the license and the projects stay")
                    #endif
                    term("New license", "A license for the next period replaces the installed one; a license that ends earlier than the installed one (e.g. last month's file) is refused and the installed one stays")
                }

                section("Live view on phones") {
                    term("dualcam.local", "App settings (⌘,): the address and QR code for phones on the same Wi-Fi. The name stays the same when the router gives the Mac a new IP address. Needs Local Network access for Benjoni Video Assist (macOS asks once); otherwise the Mac's own name (Mac-mini.local) is used")
                    term("IP address", "QR code › IP address: for phones that cannot open .local names (some Android phones)")
                }

                section("Overlay") {
                    term("Overlay", "One frame of a recorded clip with a live camera on top – to line up a new take with an earlier one. Click a clip on the left (it starts at its IN mark); Live picks the camera")
                    key("←  →", "Clip one frame back / forward (also the slider, IN / OUT buttons)")
                    key("↑  ↓", "Mix: opacity of the live camera ± 10 % (0 = only the clip, 100 = only live)")
                    term("Mix", "Live over the clip with the opacity")
                    term("Difference", "Black where live and clip are the same – everything that moved lights up")
                    term("Wipe", "Clip left, live right – drag the yellow line on the picture")
                    term("Monitor", "On the Overlay tab the Blackmagic monitor shows the overlay (full picture)")
                    term("Demo pictures", "Top of the clip list: try the overlay without cameras – a wide shot as the clip, a close-up instead of the live camera")
                    key("⌘L", "Show / hide the clip list")
                }

                section("Recording disk") {
                    sign(Label("Recording disk disconnected", systemImage: "externaldrive.badge.xmark").foregroundStyle(.red).fontWeight(.bold),
                         "The disk was pulled out or ejected during a take: the take stops at once. What reached the disk plays (up to about 2 s before); slate and IN/OUT are saved in Movies › Benjoni Video Assist Rescue – copy them to the clips")
                    sign(Label("Disk too slow", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fontWeight(.bold),
                         "Under the pictures: the disk cannot save the frames in time (frames are lost). After STOP it stays as “Last take: …” until the next REC. Use a faster disk (SSD), ProRes 422 LT or H.265")
                }

                section("Badges and symbols") {
                    sign(Badge(text: "● REC", color: .red), "Camera is recording (red frame around the picture)")
                    sign(Badge(text: "▶ CUT 1", color: .liveCut), "Live edit: this camera is in the cut (green frame around the picture, also on the Blackmagic monitor)")
                    sign(Badge(text: "● REHEARSAL", color: .orange), "Rehearsal (S, ⇧⌘R): only the app records, the cameras do not – the take is marked Rehearsal, the take number and camera clips stay")
                    sign(Badge(text: "Unassigned", color: .gray), "No input chosen for this camera – Project settings (the screen shows the BENJONI logo)")
                    sign(Badge(text: "No signal", color: .orange), "Input chosen, but no picture is coming in – the screen shows the BENJONI logo")
                    sign(onOff, "Camera on / off – click the title (⌥1 / ⌥2)")
                    sign(Text("Only B records").foregroundStyle(.orange), "One camera is switched off")
                    sign(Badge(text: "LATEST", color: .blue), "The newest clip")
                    sign(Image(systemName: "star.fill").foregroundStyle(.yellow), "Good take")
                    sign(Image(systemName: "flag.fill").foregroundStyle(.yellow), "Clip has IN / OUT")
                    sign(HStack(spacing: 6) { Text("A").foregroundStyle(.green); Text("–") }, "Clip list: file of camera A exists, camera B was off")
                    sign(Text("MOS").fontWeight(.semibold), "Slate mark “without sound” – sound is still recorded (Audio Off in Project settings)")
                    sign(Text("INT / EXT · DAY / NIGHT").fontWeight(.semibold), "Slate marks for the clip log and the PDF report")
                    sign(Label("Camera Settings", systemImage: "camera.aperture"), "Record (next to Slate): camera settings of both cameras beside the slate – lens, stop, distance, height, tilt, filter, ISO, shutter, WB. Kept for the next takes, saved with every clip, in the PDF report")
                }

                section("Monitor output (Blackmagic monitor)") {
                    term("Project settings", "“Send the picture to a Blackmagic monitor” – on / off. The first device with a video output is used (UltraStudio Monitor 3G); UltraStudio Recorder 3G has no output")
                    sign(Label("Monitor A|C", systemImage: "display"), "Toolbar (only when the output is on): what goes to the monitor – camera A, camera C, both side by side or both stacked for a monitor turned to portrait; Playback CLIP / LIVE and the sound switches; the output state (“Sending 1080p25 with sound”)")
                    sign(Label("Monitor", systemImage: "exclamationmark.triangle"), "Output problem – monitor not connected, or it cannot show the cameras' format")
                    term("Record", "Live picture of the chosen camera(s); with LIVE EDIT the camera in the cut has a green frame. On top the slate (day, scene, shot, take); under each camera its info and the camera's own timecode")
                    term("Playback", "The clip being played with its slate (paused: the last frame stays) – or the live cameras (Monitor LIVE)")
                    term("Monitor turned to portrait", "Both stacked – A above B, each with its info bar; the picture goes out turned so it stands upright")
                    term("Sound", "The output also carries sound: the live sound (Record: Monitor sound) and the clip's (Playback: Sound). Each has on / off and a volume; the menu has the switches too")
                    term("Edit", "The cut – always one full picture, the camera choice is not used")
                    term("Picture", "Full frame in the cameras' format (e.g. 1080p25, 8-bit 4:2:2) – no buttons or waveform; only the slate line, the info bars and the live edit frame")
                }

                section("Numbers") {
                    term("Dropped in / write", "Shown under the picture only when frames were lost (red), with Captured / Written: the camera input lost frames, or the disk could not save them in time (also the orange “Disk too slow”)")
                    term("Start offset B−A", "After STOP: how much later camera B started than camera A, in milliseconds")
                    term("A/B out of sync", "Playback: the two clips drifted apart by more than one frame")
                    term("Frame rates differ", "Red bar above the pictures (with a sound): the two cameras send different frame rates, e.g. 25p and 24p – set them to the same, otherwise the clips drift apart")
                    term("IN · OUT · DUR", "Marked points and the length between them. Several ranges: IN starts a range, OUT closes it, the next IN starts another one; Loop IN/OUT plays only these ranges, one after another")
                    term("Loop  NO · IN/OUT · CLIP", "Playback: play once / repeat IN → OUT / repeat the whole clip")
                    term("Recording time left", "Estimate from the free disk space and the current codec")
                }

                section("Files") {
                    term("A005_S12_SH3_T07.MOV", "Camera name A · clip 005 · scene 12 · shot 3 · take 07")
                    term("A005_E3_S12_SH3_T07.MOV", "With episodes (Project settings → Slate): episode 3 first")
                    term("E3 S12 SH3 T7", "Clip search: exact episode, scene, shot, take – any of them can be left out")
                    term("C005_SLATE.JSON", "Slate of clip 005 (scene, shot, take, good, MOS, note …)")
                    term("C005_MARKS.JSON", "IN / OUT of clip 005")
                    term("CLIPLOG.CSV", "All clips of the project in one table (opens in Excel / Numbers)")
                    term("PROJECT.JSON", "Project details, its settings (camera list, monitor output …) and the last slate")
                    term("EDIT.JSON", "All edit sequences of the project and the one shown")
                    term("<project>_<sequence>.mov", "Exported edit for the director (H.264 1080p)")
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var onOff: some View {
        HStack(spacing: 6) {
            Text("ON").font(.caption.weight(.heavy)).foregroundStyle(.green)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.green, lineWidth: 1))
            Text("OFF").font(.caption.weight(.heavy)).foregroundStyle(.red)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.red, lineWidth: 1))
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                content()
            }
        }
    }

    private func key(_ keys: String, _ text: String) -> some View {
        GridRow {
            Text(keys)
                .font(.body.monospaced().weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.gray.opacity(0.2)))
                .frame(minWidth: 130, alignment: .leading)
            Text(text)
        }
    }

    private func sign<Symbol: View>(_ symbol: Symbol, _ text: String) -> some View {
        GridRow {
            symbol.frame(minWidth: 130, alignment: .leading)
            Text(text)
        }
    }

    private func term(_ name: String, _ text: String) -> some View {
        GridRow {
            Text(name).font(.body.monospaced()).frame(minWidth: 130, alignment: .leading)
            Text(text)
        }
    }
}
