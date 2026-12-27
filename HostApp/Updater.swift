import AppKit
import Observation
import os
import RemoteKit
import Security

/// Installs new releases from GitHub.
///
/// Only files signed with the certificate of the running app are accepted, so neither GitHub nor the
/// network can bring in foreign code. macOS ties the permissions of the app to the same certificate,
/// and the new version keeps them.
@MainActor @Observable
final class Updater {
    enum Status: Equatable {
        case upToDate
        case checking
        /// Waits for the user to start the update.
        case available(AppVersion)
        /// Waits until no iPhone is connected.
        case waiting(AppVersion)
        case installing(AppVersion)
        case failed(String)
    }

    /// `nil` until the first check.
    private(set) var status: Status?
    private(set) var isWorking = false
    let current = AppVersion(bundle: .main)

    var isAutomatic = UserDefaults.standard.object(forKey: "updatesAutomatically") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isAutomatic, forKey: "updatesAutomatically")
            if isAutomatic { Task { await check() } }
        }
    }

    /// Builds from source are not signed with a certificate and cannot be updated.
    var isSupported: Bool { signer != nil && current != nil }

    /// What the app can do for the iPhone at the moment. An update must not lose any of it.
    @ObservationIgnored var abilities: () -> Set<String> = { [] }
    /// Both versions run for a moment during the update, but only one can listen for the iPhone.
    /// Returns `false` while an iPhone is connected.
    @ObservationIgnored var pauseSharing: () async -> Bool = { true }
    @ObservationIgnored var resumeSharing: () -> Void = {}

    @ObservationIgnored private let signer = Signer()
    @ObservationIgnored private var found: Release?
    @ObservationIgnored private let log = Logger(subsystem: "com.junhuikim.remotecontroller.host", category: "update")

    func start() {
        guard isSupported else { return }
        Task {
            while true {
                if isAutomatic { await check() }
                try? await Task.sleep(for: .seconds(60 * 60))
            }
        }
    }

    fileprivate static let announcement = Notification.Name("com.junhuikim.remotecontroller.host.abilities")

    /// Tells the previous version, which may have just started this one, whether it can quit.
    /// Installed versions rely on the format, which is the process identifier followed by the abilities.
    /// Other programs of this user could fake it, but they could as well quit or delete the app.
    func announce() {
        let words = [String(ProcessInfo.processInfo.processIdentifier)] + abilities().sorted()
        DistributedNotificationCenter.default().postNotificationName(
            Self.announcement, object: words.joined(separator: " "), userInfo: nil, deliverImmediately: true
        )
    }

    func check() async {
        await work { [self] in
            status = .checking
            let release = try await Release.latest()
            guard let current, release.version > current else { return status = .upToDate }
            // The iPhone app cannot update itself. Without a matching version it would lose access.
            if isAutomatic, release.version.major == current.major {
                try await install(release, isRequested: false)
            } else {
                offer(release)
            }
        }
    }

    /// Installs the version that was offered as `available`.
    func installFound() async {
        await work { [self] in
            if let found { try await install(found, isRequested: true) }
        }
    }

    private func work(_ body: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await body()
        } catch {
            log.error("Update failed: \(error, privacy: .public)")
            status = .failed(error.localizedDescription)
        }
    }

    private func offer(_ release: Release) {
        found = release
        status = .available(release.version)
        log.notice("\(release.version, privacy: .public) waits for the user")
    }

    private func install(_ release: Release, isRequested: Bool) async throws {
        guard let signer else { return }
        status = .installing(release.version)
        let app = Bundle.main.bundleURL
        // A folder on the same volume, which the exchange below needs.
        let folder = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true
        )
        var holdsOnlyGoodCopy = false
        defer { if !holdsOnlyGoodCopy { try? FileManager.default.removeItem(at: folder) } }
        let newApp = try await Self.fetch(release, into: folder, signer: signer)

        var needed = abilities()
        while true {
            guard isAutomatic || isRequested else { return offer(release) }
            if await pauseSharing() { break }
            status = .waiting(release.version)
            try await Task.sleep(for: .seconds(15))
            needed = abilities()
        }
        status = .installing(release.version)
        do {
            // Checked right before its use, because the wait may have taken hours.
            // The tag has no signature. An old app under a new tag must not bring back fixed problems.
            guard signer.signed(newApp), Bundle(url: newApp).flatMap(AppVersion.init) == release.version
            else { throw UpdateError.untrusted }
            try Self.exchange(app, newApp)
            do {
                try await Successor().open(app, needed: needed)
            } catch {
                holdsOnlyGoodCopy = true
                try Self.exchange(app, newApp)
                holdsOnlyGoodCopy = false
                throw error
            }
        } catch {
            resumeSharing()
            throw error
        }
        log.notice("Updated to \(release.version, privacy: .public)")
        // Quitting waits for work on the main queue, which cannot start before this function returns.
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }

    /// Downloads and unpacks the app.
    private nonisolated static func fetch(_ release: Release, into folder: URL, signer: Signer) async throws -> URL {
        let archive = try await release.download("RemoteControllerHost.zip", limit: 100_000_000)
        let signature = try await release.download("RemoteControllerHost.zip.sig", limit: 1_000)
        // Checked first, so that a crafted archive never reaches `ditto`.
        guard signer.signed(archive, signature: signature) else { throw UpdateError.untrusted }

        let file = folder.appending(path: "app.zip")
        try archive.write(to: file)
        let ditto = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-xk", file.path, folder.path])
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return folder.appending(path: "Remote Controller Host.app")
    }

    /// Both paths change places in one step, so the Mac never ends up without the app.
    private static func exchange(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

/// Opens the new version next to this one and watches it until it can take over.
@MainActor
private final class Successor {
    private var instance: NSRunningApplication?
    private var openedAt: SuspendingClock.Instant?
    private var failure: Error?
    private var announced: [pid_t: Set<String>] = [:]
    private var isAbandoned = false

    func open(_ app: URL, needed: Set<String>) async throws {
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(forName: Updater.announcement, object: nil, queue: .main) { [weak self] in
            let words = ($0.object as? String ?? "").split(separator: " ").map(String.init)
            guard let process = words.first.flatMap(pid_t.init) else { return }
            MainActor.assumeIsolated { self?.announced[process] = Set(words.dropFirst()) }
        }
        defer { center.removeObserver(observer) }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        // Nobody may be there to answer.
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { instance, error in
            DispatchQueue.main.async { self.didOpen(instance, error) }
        }

        let start = SuspendingClock.now
        do {
            while start.duration(to: .now) < .seconds(30) {
                try await Task.sleep(for: .milliseconds(500))
                if let failure { throw failure }
                guard let instance, let openedAt else { continue }
                if instance.isTerminated { throw UpdateError.doesNotStart }
                // Some faults only show after a few seconds.
                guard openedAt.duration(to: .now) >= .seconds(5) else { continue }
                if announced[instance.processIdentifier]?.isSuperset(of: needed) == true { return }
            }
            throw instance == nil ? UpdateError.doesNotStart : UpdateError.losesAbilities
        } catch {
            isAbandoned = true
            instance?.forceTerminate()
            // Until it is gone, it may hold the port that this version needs again.
            for _ in 1...10 where instance?.isTerminated == false { try? await Task.sleep(for: .milliseconds(500)) }
            throw error
        }
    }

    private func didOpen(_ instance: NSRunningApplication?, _ error: Error?) {
        self.instance = instance
        openedAt = .now
        if instance == nil { failure = error ?? UpdateError.doesNotStart }
        if isAbandoned { instance?.forceTerminate() }
    }
}

private enum UpdateError: LocalizedError {
    case untrusted
    case doesNotStart
    case losesAbilities

    var errorDescription: String? {
        switch self {
        case .untrusted: "서명이 이 앱과 다르거나 파일이 손상되어 설치하지 않았습니다."
        case .doesNotStart: "새 버전이 열리지 않아 이전 버전으로 되돌렸습니다."
        case .losesAbilities: "새 버전에서 접속이나 권한이 유지되지 않아 이전 버전으로 되돌렸습니다."
        }
    }
}

/// The certificate that signed the running app.
private struct Signer {
    private let key: SecKey
    private let requirement: SecRequirement

    init?() {
        var running: SecCode?
        var code: SecStaticCode?
        var requirement: SecRequirement?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
              SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let certificates = (information as? [CFString: Any])?[kSecCodeInfoCertificates] as? [SecCertificate],
              let key = certificates.first.flatMap(SecCertificateCopyKey)
        else { return nil }
        self.key = key
        self.requirement = requirement
    }

    func signed(_ file: Data, signature: Data) -> Bool {
        SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, file as CFData, signature as CFData, nil)
    }

    func signed(_ app: URL) -> Bool {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess
            && code.map { SecStaticCodeCheckValidity($0, flags, requirement) } == errSecSuccess
    }
}
