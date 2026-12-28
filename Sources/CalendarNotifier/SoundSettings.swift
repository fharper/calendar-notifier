import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the Settings window shows and changes: the default sound, each calendar's sound, the added sound files.
@MainActor
final class SoundSettingsModel: ObservableObject {
    struct Row: Identifiable, Equatable {
        let account: String
        let calendarID: String
        let name: String
        var id: String { Sounds.key(account: account, calendarID: calendarID) }
    }

    @Published var builtIn: [String] = []
    @Published var custom: [String] = []
    @Published var defaultID = SoundChoice.macOSDefault.id
    @Published var overrides: [String: String] = [:]
    @Published var rows: [Row] = []
    @Published var message: String?
    /// Called after a sound choice changes, to update the notifications already scheduled.
    var onChange: () -> Void = {}
    private var player: NSSound?

    var accounts: [String] {
        rows.map(\.account).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Every calendar that gets notifications, main calendar first, the way the menu lists them.
    func reload() {
        builtIn = Sounds.builtIn
        custom = Sounds.custom
        defaultID = Settings.defaultSound
        overrides = Settings.calendarSounds
        rows = Settings.accounts.flatMap { account in
            account.calendars
                .filter { account.selected.contains($0.id) }
                .sorted {
                    ($0.primary == true ? 0 : 1, $0.name.lowercased()) < (
                        $1.primary == true ? 0 : 1, $1.name.lowercased()
                    )
                }
                .map { Row(account: account.email, calendarID: $0.id, name: $0.name) }
        }
        message = nil
    }

    func setDefault(_ id: String) {
        guard id != defaultID else { return }
        defaultID = id
        Settings.defaultSound = id
        onChange()
    }

    /// An empty id means the calendar uses the default sound.
    func setSound(_ id: String, for row: Row) {
        guard id != (overrides[row.id] ?? "") else { return }
        overrides[row.id] = id.isEmpty ? nil : id
        Settings.calendarSounds = overrides
        onChange()
    }

    private func playableURL(_ id: String) -> URL? {
        let choice = SoundChoice(id: id)
        return choice == .macOSDefault ? Sounds.macOSDefaultFile : Sounds.url(of: choice)
    }

    func canPlay(_ id: String) -> Bool { playableURL(id) != nil }

    func play(_ id: String) {
        player?.stop()
        guard let url = playableURL(id) else { return }
        player = NSSound(contentsOf: url, byReference: true)
        player?.play()
    }

    func addFile() {
        guard let folder = Sounds.folder else {
            message = SoundError.noFolder.description
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.aiff, .wav, UTType(filenameExtension: "caf") ?? .audio]
        panel.allowsMultipleSelection = false
        panel.message =
            "AIFF, WAV or CAF, under 30 seconds. The app keeps a copy, your file stays where it is."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let added = try Sounds.add(url, to: folder, builtIn: builtIn)
            custom = Sounds.custom
            message = "Added \(added.name). Pick it in any list above."
            // Replacing a file under the same name can change what a calendar plays.
            onChange()
        } catch {
            message = "\(error)"
        }
    }
}

struct SoundSettingsView: View {
    @ObservedObject var model: SoundSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Default sound") {
                Grid(alignment: .leading, verticalSpacing: 8) {
                    soundRow(
                        "Calendars set to Use default",
                        selection: Binding(get: { model.defaultID }, set: { model.setDefault($0) }),
                        useDefault: false, playing: model.defaultID)
                }
                .padding(6)
            }
            ForEach(model.accounts, id: \.self) { account in
                GroupBox(account) {
                    Grid(alignment: .leading, verticalSpacing: 8) {
                        ForEach(model.rows.filter { $0.account == account }) { row in
                            soundRow(
                                row.name,
                                selection: Binding(
                                    get: { model.overrides[row.id] ?? "" },
                                    set: { model.setSound($0, for: row) }),
                                useDefault: true,
                                playing: model.overrides[row.id] ?? model.defaultID)
                        }
                    }
                    .padding(6)
                }
            }
            if model.rows.isEmpty {
                Text(
                    "No calendar gets notifications yet. Pick calendars in the menu, under each account."
                )
                .foregroundStyle(.secondary)
            }
            HStack {
                Button("Add Sound File…") { model.addFile() }
                Text("AIFF, WAV or CAF, under 30 seconds").foregroundStyle(.secondary)
            }
            if let message = model.message {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// A name, its sound list and a Play button, lined up the same way in every box.
    private func soundRow(
        _ name: String, selection: Binding<String>, useDefault: Bool, playing: String
    ) -> some View {
        GridRow {
            Text(name).lineLimit(1).truncationMode(.middle).frame(
                maxWidth: .infinity, alignment: .leading)
            picker(selection: selection, useDefault: useDefault)
            playButton(playing)
        }
    }

    private func picker(selection: Binding<String>, useDefault: Bool) -> some View {
        Picker("Sound", selection: selection) {
            if useDefault {
                Text("Use default (\(SoundChoice(id: model.defaultID).name))").tag("")
                Divider()
            }
            Text(SoundChoice.macOSDefault.name).tag(SoundChoice.macOSDefault.id)
            Text(SoundChoice.none.name).tag(SoundChoice.none.id)
            Divider()
            ForEach(model.builtIn, id: \.self) { Text($0).tag(SoundChoice.builtIn($0).id) }
            if !model.custom.isEmpty {
                Divider()
                ForEach(model.custom, id: \.self) {
                    Text(SoundChoice.custom($0).name).tag(SoundChoice.custom($0).id)
                }
            }
        }
        .labelsHidden()
        .frame(width: 200, alignment: .leading)
    }

    /// macOS's default sound and None have no file to play, so their button is off.
    private func playButton(_ id: String) -> some View {
        Button {
            model.play(id)
        } label: {
            Image(systemName: "play.fill")
        }
        .buttonStyle(.borderless)
        .disabled(!model.canPlay(id))
        .help("Play this sound")
    }
}

/// The Settings window, made once and shown again from the menu.
@MainActor
final class SettingsWindow {
    let model = SoundSettingsModel()
    private var window: NSWindow?

    func show() {
        model.reload()
        if window == nil {
            let controller = NSHostingController(rootView: SoundSettingsView(model: model))
            controller.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: controller)
            window.title = "Calendar Notifier Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
