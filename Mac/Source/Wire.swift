import CryptoKit
import Foundation

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ number: T) {
        var network = number.bigEndian
        Swift.withUnsafeBytes(of: &network) { append(contentsOf: $0) }
    }
}

struct StreamFormat {
    let width: Int
    let fps: Int
    let audio: Bool

    var descriptor: Data {
        var data = Data()
        data.put(UInt16(width))
        data.put(UInt16(width * 9 / 16))
        data.append(UInt8(fps))
        data.append(audio ? 1 : 0)
        return data
    }
}

/// One fresh key per accepted TCP connection. The viewer commits to its public
/// key before the Mac discloses its own. Both display the same short code.
struct Pairing {
    enum Failure: Error { case invalidHello, invalidKey, oversized }
    static let magic = Data("SRL1".utf8)
    private let privateKey = P256.KeyAgreement.PrivateKey()
    private let commitment: Data

    init(hello: Data) throws {
        guard hello.count == 36, hello.starts(with: Self.magic) else { throw Failure.invalidHello }
        commitment = hello.suffix(32)
    }

    var reply: Data { Self.magic + privateKey.publicKey.x963Representation }

    func complete(client: Data) throws -> OutboundCipher {
        guard client.count == 65, client.first == 4,
              commitment == Data(SHA256.hash(data: client)) else { throw Failure.invalidKey }
        let pub = try P256.KeyAgreement.PublicKey(x963Representation: client)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: pub)
        var hash = SHA256()
        hash.update(data: Data("SRL1-key".utf8))
        secret.withUnsafeBytes { hash.update(bufferPointer: $0) }
        hash.update(data: client)
        hash.update(data: privateKey.publicKey.x963Representation)
        return OutboundCipher(material: Data(hash.finalize()))
    }
}

final class OutboundCipher {
    private let key: SymmetricKey
    private var counter: UInt64 = 0
    let code: String

    fileprivate init(material: Data) {
        key = SymmetricKey(data: material)
        let check = SHA256.hash(data: Data("SRL1-code".utf8) + material)
        let value = check.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        code = String(format: "%06u", value % 1_000_000)
    }

    func seal(_ type: UInt8, _ pts: UInt64, _ payload: Data) throws -> Data {
        guard payload.count <= 8 * 1024 * 1024 - 25, counter < UInt64.max else { throw Pairing.Failure.oversized }
        var plain = Data(capacity: 9 + payload.count)
        plain.append(type)
        plain.put(pts)
        plain.append(payload)
        var nonce = Data(repeating: 0, count: 4)
        nonce.put(counter)
        counter += 1
        let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: nonce))
        var frame = Data(capacity: 20 + plain.count)
        frame.put(UInt32(16 + plain.count))
        frame.append(box.ciphertext)
        frame.append(box.tag)
        return frame
    }
}
