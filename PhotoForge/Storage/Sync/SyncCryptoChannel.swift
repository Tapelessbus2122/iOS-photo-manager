import CryptoKit
import Foundation
import Network

enum SyncCryptoError: LocalizedError {
    case invalidPairingKey
    case handshakeAuthenticationFailed
    case notHandshaked
    case replayDetected
    case truncatedFrame
    case corruptedPayload

    var errorDescription: String? {
        switch self {
        case .invalidPairingKey: return "Invalid or corrupt sync pairing key."
        case .handshakeAuthenticationFailed: return "Peer pairing verification failed (wrong pairing code or untrusted device)."
        case .notHandshaked: return "Encrypted sync session handshake has not completed."
        case .replayDetected: return "Encrypted frame sequence mismatch (possible replay)."
        case .truncatedFrame: return "Sync transport connection ended before frame finished."
        case .corruptedPayload: return "Encrypted sync frame payload failed authentication."
        }
    }
}

struct SyncHandshakePayload: Codable, Sendable {
    var deviceID: String
    var deviceName: String? = nil
    var ephemeralPublicKeyBase64: String
    var nonceHex: String
    var hmacBase64: String
}

final class SyncCryptoSession: @unchecked Sendable {
    enum Role: Sendable {
        case initiator
        case responder
    }

    private let role: Role
    private let localDeviceID: String
    private let localDeviceName: String?
    private let pairingKey: SymmetricKey
    private let localPrivateKey = Curve25519.KeyAgreement.PrivateKey()
    private let localNonce: Data

    private var sendKey: SymmetricKey?
    private var receiveKey: SymmetricKey?
    private var sendCounter: UInt64 = 0
    private var expectedReceiveCounter: UInt64 = 0

    init(
        role: Role,
        pairingKeyBase64: String,
        localDeviceID: String = DeviceIdentityStore.currentDeviceID,
        localDeviceName: String? = nil
    ) throws {
        guard let keyData = Data(base64Encoded: pairingKeyBase64), keyData.count >= 16 else {
            throw SyncCryptoError.invalidPairingKey
        }
        self.role = role
        self.localDeviceID = localDeviceID
        self.localDeviceName = localDeviceName
        self.pairingKey = SymmetricKey(data: SHA256.hash(data: keyData))
        var randomBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { randomBytes[i] = UInt8.random(in: 0...255) }
        self.localNonce = Data(randomBytes)
    }

    static func generatePairingKeyBase64() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 { bytes[i] = UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
    }

    static func verifyHandshakeHMAC(_ remote: SyncHandshakePayload, pairingKeyBase64: String) -> Bool {
        guard let keyData = Data(base64Encoded: pairingKeyBase64), keyData.count >= 16,
              let remotePubData = Data(base64Encoded: remote.ephemeralPublicKeyBase64),
              let remoteMACData = Data(base64Encoded: remote.hmacBase64),
              let remoteNonce = Self.dataFromHex(remote.nonceHex) else {
            return false
        }
        let symmetricKey = SymmetricKey(data: SHA256.hash(data: keyData))
        let transcript = Self.transcriptForAuth(
            deviceID: remote.deviceID,
            publicKeyData: remotePubData,
            nonce: remoteNonce
        )
        return HMAC<SHA256>.isValidAuthenticationCode(remoteMACData, authenticating: transcript, using: symmetricKey)
    }

    func makeHandshakeMessage() -> SyncHandshakePayload {
        let pubData = localPrivateKey.publicKey.rawRepresentation
        let nonceHex = localNonce.map { String(format: "%02x", $0) }.joined()
        let macInput = Self.transcriptForAuth(
            deviceID: localDeviceID,
            publicKeyData: pubData,
            nonce: localNonce
        )
        let mac = HMAC<SHA256>.authenticationCode(for: macInput, using: pairingKey)
        return SyncHandshakePayload(
            deviceID: localDeviceID,
            deviceName: localDeviceName,
            ephemeralPublicKeyBase64: pubData.base64EncodedString(),
            nonceHex: nonceHex,
            hmacBase64: Data(mac).base64EncodedString()
        )
    }

    func completeHandshake(remote: SyncHandshakePayload) throws {
        guard let remotePubData = Data(base64Encoded: remote.ephemeralPublicKeyBase64),
              let remoteMACData = Data(base64Encoded: remote.hmacBase64),
              let remoteNonce = Self.dataFromHex(remote.nonceHex) else {
            throw SyncCryptoError.handshakeAuthenticationFailed
        }

        let transcript = Self.transcriptForAuth(
            deviceID: remote.deviceID,
            publicKeyData: remotePubData,
            nonce: remoteNonce
        )
        guard HMAC<SHA256>.isValidAuthenticationCode(remoteMACData, authenticating: transcript, using: pairingKey) else {
            throw SyncCryptoError.handshakeAuthenticationFailed
        }

        let remotePubKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remotePubData)
        let sharedSecret = try localPrivateKey.sharedSecretFromKeyAgreement(with: remotePubKey)

        let initiatorNonce = role == .initiator ? localNonce : remoteNonce
        let responderNonce = role == .initiator ? remoteNonce : localNonce
        var salt = Data("PhotoForge-Sync-v1".utf8)
        salt.append(initiatorNonce)
        salt.append(responderNonce)

        let keyI2R = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: Data("i2r".utf8),
            outputByteCount: 32
        )
        let keyR2I = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: Data("r2i".utf8),
            outputByteCount: 32
        )

        self.sendKey = (role == .initiator) ? keyI2R : keyR2I
        self.receiveKey = (role == .initiator) ? keyR2I : keyI2R
        self.sendCounter = 0
        self.expectedReceiveCounter = 0
    }

    /// Seals plaintext with ChaCha20-Poly1305: [8-byte seq][12-byte nonce][ciphertext][16-byte tag]
    func seal(_ plaintext: Data) throws -> Data {
        guard let sendKey else { throw SyncCryptoError.notHandshaked }
        let seq = sendCounter
        sendCounter += 1

        var beSeq = seq.bigEndian
        var nonceArray: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &nonceArray) { dst in
            withUnsafeBytes(of: &beSeq) { src in
                dst[4] = src[0]; dst[5] = src[1]; dst[6] = src[2]; dst[7] = src[3]
                dst[8] = src[4]; dst[9] = src[5]; dst[10] = src[6]; dst[11] = src[7]
            }
        }
        let nonce = try withUnsafeBytes(of: &nonceArray) { raw in
            try ChaChaPoly.Nonce(data: raw)
        }
        let sealed = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: nonce)

        let combined = sealed.combined
        var frame = Data()
        frame.reserveCapacity(8 + combined.count)
        withUnsafeBytes(of: &beSeq) { frame.append(contentsOf: $0) }
        frame.append(combined)
        return frame
    }

    func open(_ frame: Data) throws -> Data {
        guard let receiveKey else { throw SyncCryptoError.notHandshaked }
        guard frame.count >= 8 + 12 + 16 else { throw SyncCryptoError.corruptedPayload }

        let seq = frame.prefix(8).withUnsafeBytes { raw -> UInt64 in
            var v: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &v) { dst in
                raw.copyBytes(to: dst)
            }
            return UInt64(bigEndian: v)
        }
        guard seq == expectedReceiveCounter else {
            throw SyncCryptoError.replayDetected
        }

        let boxData = frame.dropFirst(8)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: boxData)
            plaintext = try ChaChaPoly.open(box, using: receiveKey)
        } catch {
            throw SyncCryptoError.corruptedPayload
        }
        expectedReceiveCounter += 1
        return plaintext
    }

    private static func transcriptForAuth(deviceID: String, publicKeyData: Data, nonce: Data) -> Data {
        var out = Data("PhotoForgeHandshakeV1:".utf8)
        out.append(Data(deviceID.utf8))
        out.append(Data(":".utf8))
        out.append(publicKeyData)
        out.append(nonce)
        return out
    }

    private static func dataFromHex(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        return Data(bytes)
    }
}

enum SyncWireFrame {
    static func sendRawFrame(_ payload: Data, on connection: NWConnection) async throws {
        var packet = Data()
        packet.reserveCapacity(4 + payload.count)
        var lenBE = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &lenBE) { packet.append(contentsOf: $0) }
        packet.append(payload)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume()
                }
            })
        }
    }

    static func receiveRawFrame(on connection: NWConnection, maxBytes: Int = 64 * 1024 * 1024) async throws -> Data {
        let lenData = try await receiveExact(bytes: 4, on: connection)
        let length = Int(UInt32(bigEndian: lenData.withUnsafeBytes { raw -> UInt32 in
            var v: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &v) { dst in raw.copyBytes(to: dst) }
            return v
        }))
        guard length >= 0, length <= maxBytes else {
            throw SyncCryptoError.corruptedPayload
        }
        if length == 0 { return Data() }
        return try await receiveExact(bytes: length, on: connection)
    }

    private static func receiveExact(bytes: Int, on connection: NWConnection) async throws -> Data {
        var collected = Data()
        collected.reserveCapacity(bytes)
        while collected.count < bytes {
            try Task.checkCancellation()
            let remaining = bytes - collected.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                connection.receive(minimumIncompleteLength: 1, maximumLength: min(remaining, 524_288)) { data, _, isComplete, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(throwing: SyncCryptoError.truncatedFrame)
                    } else {
                        cont.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty {
                throw SyncCryptoError.truncatedFrame
            }
            collected.append(chunk)
        }
        return collected
    }
}
