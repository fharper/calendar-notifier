import AVFoundation
import Foundation
import UserNotifications

/// A notification sound: macOS's default, none, a macOS sound built into the app, or a sound file added in Settings.
enum SoundChoice: Hashable {
    case macOSDefault
    case none
    /// Base name of a sound build.sh copies into the app, like "Glass".
    case builtIn(String)
    /// File name in the app's sounds folder, like "Gong.caf".
    case custom(String)

    init(id: String) {
        if id == "none" {
            self = .none
        } else if id.hasPrefix("builtin:") {
            self = .builtIn(String(id.dropFirst("builtin:".count)))
        } else if id.hasPrefix("custom:") {
            self = .custom(String(id.dropFirst("custom:".count)))
        } else {
            self = .macOSDefault
        }
    }

    /// How the choice is stored in the app's defaults.
    var id: String {
        switch self {
        case .macOSDefault: return "default"
        case .none: return "none"
        case .builtIn(let name): return "builtin:\(name)"
        case .custom(let file): return "custom:\(file)"
        }
    }

    var name: String {
        switch self {
        case .macOSDefault: return "macOS default"
        case .none: return "None"
        case .builtIn(let name): return name
        case .custom(let file): return (file as NSString).deletingPathExtension
        }
    }
}

enum SoundError: Error, CustomStringConvertible {
    case noFolder
    case unreadable
    case format
    case tooLong(Double)

    var description: String {
        switch self {
        case .noFolder:
            return
                "Sound files need the app built with a developer certificate, for its app group folder."
        case .unreadable: return "That file isn't a sound macOS can read."
        case .format:
            return
                "macOS only plays uncompressed (Linear PCM), IMA4, µLaw or aLaw sounds in notifications. This file is compressed."
        case .tooLong(let seconds):
            return
                "The sound lasts \(Int(seconds.rounded())) seconds. macOS plays its default sound instead of anything 30 seconds or longer."
        }
    }
}

/// Where the sounds come from and which one each calendar's notifications play.
/// macOS finds a notification sound by file name in the app group folder, then in the app itself.
/// https://developer.apple.com/documentation/usernotifications/unnotificationsound
enum Sounds {
    static let fileTypes = ["aif", "aiff", "caf", "wav"]

    /// The macOS sounds build.sh copied into the app, A to Z.
    static var builtIn: [String] {
        (Bundle.main.urls(forResourcesWithExtension: "aiff", subdirectory: nil) ?? [])
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The app group folder that keeps the sound files added in Settings. Nil when the build has no app group.
    static var folder: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String,
            let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return container.appendingPathComponent("Library/Sounds", isDirectory: true)
    }

    /// The sound files added in Settings, A to Z.
    static var custom: [String] {
        guard let folder,
            let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return [] }
        return files.filter { fileTypes.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func url(of choice: SoundChoice) -> URL? {
        switch choice {
        case .builtIn(let name):
            return Bundle.main.url(forResource: name, withExtension: "aiff")
        case .custom(let file):
            guard let url = folder?.appendingPathComponent(file),
                FileManager.default.fileExists(atPath: url.path)
            else { return nil }
            return url
        case .macOSDefault, .none:
            return nil
        }
    }

    /// The file macOS plays for its default notification sound. Apple has no API for it, so this asks
    /// ToneLibrary, the private framework Notification Center uses (alert type 17). Nil if it doesn't answer.
    static var macOSDefaultFile: URL? {
        typealias ToneFn = @convention(c) (AnyObject, Selector, Int) -> Unmanaged<NSString>?
        typealias PathFn = @convention(c) (AnyObject, Selector, NSString) -> Unmanaged<NSString>?
        guard
            dlopen("/System/Library/PrivateFrameworks/ToneLibrary.framework/ToneLibrary", RTLD_LAZY)
                != nil,
            let manager = (NSClassFromString("TLToneManager") as AnyObject?)?
                .perform(NSSelectorFromString("sharedToneManager"))?.takeUnretainedValue()
                as? NSObject
        else { return nil }
        let tone = NSSelectorFromString("currentToneIdentifierForAlertType:")
        let path = NSSelectorFromString("filePathForToneIdentifier:")
        guard manager.responds(to: tone), manager.responds(to: path),
            let id = unsafeBitCast(manager.method(for: tone), to: ToneFn.self)(manager, tone, 17)?
                .takeUnretainedValue(),
            let file = unsafeBitCast(manager.method(for: path), to: PathFn.self)(manager, path, id)?
                .takeUnretainedValue()
        else { return nil }
        return URL(fileURLWithPath: file as String)
    }

    static func key(account: String, calendarID: String) -> String { "\(account)|\(calendarID)" }

    /// The calendar's own sound, or the default one. A sound whose file is gone plays macOS's default.
    static func effective(
        account: String, calendarID: String, defaultID: String, overrides: [String: String],
        exists: (SoundChoice) -> Bool
    ) -> SoundChoice {
        let choice = SoundChoice(
            id: overrides[key(account: account, calendarID: calendarID)] ?? defaultID)
        switch choice {
        case .builtIn, .custom: return exists(choice) ? choice : .macOSDefault
        case .macOSDefault, .none: return choice
        }
    }

    static func effective(account: String, calendarID: String) -> SoundChoice {
        effective(
            account: account, calendarID: calendarID, defaultID: Settings.defaultSound,
            overrides: Settings.calendarSounds, exists: { url(of: $0) != nil })
    }

    static func notificationSound(_ choice: SoundChoice) -> UNNotificationSound? {
        switch choice {
        case .macOSDefault: return .default
        case .none: return nil
        case .builtIn(let name):
            return UNNotificationSound(named: UNNotificationSoundName("\(name).aiff"))
        case .custom(let file): return UNNotificationSound(named: UNNotificationSoundName(file))
        }
    }

    /// Throws unless macOS can play the file in a notification: Linear PCM, IMA4, µLaw or aLaw, under 30 seconds.
    static func check(_ url: URL) throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw SoundError.unreadable }
        let format = file.fileFormat.streamDescription.pointee.mFormatID
        guard
            [kAudioFormatLinearPCM, kAudioFormatAppleIMA4, kAudioFormatULaw, kAudioFormatALaw]
                .contains(format)
        else {
            throw SoundError.format
        }
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        guard seconds < 30 else { throw SoundError.tooLong(seconds) }
    }

    /// Copies a sound file into `folder`; the original stays where it is. Adding a file with the same name replaces
    /// the earlier copy. A name taken by a macOS sound gets " (custom)", since macOS looks in this folder first.
    static func add(_ url: URL, to folder: URL, builtIn: [String]) throws -> SoundChoice {
        try check(url)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let taken = builtIn.contains { $0.caseInsensitiveCompare(base) == .orderedSame }
        let name = taken ? "\(base) (custom).\(ext)" : url.lastPathComponent
        let destination = folder.appendingPathComponent(name)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.copyItem(at: url, to: destination)
        return .custom(name)
    }
}
