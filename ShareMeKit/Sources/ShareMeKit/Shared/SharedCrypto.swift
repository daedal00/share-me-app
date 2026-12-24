import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Shared collections are encrypted here, on the phone. ChaChaPoly, Ed25519, HKDF and HPKE do the work;
/// this file only decides what goes into them. The labels are part of the format, so they never change.
enum SharedCrypto {
    static let format = 1
    private static let block = 1_024

    static func random(_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    /// What something is for and about. Each part has its length in front, so parts can't run into each other.
    static func context(_ label: String, _ parts: [Data]) -> Data {
        ([Data(label.utf8)] + parts).reduce(into: Data()) { $0 += number(UInt64($1.count)) + $1 }
    }

    static func number(_ value: UInt64) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Spaces after the JSON, which its decoder ignores, hide how long it is.
    static func padded(_ json: Data, after used: Int = 0) throws -> Data {
        let size = (used + json.count + block - 1) / block * block
        guard size <= SharedLimit.record else { throw SharedError.tooLarge }
        return json + Data(repeating: UInt8(ascii: " "), count: size - used - json.count)
    }

    static func seal(_ data: Data, key: Data, context: Data) throws -> Data {
        try ChaChaPoly.seal(data, using: SymmetricKey(data: key), authenticating: context).combined
    }

    static func open(_ sealed: Data, key: Data, context: Data) throws -> Data {
        guard sealed.count <= SharedLimit.record + 28 else { throw SharedError.tooLarge } // the nonce and tag
        return try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: sealed), using: SymmetricKey(data: key), authenticating: context)
    }

    /// Whatever goes wrong inside while reading, the answer is the same.
    static func reading<T>(_ work: () throws -> T) throws -> T {
        do { return try work() } catch let error as SharedError { throw error } catch { throw SharedError.unreadable }
    }

    /// Takes off the format number in front.
    static func body(_ data: Data) throws -> Data {
        guard let first = data.first else { throw SharedError.unreadable }
        guard first == format else { throw SharedError.needsUpdate }
        return Data(data.dropFirst())
    }
}

// MARK: Keys

/// Every key a collection has had, oldest first. Records say which one they use, counting from 1.
public struct SharedKeys: Equatable, Sendable {
    private static let size = 32
    /// Secret. Belongs in the Keychain.
    public let data: Data

    public init() { data = SharedCrypto.random(Self.size) }

    public init(data: Data) throws {
        guard !data.isEmpty, data.count % Self.size == 0, data.count / Self.size <= SharedLimit.keys else { throw SharedError.unreadable }
        self.data = Data(data)
    }

    /// The key in use.
    public var number: Int { data.count / Self.size }

    /// With a new key, for when someone leaves.
    public func changed() throws -> SharedKeys {
        guard number < SharedLimit.keys else { throw SharedError.tooLarge }
        return try SharedKeys(data: data + SharedCrypto.random(Self.size))
    }

    subscript(number: Int) -> Data? {
        (1...self.number).contains(number) ? Data(data.dropFirst((number - 1) * Self.size).prefix(Self.size)) : nil
    }

    func continues(_ known: SharedKeys) -> Bool { data.starts(with: known.data) }
}

/// One person in one collection: a key that signs what they write, and one that receives new collection keys.
/// Their ID comes from the signing key, so neither the server nor another member can write under it.
public struct SharedIdentity: Equatable, Sendable {
    static let keySize = 32
    /// Both private keys. Belongs in the Keychain.
    public let secret: Data
    public let id: SharedID
    public let publicKey: Data
    let signingPublicKey: Data

    public init() {
        self.init(Curve25519.Signing.PrivateKey(), Curve25519.KeyAgreement.PrivateKey())
    }

    public init(secret: Data) throws {
        guard secret.count == Self.keySize * 2 else { throw SharedError.unreadable }
        self = try SharedCrypto.reading {
            SharedIdentity(try Curve25519.Signing.PrivateKey(rawRepresentation: Data(secret.prefix(Self.keySize))),
                           try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(secret.suffix(Self.keySize))))
        }
    }

    private init(_ signing: Curve25519.Signing.PrivateKey, _ receiving: Curve25519.KeyAgreement.PrivateKey) {
        secret = signing.rawRepresentation + receiving.rawRepresentation
        signingPublicKey = signing.publicKey.rawRepresentation
        publicKey = receiving.publicKey.rawRepresentation
        id = Self.id(for: signingPublicKey)
    }

    static func id(for signingPublicKey: Data) -> SharedID {
        let digest = Data(SHA256.hash(data: SharedCrypto.context("shared/member-id/1", [signingPublicKey])))
        return SharedID(bytes: digest.prefix(SharedID.size))! // a digest is 32 bytes
    }

    func signature(for data: Data) throws -> Data {
        try Curve25519.Signing.PrivateKey(rawRepresentation: Data(secret.prefix(Self.keySize))).signature(for: data)
    }

    var receivingKey: Curve25519.KeyAgreement.PrivateKey {
        get throws { try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(secret.suffix(Self.keySize))) }
    }

    /// Someone else's key. A few special ones make every shared secret zero, so anyone could read what's sent to them.
    /// CryptoKit and swift-crypto don't refuse those; RFC 9180 says to.
    static func receivingKey(_ publicKey: Data) throws -> Curve25519.KeyAgreement.PublicKey {
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
        let secret = try Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: key)
        guard secret.withUnsafeBytes({ $0.contains { $0 != 0 } }) else { throw SharedError.unreadable }
        return key
    }
}

// MARK: Records

/// A record as the server sees it. Everything outside `sealed` is readable there but can't be changed.
///
/// Opening one proves who wrote it and where it belongs. It doesn't prove that the author is still a member or may
/// change that save, or that it's their latest word: check those with `author`, `keyNumber` and `count`.
public struct SealedRecord: Codable, Equatable, Sendable {
    let format: Int
    let kind: SharedRecord.Kind
    public let subject: SharedID
    public let author: SharedID
    public let keyNumber: Int
    /// The author's phone, and how many changes it has made. A repeated or older record shows as a lower count.
    public let installation: SharedID
    public let count: Int
    private(set) var sealed: Data

    private static let signatureSize = 64
    static let proofSize = signatureSize + SharedIdentity.keySize

    public init(_ record: SharedRecord, in collection: SharedID, keys: SharedKeys, by author: SharedIdentity,
                installation: SharedID, count: Int) throws {
        guard count > 0, let key = keys[keys.number] else { throw SharedError.unreadable }
        format = SharedCrypto.format
        kind = record.kind
        subject = record.subject(collection: collection, author: author.id)
        self.author = author.id
        keyNumber = keys.number
        self.installation = installation
        self.count = count
        sealed = Data()

        let json = try SharedCrypto.padded(record.encoded(), after: Self.proofSize)
        let signature = try author.signature(for: context("shared/signature/1", collection, [json]))
        sealed = try SharedCrypto.seal(signature + author.signingPublicKey + json, key: key, context: context("shared/record/1", collection))
    }

    public func open(in collection: SharedID, keys: SharedKeys) throws -> SharedRecord {
        guard let key = keys[keyNumber] else { throw SharedError.missingKey }
        return try SharedCrypto.reading {
            let plain = try SharedCrypto.open(sealed, key: key, context: context("shared/record/1", collection))
            guard plain.count > Self.proofSize else { throw SharedError.unreadable }
            let signature = Data(plain.prefix(Self.signatureSize))
            let signer = Data(plain.dropFirst(Self.signatureSize).prefix(SharedIdentity.keySize))
            let json = Data(plain.dropFirst(Self.proofSize))
            guard SharedIdentity.id(for: signer) == author,
                  try Curve25519.Signing.PublicKey(rawRepresentation: signer)
                      .isValidSignature(signature, for: context("shared/signature/1", collection, [json])) else { throw SharedError.unreadable }
            let record = try SharedRecord(kind, subject: subject, json: json)
            guard record.subject(collection: collection, author: author) == subject else { throw SharedError.unreadable }
            return record
        }
    }

    private func context(_ label: String, _ collection: SharedID, _ more: [Data] = []) -> Data {
        SharedCrypto.context(label, [collection.bytes, Data(kind.rawValue.utf8), subject.bytes, author.bytes, SharedCrypto.number(UInt64(keyNumber)),
                                     installation.bytes, SharedCrypto.number(UInt64(count))] + more)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(Int.self, forKey: .format)
        guard format == SharedCrypto.format else { throw SharedError.needsUpdate }
        guard let kind = SharedRecord.Kind(rawValue: try container.decode(String.self, forKey: .kind)) else { throw SharedError.needsUpdate }
        self.kind = kind
        subject = try container.decode(SharedID.self, forKey: .subject)
        author = try container.decode(SharedID.self, forKey: .author)
        keyNumber = try container.decode(Int.self, forKey: .keyNumber)
        installation = try container.decode(SharedID.self, forKey: .installation)
        count = try container.decode(Int.self, forKey: .count)
        guard keyNumber > 0, count > 0 else { throw SharedError.unreadable }
        let text = try container.decode(String.self, forKey: .sealed)
        guard text.utf8.count <= (SharedLimit.record + 30) / 3 * 4 else { throw SharedError.tooLarge }
        guard let sealed = Data(base64Encoded: text) else { throw SharedError.unreadable }
        self.sealed = sealed
    }
}

// MARK: Changing keys

/// New keys from the owner, encrypted for one member at a time.
public struct SharedKeyChange: Equatable, Sendable {
    public let keys: SharedKeys
    /// Everyone still in the collection.
    public let members: Set<SharedID>
    /// Everyone who has ever left, and the last change accepted from each of their phones. They still have the old
    /// keys and can sign, so anything later than this is refused.
    public let departed: [SharedID: [SharedID: Int]]
    /// Goes up each time the owner's phone tries, also with the same keys. The server could keep an attempt it refused and
    /// hand it out later.
    public let attempt: Int

    /// Use the new keys only after the server has accepted the change: another of the owner's phones may be first.
    /// Throws `tooLarge` when there have been so many changes that people need a new collection instead.
    public init(keys: SharedKeys, members: Set<SharedID>, departed: [SharedID: [SharedID: Int]] = [:], attempt: Int = 1) throws {
        guard departed.values.reduce(departed.count, { $0 + $1.count }) <= SharedLimit.departed else { throw SharedError.tooLarge }
        guard members.isDisjoint(with: departed.keys), departed.values.allSatisfy({ $0.values.allSatisfy { $0 > 0 } }), attempt > 0 else { throw SharedError.unreadable }
        self.keys = keys
        self.members = members
        self.departed = departed
        self.attempt = attempt
    }

    /// Whether something from this author counts. Someone new isn't here: they need a `member` record under the current key.
    /// Of someone who left, only their name and their own saves count. They can still sign, so with old counts they could
    /// remove what others added. The owner's phone repeats their other changes as its own.
    func allows(_ kind: SharedRecord.Kind, _ author: SharedID, installation: SharedID, count: Int) -> Bool {
        members.contains(author) || ([.save, .member].contains(kind) && count <= departed[author]?[installation] ?? 0)
    }

    /// Whether this may take the place of what a phone has.
    func follows(_ known: SharedKeyChange) -> Bool { self == known || (attempt > known.attempt && keys.continues(known.keys)) }

    private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    public func sealed(for member: SharedID, publicKey: Data, in collection: SharedID, by owner: SharedIdentity) throws -> Data {
        guard members.contains(member), members.contains(owner.id) else { throw SharedError.unreadable }
        let json = try SharedCrypto.padded(SharedCrypto.json(self))
        return try SharedCrypto.reading {
            var sender = try HPKE.Sender(recipientKey: SharedIdentity.receivingKey(publicKey), ciphersuite: Self.suite,
                                         info: Self.context(collection, owner.id, member), authenticatedBy: owner.receivingKey)
            let sealed = try sender.seal(json)
            return Data([UInt8(SharedCrypto.format)]) + sender.encapsulatedKey + sealed
        }
    }

    /// `known` is what this phone already has, or nil if it lost them.
    public init(_ sealed: Data, for me: SharedIdentity, in collection: SharedID, from owner: SharedID, ownerPublicKey: Data, known: SharedKeys?) throws {
        guard sealed.count <= SharedLimit.record + 64 else { throw SharedError.tooLarge }
        let body = try SharedCrypto.body(sealed)
        self = try SharedCrypto.reading {
            var recipient = try HPKE.Recipient(privateKey: me.receivingKey, ciphersuite: Self.suite, info: Self.context(collection, owner, me.id),
                                               encapsulatedKey: Data(body.prefix(SharedIdentity.keySize)),
                                               authenticatedBy: SharedIdentity.receivingKey(ownerPublicKey))
            return try JSONDecoder().decode(SharedKeyChange.self, from: recipient.open(Data(body.dropFirst(SharedIdentity.keySize))))
        }
        guard members.contains(me.id), members.contains(owner) else { throw SharedError.unreadable }
        if let known, !keys.continues(known) { throw SharedError.outdatedKeys }
    }

    private static func context(_ collection: SharedID, _ owner: SharedID, _ member: SharedID) -> Data {
        SharedCrypto.context("shared/keys/1", [collection.bytes, owner.bytes, member.bytes])
    }
}

extension SharedKeyChange: Codable {
    private enum CodingKeys: String, CodingKey { case keys, members, departed, attempt }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(keys: container.decode(SharedKeys.self, forKey: .keys), members: Set(container.decode([SharedID].self, forKey: .members)),
                      departed: container.decode([SharedID: [SharedID: Int]].self, forKey: .departed), attempt: container.decode(Int.self, forKey: .attempt))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keys, forKey: .keys)
        try container.encode(members.sorted { $0.text < $1.text }, forKey: .members)
        try container.encode(departed, forKey: .departed)
        try container.encode(attempt, forKey: .attempt)
    }
}

// MARK: Invites

/// A way in for one person. Whoever has the code can read the collection, and the server never sees it.
public struct SharedInvite: Equatable, Sendable {
    private static let secretSize = 32
    public let id: SharedID
    let secret: Data

    public init() {
        id = SharedID()
        secret = SharedCrypto.random(Self.secretSize)
    }

    /// Reads a pasted code.
    public init?(code: String) {
        guard code.utf8.count <= 200 else { return nil }
        let parts = TextTools.trimmed(code).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let id = SharedID(String(parts[0])), let secret = Data(base64URL: String(parts[1]), count: Self.secretSize) else { return nil }
        self.id = id
        self.secret = secret
    }

    public var code: String { id.text + "." + secret.base64URL }

    /// Shown to the server to join. It can't be turned back into the secret or the key.
    public var joinToken: Data { derived("shared/join-token/1") }

    /// All the server keeps of it.
    var joinHash: String { Self.hash(joinToken.base64URL) }
    static func hash(_ joinToken: String) -> String { Data(SHA256.hash(data: Data(joinToken.utf8))).base64URL }

    private func derived(_ label: String) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: id.bytes, info: Data(label.utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
    }

    /// Two pieces with two keys. The server shows the greeting to whoever asks with the join token, and hands out the
    /// welcome only as it adds the member, so nobody gets the collection's keys without the others seeing them join.
    public func seal(_ greeting: SharedGreeting) throws -> Data { try seal(greeting.limited(), "greeting") }
    public func seal(_ welcome: SharedWelcome) throws -> Data { try seal(welcome, "welcome") }
    public func openGreeting(_ sealed: Data) throws -> SharedGreeting { try open(sealed, "greeting", as: SharedGreeting.self).limited() }
    public func openWelcome(_ sealed: Data) throws -> SharedWelcome { try open(sealed, "welcome", as: SharedWelcome.self) }

    private func seal<T: Encodable>(_ value: T, _ piece: String) throws -> Data {
        let json = try SharedCrypto.padded(SharedCrypto.json(value))
        return try Data([UInt8(SharedCrypto.format)]) + SharedCrypto.seal(json, key: derived("shared/\(piece)-key/1"), context: context(piece))
    }

    private func open<T: Decodable>(_ sealed: Data, _ piece: String, as type: T.Type) throws -> T {
        let body = try SharedCrypto.body(sealed)
        return try SharedCrypto.reading {
            try JSONDecoder().decode(type, from: SharedCrypto.open(body, key: derived("shared/\(piece)-key/1"), context: context(piece)))
        }
    }

    private func context(_ piece: String) -> Data { SharedCrypto.context("shared/\(piece)/1", [id.bytes]) }
}

/// What an invited person sees before they decide to join.
public struct SharedGreeting: Codable, Equatable, Sendable {
    public var name: String
    public var ownerName: String

    public init(name: String, ownerName: String) {
        self.name = name
        self.ownerName = ownerName
    }

    func limited() -> SharedGreeting {
        SharedGreeting(name: SharedLimit.collectionName(name), ownerName: SharedLimit.personName(ownerName))
    }
}

/// What they get once they have joined. The owner's ID proves which records are the owner's.
public struct SharedWelcome: Codable, Equatable, Sendable {
    public let collection: SharedID
    public let owner: SharedID
    /// As it was when the invite was made. A later change cancels the invite.
    public let change: SharedKeyChange

    public init(collection: SharedID, owner: SharedID, change: SharedKeyChange) {
        self.collection = collection
        self.owner = owner
        self.change = change
    }
}

extension SharedKeys: Codable {
    public init(from decoder: Decoder) throws { try self.init(data: decoder.singleValueContainer().decode(Data.self)) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data)
    }
}

// MARK: Nothing secret in logs

/// Printing or dumping one of these, or anything that holds one, shows only its name.
protocol Secret: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {}

extension Secret {
    public var description: String { "\(Self.self)(hidden)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

extension SharedKeys: Secret {}
extension SharedIdentity: Secret {}
extension SharedInvite: Secret {}
extension SharedKeyChange: Secret {}
extension SharedWelcome: Secret {}
extension SharedCollection: Secret {}
extension SharedID: Secret {}
extension SharedEntry: Secret {}
