import Darwin
import Foundation

/// Checks whether this install's code signature lets iOS hand PhotoForge
/// files and folders in place.
///
/// The Files picker grants an app in-place access to the item the user chose
/// by the app's identity. When an IPA is re-signed so that its
/// `application-identifier` entitlement no longer names its own bundle ID (an
/// explicit App ID applied to an app whose bundle ID was left unchanged, or a
/// signer that writes a literal `TEAMID.*`), that grant fails: the picker stays
/// on screen after "Open" and the app never receives the folder. Copy-mode
/// pickers are unaffected, which is why file imports can work while adding an
/// external drive never does.
enum SigningIdentity {
    enum Status: Equatable {
        /// The signature names this app's bundle ID.
        case matching
        /// The signature names a different App ID than this app's bundle ID.
        case mismatched(signedAppID: String, bundleID: String)
        /// The signature carries a wildcard App ID instead of this app's ID.
        case wildcard(signedAppID: String, bundleID: String)
        /// The signature could not be read (for example in the simulator).
        case unknown
    }

    /// LiveContainer's per-app file picker settings for PhotoForge.
    struct LiveContainerSettings: Equatable {
        /// "Fix File Picker": hands the picker LiveContainer's own App ID, so
        /// in-place grants reach the process PhotoForge actually runs in.
        let fixFilePicker: Bool
        /// "(Legacy) Fix File Picker": forces every picker to copy what is
        /// picked, which rules out choosing a folder.
        let legacyFixFilePicker: Bool
    }

    static let current: Status = evaluate()

    /// Set when PhotoForge runs as a LiveContainer guest. LiveContainer runs
    /// guests in its own signed process but reports the guest's bundle ID, so a
    /// mismatched signature is expected there and is fixed by its settings,
    /// not by re-signing.
    static let liveContainer: LiveContainerSettings? = readLiveContainerSettings()

    /// A user-facing explanation when iOS is expected to refuse in-place
    /// folder access, or nil when the setup looks fine.
    static var folderAccessWarning: String? {
        if let liveContainer {
            return liveContainerWarning(liveContainer)
        }
        switch current {
        case .matching, .unknown:
            return nil
        case let .mismatched(signedAppID, bundleID):
            return "This copy of PhotoForge is signed for “\(signedAppID)” but its bundle ID is “\(bundleID)”. "
                + "iOS only hands folders to an app whose bundle ID matches its signing App ID, so the Files picker will stay open after you tap Open. "
                + "Re-sign PhotoForge with the bundle ID set to \(signedAppID), or let your signing tool change the bundle ID, then add the drive again."
        case let .wildcard(_, bundleID):
            return "This copy of PhotoForge is signed with a wildcard App ID instead of “\(bundleID)”. "
                + "iOS only hands folders to an app whose bundle ID matches its signing App ID, so the Files picker will stay open after you tap Open. "
                + "Re-sign PhotoForge with an App ID that matches its bundle ID, then add the drive again."
        }
    }

    /// A label for the diagnostics log. The App ID is logged without its team
    /// ID prefix.
    static var diagnosticsLabel: String {
        let status: String
        switch current {
        case .matching:
            status = "status=matching"
        case let .mismatched(signedAppID, bundleID):
            status = "status=mismatched signed_app_id=\(signedAppID) bundle_id=\(bundleID)"
        case let .wildcard(signedAppID, bundleID):
            status = "status=wildcard signed_app_id=\(signedAppID) bundle_id=\(bundleID)"
        case .unknown:
            status = "status=unknown"
        }
        guard let liveContainer else { return status }
        return status + " live_container=true fix_file_picker=\(liveContainer.fixFilePicker)"
            + " legacy_fix_file_picker=\(liveContainer.legacyFixFilePicker)"
    }

    private static func liveContainerWarning(_ settings: LiveContainerSettings) -> String? {
        if settings.legacyFixFilePicker {
            return "PhotoForge is running in LiveContainer with “(Legacy) Fix File Picker” turned on. "
                + "That option makes the Files picker copy whatever you pick, and a drive can't be copied, so it is never added. "
                + "In LiveContainer, open PhotoForge's settings, turn off “(Legacy) Fix File Picker” and turn on “Fix File Picker”, then relaunch PhotoForge and add the drive again."
        }
        if settings.fixFilePicker { return nil }
        return "PhotoForge is running in LiveContainer, which gives the Files picker PhotoForge's bundle ID instead of LiveContainer's own, "
            + "so iOS won't hand PhotoForge the folder you pick and the drive is never added. "
            + "In LiveContainer, open PhotoForge's settings, turn on “Fix File Picker”, then relaunch PhotoForge and add the drive again."
    }

    /// Reads the guest settings LiveContainer exposes as class methods on
    /// NSUserDefaults. Outside LiveContainer those methods do not exist.
    private static func readLiveContainerSettings() -> LiveContainerSettings? {
        typealias DictionaryGetter = @convention(c) (AnyClass, Selector) -> Unmanaged<NSDictionary>?
        typealias FlagGetter = @convention(c) (AnyClass, Selector) -> Bool

        let infoSelector = NSSelectorFromString("guestAppInfo")
        guard let infoMethod = class_getClassMethod(UserDefaults.self, infoSelector) else { return nil }
        let guestAppInfo = unsafeBitCast(method_getImplementation(infoMethod), to: DictionaryGetter.self)
        guard let info = guestAppInfo(UserDefaults.self, infoSelector)?.takeUnretainedValue() as? [String: Any] else {
            return nil
        }

        // SideStore's built-in LiveContainer always applies the App ID fix.
        var isSideStore = false
        let sideStoreSelector = NSSelectorFromString("isSideStore")
        if let sideStoreMethod = class_getClassMethod(UserDefaults.self, sideStoreSelector) {
            let getter = unsafeBitCast(method_getImplementation(sideStoreMethod), to: FlagGetter.self)
            isSideStore = getter(UserDefaults.self, sideStoreSelector)
        }

        return LiveContainerSettings(fixFilePicker: (info["fixFilePickerNew"] as? Bool ?? false) || isSideStore,
                                     legacyFixFilePicker: info["doSymlinkInbox"] as? Bool ?? false)
    }

    private static func evaluate() -> Status {
        guard let bundleID = Bundle.main.bundleIdentifier else { return .unknown }
        if let signed = signedApplicationIdentifier() {
            return compare(appID: signed, bundleID: bundleID, isSigned: true)
        }
        if let provisioned = provisionedApplicationIdentifier() {
            return compare(appID: provisioned, bundleID: bundleID, isSigned: false)
        }
        return .unknown
    }

    /// Compares `TEAMID.com.example.app` with `com.example.app`. A wildcard is
    /// expected in a provisioning profile, but a signature that still carries
    /// one was never bound to this app.
    private static func compare(appID: String, bundleID: String, isSigned: Bool) -> Status {
        if appID == bundleID { return .matching }
        guard let dot = appID.firstIndex(of: ".") else {
            return .mismatched(signedAppID: appID, bundleID: bundleID)
        }
        let identifier = String(appID[appID.index(after: dot)...])
        if identifier == bundleID { return .matching }
        if identifier.hasSuffix("*") {
            if isSigned { return .wildcard(signedAppID: identifier, bundleID: bundleID) }
            return bundleID.hasPrefix(String(identifier.dropLast())) ? .matching : .mismatched(signedAppID: identifier, bundleID: bundleID)
        }
        return .mismatched(signedAppID: identifier, bundleID: bundleID)
    }

    /// Reads `application-identifier` from the running app's code signature.
    /// SecTask is not in the iOS SDK headers, so it is looked up at runtime and
    /// the check reports `.unknown` when it is missing.
    private static func signedApplicationIdentifier() -> String? {
        typealias CreateFromSelf = @convention(c) (CFAllocator?) -> OpaquePointer?
        typealias CopyValueForEntitlement = @convention(c) (OpaquePointer, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<AnyObject>?

        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let createSymbol = dlsym(security, "SecTaskCreateFromSelf"),
              let copySymbol = dlsym(security, "SecTaskCopyValueForEntitlement") else {
            return nil
        }
        let createFromSelf = unsafeBitCast(createSymbol, to: CreateFromSelf.self)
        let copyValue = unsafeBitCast(copySymbol, to: CopyValueForEntitlement.self)

        guard let task = createFromSelf(nil) else { return nil }
        defer { Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(task)).release() }
        let value = copyValue(task, "application-identifier" as CFString, nil)?.takeRetainedValue()
        return value as? String
    }

    /// Falls back to the App ID in the embedded provisioning profile.
    private static func provisionedApplicationIdentifier() -> String? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound),
                                                                       options: [],
                                                                       format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else {
            return nil
        }
        return entitlements["application-identifier"] as? String
    }
}
