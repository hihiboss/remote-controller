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

    @ObservationIgnored var isInUse: () -> Bool = { false }
    /// Both versions run for a moment during the update, but only one can listen for the iPhone.
    @ObservationIgnored var pauseSharing: () async -> Void = {}
    @ObservationIgnored var resumeSharing: () -> Void = {}

    @ObservationIgnored private let signer = Signer()
    @ObservationIgnored private var found: Release?
    @ObservationIgnored private let log = Logger(subsystem: "com.junhuikim.remotecontroller.host", category: "update")

    func start() {
        guard isSupported else { return }
        Task {
            while true {
                if isAutomatic { await check() }
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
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
        defer { try? FileManager.default.removeItem(at: folder) }
        let newApp = try await Self.fetch(release, into: folder, signer: signer)

        while isInUse() {
            status = .waiting(release.version)
            try await Task.sleep(for: .seconds(15))
        }
        guard isAutomatic || isRequested else { return offer(release) }
        status = .installing(release.version)

        await pauseSharing()
        do {
            try Self.exchange(app, newApp)
            do {
                try await Self.open(app)
            } catch {
                try Self.exchange(app, newApp)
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
        let archive = folder.appending(path: "RemoteControllerHost.zip")
        let signature = folder.appending(path: "RemoteControllerHost.zip.sig")
        try await release.download(archive.lastPathComponent, to: archive)
        try await release.download(signature.lastPathComponent, to: signature)
        // Checked first, so that a crafted archive never reaches `ditto`.
        guard signer.signed(archive, signature: signature) else { throw UpdateError.untrusted }

        let ditto = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-xk", archive.path, folder.path])
        ditto.waitUntilExit()

        let app = folder.appending(path: "Remote Controller Host.app")
        // The tag has no signature. An old app under a new tag must not bring back fixed problems.
        guard signer.signed(app), let version = Bundle(url: app).flatMap(AppVersion.init), version == release.version
        else { throw UpdateError.untrusted }
        return app
    }

    /// Both paths change places in one step, so the Mac never ends up without the app.
    private static func exchange(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Opens the new version next to this one and makes sure that it keeps running.
    private static func open(_ app: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        let newInstance = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(500))
            if newInstance.isTerminated { throw UpdateError.doesNotStart }
        }
    }
}

private enum UpdateError: LocalizedError {
    case untrusted
    case doesNotStart

    var errorDescription: String? {
        switch self {
        case .untrusted: "서명이 이 앱과 다르거나 파일이 손상되어 설치하지 않았습니다."
        case .doesNotStart: "새 버전이 열리지 않아 이전 버전으로 되돌렸습니다."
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

    func signed(_ file: URL, signature: URL) -> Bool {
        guard let content = try? Data(contentsOf: file, options: .mappedIfSafe),
              let signature = try? Data(contentsOf: signature)
        else { return false }
        return SecKeyVerifySignature(
            key, .rsaSignatureMessagePKCS1v15SHA256, content as CFData, signature as CFData, nil
        )
    }

    func signed(_ app: URL) -> Bool {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess
            && code.map { SecStaticCodeCheckValidity($0, flags, requirement) } == errSecSuccess
    }
}
