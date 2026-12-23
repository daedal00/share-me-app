import Foundation

/// Everything that lets this phone into a shared collection. It all goes in the Keychain as one item, never in a file,
/// so the parts can't disagree.
public struct SharedAccess: Equatable, Sendable {
    public let collection: SharedID
    /// From the invite. The server has no say in who the owner is.
    public let owner: SharedID
    public let me: SharedIdentity
    /// From the owner's own `member` record, and never replaced.
    public internal(set) var ownerPublicKey: Data?
    /// The keys, and who was in the collection when they last changed. Nil on a phone that has lost them.
    public internal(set) var change: SharedKeyChange?
    /// On the owner's phone: a change the server may or may not have. Kept until that's known, because the others may
    /// already be using its keys.
    public internal(set) var pending: SharedKeyChange?
    /// Where to send new keys. Here as well as in the records, so that a new phone of the owner's can repeat a key change
    /// before it has any. A person's key never changes.
    var memberKeys: [SharedID: Data] = [:]

    /// A new collection, with this person as the owner.
    public init(startedBy me: SharedIdentity = SharedIdentity()) throws {
        collection = SharedID()
        owner = me.id
        self.me = me
        ownerPublicKey = me.publicKey
        change = try SharedKeyChange(keys: SharedKeys(), members: [me.id])
    }

    public init(joining welcome: SharedWelcome, as me: SharedIdentity) {
        collection = welcome.collection
        owner = welcome.owner
        self.me = me
        change = welcome.change
    }

    public var isOwner: Bool { me.id == owner }
    var keyNumber: Int { change?.keys.number ?? 0 }

    mutating func forgetWhoLeft() {
        if let change { memberKeys = memberKeys.filter { change.departed[$0.key] == nil } }
    }
}

extension SharedAccess: Secret {
    private struct Stored: Codable {
        var collection, owner: SharedID
        var identity: Data
        var ownerPublicKey: Data?
        var change, pending: SharedKeyChange?
        var memberKeys: [SharedID: Data]
    }

    /// Secret. Belongs in the Keychain.
    public func data() throws -> Data {
        try SharedCrypto.json(Stored(collection: collection, owner: owner, identity: me.secret, ownerPublicKey: ownerPublicKey, change: change,
                                     pending: pending, memberKeys: memberKeys))
    }

    public init(data: Data) throws {
        let stored = try SharedCrypto.reading { try JSONDecoder().decode(Stored.self, from: data) }
        collection = stored.collection
        owner = stored.owner
        me = try SharedIdentity(secret: stored.identity)
        ownerPublicKey = stored.ownerPublicKey
        change = stored.change
        pending = stored.pending
        memberKeys = stored.memberKeys
    }
}
