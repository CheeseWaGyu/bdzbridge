import Foundation
import RecorderKit

// Where the television's registration and the helper's token are kept on Android: files in the app's own folder that
// Android leaves out of every backup and every move to another device, `Context.getNoBackupFilesDir()` -- its backup
// rules always leave that folder out, whatever an app asks. So they stay on this device, as the iOS app's Keychain items
// do: the client id lets anything on the LAN get a cookie from the television without a PIN, and the token lets it read
// the television's guide. The folder is the app's alone, opens once the device has been unlocked after a start, as the
// rest of an app's own storage does, and goes when the app is uninstalled; a device the app comes to some other way
// registers again, with the PIN once. The manifest's `allowBackup="false"` is not enough for that: for an app aimed at
// Android 12 or later, some makers' devices still move its data to another device with it off.
//
// And they are sealed, as the iOS app seals its Keychain items: each file holds the text sealed with an AES key that the
// Android Keystore keeps and never lets out of the device (`KeptSealer`, which Kotlin answers in Kept.kt). A file is
// never written unsealed: with no sealer, or a seal that fails, nothing is written, and a file that does not open is no
// registration. Files written before they were sealed are not read, and the device registers again.

/// Seals and opens the text of a kept file, with a key the device keeps: Kotlin's, over the Android Keystore
/// (`KeystoreSealer` in Kept.kt). Each answers nil when it cannot.
public protocol KeptSealer {
    /// `text` sealed, as text to write to a file.
    func seal(_ text: String) -> String?
    /// The text `sealed` was sealed from; nil for text this key did not seal, or that was changed since.
    func open(_ sealed: String) -> String?
}

/// The sealer the kept files go through, which Kotlin hands over before the model or the overnight run is first made
/// (`RecBridgeApp.sealsKeptFiles`): one for the process, as the key is one for the device.
final class KeptSeal: @unchecked Sendable {
    static let shared = KeptSeal()

    private let lock = NSLock()
    private var sealer: (any KeptSealer)?

    func set(_ sealer: any KeptSealer) { lock.withLock { self.sealer = sealer } }

    /// `data` sealed, or nil with no sealer or a seal that fails.
    func seal(_ data: Data) -> Data? {
        guard let sealer = lock.withLock({ sealer }), let text = String(data: data, encoding: .utf8) else { return nil }
        return sealer.seal(text).map { Data($0.utf8) }
    }

    /// What `data` was sealed from, or nil with no sealer or nothing it opens.
    func open(_ data: Data) -> Data? {
        guard let sealer = lock.withLock({ sealer }), let text = String(data: data, encoding: .utf8) else { return nil }
        return sealer.open(text).map { Data($0.utf8) }
    }
}

/// The television's registration, in `<kept>/television.json`, sealed. A file that cannot be read or opened, or that
/// does not read as a registration, is no registration, and stays until a registration writes over it.
final class KeptTVCredentials: TVCredentialStore {
    let file: URL
    private let seal: KeptSeal

    init(folder: URL, seal: KeptSeal = .shared) {
        file = folder.appendingPathComponent("television.json")
        self.seal = seal
    }

    func load() -> TVCredentials? {
        guard let data = try? Data(contentsOf: file), let opened = seal.open(data) else { return nil }
        return try? JSONDecoder().decode(TVCredentials.self, from: opened)
    }

    /// Whole or not at all: a write cut short leaves the last one, and so does a seal that fails.
    func save(_ credentials: TVCredentials) {
        guard let data = try? JSONEncoder().encode(credentials), let sealed = seal.seal(data) else { return }
        write(sealed, to: file)
    }

    func remove() {
        try? FileManager.default.removeItem(at: file)
    }
}

/// The helper's token, in `<kept>/helper-token`, sealed, apart from the television's own registration as on iOS.
final class KeptTVHelperToken: TVHelperTokenStore {
    let file: URL
    private let seal: KeptSeal

    init(folder: URL, seal: KeptSeal = .shared) {
        file = folder.appendingPathComponent("helper-token")
        self.seal = seal
    }

    func load() -> String? {
        guard let data = try? Data(contentsOf: file), let opened = seal.open(data) else { return nil }
        return String(data: opened, encoding: .utf8)
    }

    /// A seal that fails writes nothing: the registration reads its token back and says it was not kept
    /// (`TVHelperClient.NotKept`).
    func save(_ token: String) {
        guard let sealed = seal.seal(Data(token.utf8)) else { return }
        write(sealed, to: file)
    }

    func remove() {
        try? FileManager.default.removeItem(at: file)
    }
}

private func write(_ data: Data, to file: URL) {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
}
