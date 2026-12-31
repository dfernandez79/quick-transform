import Foundation
import Observation
import QuickTransformCore

/// The single source of truth for commands and settings: config.json (design
/// §6.1, §7.2). Settings edits save to the file; external edits to the file
/// are picked up by a directory watcher.
@MainActor
@Observable
final class ConfigStore {
    private(set) var config: Config
    /// The last error reading the file, shown in Settings.
    private(set) var loadError: String?

    let file: ConfigFile
    /// This Mac's state and debug overrides, kept out of config.json.
    let local: LocalState
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var watchers: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var onChange: ((Config) -> Void)?
    @ObservationIgnored var onExternalError: ((String) -> Void)?

    init(file: ConfigFile = .default, local: LocalState) {
        self.file = file
        self.local = local
        let isNew = !FileManager.default.fileExists(atPath: file.url.path)
        do {
            config = try file.loadOrSeed()
            if isNew { local.approvals.approveStarterCommands() }
            lastWritten = try? Data(contentsOf: file.url)
        } catch {
            config = .starter
            loadError = error.localizedDescription
        }
    }

    var commands: [Command] { config.commands }
    /// What runs use: config.json's settings plus this Mac's debug overrides.
    var settings: AppSettings { local.effective(config.settings) }
    /// Exactly what config.json holds. Settings UI edits this.
    var fileSettings: AppSettings { config.settings }

    /// Applies a change and saves it shortly after (edits arrive per keystroke).
    func update(_ change: (inout Config) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        var approvals = local.approvals
        approvals.commandsEdited(from: config.commands, to: next.commands)
        if approvals != local.approvals { local.approvals = approvals }
        config = next
        onChange?(config)
        scheduleSave()
    }

    func isApproved(_ command: Command) -> Bool { local.approvals.isApproved(command) }

    func updateCommand(_ command: Command) {
        update { c in
            if let i = c.commands.firstIndex(where: { $0.id == command.id }) { c.commands[i] = command }
        }
    }

    /// Drag in Edit Commands. It can change a global shortcut, so it can be undone.
    func moveCommand(_ id: UUID, to combo: KeyCombo?, before: UUID?, undoManager: UndoManager?) {
        let old = placements
        update { CommandGroups.move(id, to: combo, before: before, in: &$0.commands) }
        registerPlacementUndo(old, undoManager)
    }

    func deleteCommand(_ id: UUID, undoManager: UndoManager?) {
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return }
        let command = commands[index]
        update { $0.commands.remove(at: index) }
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                store.update { $0.commands.insert(command, at: min(index, $0.commands.count)) }
            }
        }
        undoManager?.setActionName("Delete Command")
    }

    private struct Placement: Equatable {
        var shortcut: KeyCombo?
        var order: Int
    }

    private var placements: [UUID: Placement] {
        Dictionary(commands.map { ($0.id, Placement(shortcut: $0.shortcut, order: $0.order)) }, uniquingKeysWith: { a, _ in a })
    }

    /// Restores shortcuts and order only, so other edits made since are kept.
    private func registerPlacementUndo(_ old: [UUID: Placement], _ undoManager: UndoManager?) {
        guard let undoManager, placements != old else { return }
        undoManager.registerUndo(withTarget: self) { [weak undoManager] store in
            MainActor.assumeIsolated {
                let current = store.placements
                store.update { config in
                    for i in config.commands.indices {
                        guard let placement = old[config.commands[i].id] else { continue }
                        config.commands[i].shortcut = placement.shortcut
                        config.commands[i].order = placement.order
                    }
                }
                store.registerPlacementUndo(current, undoManager) // redo
            }
        }
        undoManager.setActionName("Move Command")
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        // Don't overwrite a file we failed to parse; the user may be mid-edit.
        guard loadError == nil else { return }
        do {
            let data = try file.codec.encode(config)
            lastWritten = data
            try file.write(data) // follows a symlink instead of replacing it
        } catch {
            onExternalError?("Couldn’t save config.json: \(error.localizedDescription)")
        }
    }

    func reloadFromDisk() {
        guard let data = try? Data(contentsOf: file.url), data != lastWritten else { return }
        do {
            let next = try file.codec.decode(data)
            lastWritten = data
            loadError = nil
            if next != config {
                config = next
                onChange?(config)
            }
        } catch {
            loadError = error.localizedDescription
            onExternalError?(error.localizedDescription)
        }
    }

    /// Watches the file's directory, since atomic saves replace the file's
    /// inode. When config.json is a symlink, also watches the target's
    /// directory, so edits made in the dotfiles repo are picked up.
    func startWatching() {
        let dirs = Set([file.url.deletingLastPathComponent().path, file.writeURL.deletingLastPathComponent().path])
        for dir in dirs { watch(dir) }
    }

    private func watch(_ dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // Editors write in several steps; settle first.
                _ = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    self?.reloadFromDisk()
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchers.append(source)
    }
}
