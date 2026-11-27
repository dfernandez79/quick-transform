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
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored var onChange: ((Config) -> Void)?
    @ObservationIgnored var onExternalError: ((String) -> Void)?

    init(file: ConfigFile = .default) {
        self.file = file
        do {
            config = try file.loadOrSeed()
            lastWritten = try? Data(contentsOf: file.url)
        } catch {
            config = .starter
            loadError = error.localizedDescription
        }
    }

    var commands: [Command] { config.commands }
    var settings: AppSettings { config.settings }

    /// Applies a change and saves it shortly after (edits arrive per keystroke).
    func update(_ change: (inout Config) -> Void) {
        var next = config
        change(&next)
        guard next != config else { return }
        config = next
        onChange?(config)
        scheduleSave()
    }

    func updateCommand(_ command: Command) {
        update { c in
            if let i = c.commands.firstIndex(where: { $0.id == command.id }) { c.commands[i] = command }
        }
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
            try FileManager.default.createDirectory(at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file.url, options: .atomic)
        } catch {
            onExternalError?("Could not save config.json: \(error.localizedDescription)")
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

    /// Watches the directory, since atomic saves replace the file's inode.
    func startWatching() {
        let dir = file.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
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
        watcher = source
    }
}
