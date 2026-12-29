#if (DEBUG || SIDELOAD) && !targetEnvironment(simulator)
    import Foundation
    import IDevice

    /// What `swipterm device` needs to reach this device through its own developer services.
    nonisolated enum DeviceSupport {
        struct Failure: LocalizedError {
            let message: String

            var errorDescription: String? {
                message
            }
        }

        static let recordURL = URL.applicationSupportDirectory_.appendingPathComponent("DevicePairing.plist")

        static var isPaired: Bool {
            FileManager.default.fileExists(atPath: recordURL.path)
        }

        static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ action: String) throws {
            guard let error else { return }
            defer { idevice_error_free(error) }
            let message = error.pointee.message.map { String(cString: $0) } ?? "error \(error.pointee.code)"
            throw Failure(message: "\(action): \(message)")
        }

        /// Replaces the pairing record with the one in `source`, if it is a valid one.
        static func importRecord(from source: URL) throws {
            // iOS 27 pairs on the device itself. Earlier versions take the file a computer makes when it pairs.
            var record: OpaquePointer?
            if let error = rp_pairing_file_read(source.path, &record) {
                idevice_error_free(error)
                var classic: OpaquePointer?
                try check(idevice_pairing_file_read(source.path, &classic), "read the pairing file")
                idevice_pairing_file_free(classic)
            } else {
                rp_pairing_file_free(record)
            }
            let data = try Data(contentsOf: source)
            try FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: recordURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var url = recordURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }

        static func perform<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try work() })
                }
            }
        }
    }

    private nonisolated extension URL {
        static var applicationSupportDirectory_: URL {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        }
    }
#endif
