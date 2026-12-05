import Foundation
import os

#if canImport(SeamNseCrypto)
import SeamNseCrypto
#endif

/// Fetches the event a push points at and, when it is Megolm encrypted,
/// decrypts it with the keys the app keeps in its SQLCipher database.
///
/// Pushes carry only `room_id` and `event_id`. This reads the account's
/// homeserver, access token and user id (see `readAccount`), loads
/// the event from the homeserver, looks up its inbound group session in
/// `box_inbound_group_session` and decrypts it through `seam_nse_crypto`
/// (ios/seam_nse_crypto). The table layout is the matrix Dart SDK's
/// `MatrixSdkDatabase` on top of `SqfliteBox`: one `(k TEXT, v TEXT)` table
/// per box. ios/seam_nse_crypto/README.md lists the keys and where they come
/// from.
///
/// The database is only read. Megolm decryption does not advance any stored
/// state, and the replay record (`indexes`) is checked but not updated, so
/// the app stays the only writer of the database. The one thing written
/// here is the session record in the keychain, when the access token has
/// expired and is refreshed (see `refreshAccount`). Message content, tokens
/// and keys are never logged.
struct EventDecryptor {
    let database: SqlCipherDatabase

    /// The account's name in the app (the matrix Dart SDK's `clientName`),
    /// which names its database file and its keychain record.
    let clientName: String

    /// The app group both the app and this extension belong to: the keychain
    /// access group of the session record and the folder of the lock file.
    static let appGroup = "group.dev.threeonetwo.seam"

    /// Time allowed for the event request. The extension gets roughly 30
    /// seconds in total and still has to deliver the notification.
    static let requestTimeout: TimeInterval = 8

    static let megolmAlgorithm = "m.megolm.v1.aes-sha2"

    private static let log = Logger(subsystem: "dev.threeonetwo.seam.nse", category: "EventDecryptor")

    func event(roomId: String, eventId: String) async throws -> NotificationEvent {
        var account = try readAccount()
        var raw: [String: Any]
        do {
            raw = try await fetchEvent(account: account, roomId: roomId, eventId: eventId)
        } catch EventDecryptorError.tokenExpired {
            // The app refreshes its token only while it runs, so after some
            // minutes in the background the stored one has expired.
            account = try await refreshAccount(expired: account)
            raw = try await fetchEvent(account: account, roomId: roomId, eventId: eventId)
        }

        guard let type = raw["type"] as? String, let sender = raw["sender"] as? String else {
            throw EventDecryptorError.malformedEvent
        }
        let content = raw["content"] as? [String: Any] ?? [:]
        let originServerTs = (raw["origin_server_ts"] as? NSNumber)?.int64Value

        guard type == "m.room.encrypted" else {
            return NotificationEvent(
                eventId: eventId, senderId: sender, type: type, content: content, wasEncrypted: false,
                originServerTs: originServerTs)
        }

        let decrypted = try decrypt(
            content: content,
            roomId: roomId,
            eventId: eventId,
            originServerTs: originServerTs,
            userId: account.userId
        )
        guard let innerType = decrypted["type"] as? String else {
            throw EventDecryptorError.malformedPlaintext
        }
        if let payloadRoom = decrypted["room_id"] as? String, payloadRoom != roomId {
            // A payload built for another room means the server replayed a
            // ciphertext here.
            throw EventDecryptorError.roomMismatch
        }
        var innerContent = decrypted["content"] as? [String: Any] ?? [:]
        // m.relates_to travels in the clear on encrypted events. The Dart SDK
        // takes it from the outer content (Encryption.decryptRoomEventSync),
        // so the notification classifies edits and reactions the same way.
        if let relatesTo = content["m.relates_to"] {
            innerContent["m.relates_to"] = relatesTo
        }
        return NotificationEvent(
            eventId: eventId, senderId: sender, type: innerType, content: innerContent, wasEncrypted: true,
            originServerTs: originServerTs)
    }

    // MARK: - Database

    struct Account {
        let homeserver: URL
        let accessToken: String
        let userId: String
    }

    /// Reads the values `MatrixSdkDatabase.storeClient` writes: into the
    /// keychain as one JSON record (see `readSessionRecord`), and into
    /// `box_client`, where a `Box<String>` stores each as the plain string,
    /// not JSON. The SDK lets the keychain record win over the table when it
    /// loads the account, and so does this.
    func readAccount() throws -> Account {
        let record = (try? readSessionRecord()) ?? [:]
        func value(_ key: String) throws -> String? {
            if let fromRecord = record[key] { return fromRecord }
            return try database.scalar(query: "SELECT v FROM box_client WHERE k=?", args: [key])
        }
        guard let homeserverString = try value("homeserver_url"),
              let homeserver = URL(string: homeserverString),
              let token = try value("token"), !token.isEmpty,
              let userId = try value("user_id"), !userId.isEmpty
        else {
            throw EventDecryptorError.notLoggedIn
        }
        return Account(homeserver: homeserver, accessToken: token, userId: userId)
    }

    // MARK: - Session record and token refresh

    /// The keychain item flutter_secure_storage keeps for the SDK's
    /// `client_data_<clientName>` key: a generic password in the app group.
    private var sessionRecordQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "flutter_secure_storage_service",
            kSecAttrAccount as String: "client_data_\(clientName)",
            kSecAttrAccessGroup as String: Self.appGroup,
        ]
    }

    /// The account's session as the SDK stores it: a JSON object of strings
    /// with `homeserver_url`, `token`, `user_id` and, on a homeserver that
    /// hands out expiring tokens, `refresh_token` and `token_expires_at`
    /// (milliseconds since the epoch).
    func readSessionRecord() throws -> [String: String] {
        var query = sessionRecordQuery
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let record = try JSONSerialization.jsonObject(with: data) as? [String: String]
        else {
            throw EventDecryptorError.sessionRecord(status)
        }
        return record
    }

    private func writeSessionRecord(_ record: [String: String]) throws {
        let data = try JSONSerialization.data(withJSONObject: record)
        let status = SecItemUpdate(
            sessionRecordQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecSuccess else { throw EventDecryptorError.sessionRecord(status) }
    }

    /// A working access token after `expired` was refused as unknown, for a
    /// session that has a refresh token.
    ///
    /// The refresh token is single use, so the new pair has to reach the app
    /// or the app is signed out the next time it refreshes. The SDK reads
    /// the refresh token from the keychain record on every refresh
    /// (`Client.refreshAccessToken`), so writing the new pair there is
    /// enough: the app's token in memory is refused once, and its refresh
    /// then starts from the pair written here.
    ///
    /// The app and this extension take the same file lock around a refresh
    /// (`SessionRefreshLock` in lib/utils/session_refresh_lock.dart), so the
    /// two never spend one refresh token at the same time, and whoever comes
    /// second finds the first one's result.
    ///
    /// An account signed in through the homeserver's OIDC provider has
    /// `oidc_client_id` in the record and refreshes at that provider's token
    /// endpoint; any other account at the homeserver's own `/refresh`. This
    /// is the choice `Client.refreshAccessToken` makes.
    func refreshAccount(expired: Account) async throws -> Account {
        guard let folder = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroup)
        else {
            throw EventDecryptorError.notLoggedIn
        }
        let lock = open(folder.appendingPathComponent("session-refresh.lock").path, O_CREAT | O_RDWR, 0o644)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else {
            if lock >= 0 { close(lock) }
            throw EventDecryptorError.tokenExpired
        }
        defer {
            flock(lock, LOCK_UN)
            close(lock)
        }

        var record = try readSessionRecord()
        if let token = record["token"], !token.isEmpty, token != expired.accessToken {
            // The app refreshed while this waited for the lock.
            return Account(homeserver: expired.homeserver, accessToken: token, userId: expired.userId)
        }
        guard let refreshToken = record["refresh_token"] else {
            throw EventDecryptorError.tokenExpired
        }
        // Prove the record can be written before the refresh token is spent.
        try writeSessionRecord(record)

        var base = expired.homeserver.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var request: URLRequest
        // The lifetime comes in milliseconds from the homeserver and in
        // seconds from an OIDC provider.
        let lifetimeKey: String
        let lifetimeUnit: Int64
        if let clientId = record["oidc_client_id"] {
            guard let metadataURL = URL(string: "\(base)/_matrix/client/v1/auth_metadata") else {
                throw EventDecryptorError.invalidURL
            }
            let metadataRequest = URLRequest(
                url: metadataURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
            let (metadata, _) = try await session.data(for: metadataRequest)
            guard let json = try JSONSerialization.jsonObject(with: metadata) as? [String: Any],
                  let endpoint = (json["token_endpoint"] as? String).flatMap(URL.init(string:))
            else {
                throw EventDecryptorError.tokenExpired
            }
            request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var form = URLComponents()
            form.queryItems = [
                URLQueryItem(name: "grant_type", value: "refresh_token"),
                URLQueryItem(name: "refresh_token", value: refreshToken),
                URLQueryItem(name: "client_id", value: clientId),
            ]
            // URLComponents leaves `+` as it is, which a form reads as a space.
            request.httpBody = form.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
            lifetimeKey = "expires_in"
            lifetimeUnit = 1000
        } else {
            guard let url = URL(string: "\(base)/_matrix/client/v3/refresh") else {
                throw EventDecryptorError.invalidURL
            }
            request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])
            lifetimeKey = "expires_in_ms"
            lifetimeUnit = 1
        }
        request.httpMethod = "POST"
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newToken = json["access_token"] as? String, !newToken.isEmpty
        else {
            Self.log.error("Token refresh failed with HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0, privacy: .public)")
            throw EventDecryptorError.tokenExpired
        }

        record["token"] = newToken
        // Without a new one, the spec keeps the old refresh token valid.
        if let newRefreshToken = json["refresh_token"] as? String { record["refresh_token"] = newRefreshToken }
        if let lifetime = (json[lifetimeKey] as? NSNumber)?.int64Value {
            record["token_expires_at"] = String(Int64(Date().timeIntervalSince1970 * 1000) + lifetime * lifetimeUnit)
        } else {
            record.removeValue(forKey: "token_expires_at")
        }
        // The homeserver revokes the old refresh token when the new pair is
        // first used, so a pair that could not be stored is never used.
        try writeSessionRecord(record)
        Self.log.info("Access token refreshed")
        return Account(homeserver: expired.homeserver, accessToken: newToken, userId: expired.userId)
    }

    /// The `box_inbound_group_session` row for a session: a JSON object
    /// written by `StoredInboundGroupSession.toJson`, keyed by session id
    /// alone. `content`, `indexes`, `allowed_at_index` and
    /// `sender_claimed_keys` inside it are themselves JSON encoded strings.
    struct StoredSession {
        let roomId: String
        let sessionId: String
        let pickle: String
        /// Message index to `"<event id>|<origin_server_ts>"`, as keys
        /// `key-<index>`.
        let indexes: [String: String]
    }

    func readSession(sessionId: String) throws -> StoredSession? {
        guard let row = try database.scalar(
            query: "SELECT v FROM box_inbound_group_session WHERE k=?",
            args: [sessionId]
        ) else {
            return nil
        }
        guard let json = try JSONSerialization.jsonObject(with: Data(row.utf8)) as? [String: Any],
              let roomId = json["room_id"] as? String,
              let storedSessionId = json["session_id"] as? String,
              let pickle = json["pickle"] as? String
        else {
            throw EventDecryptorError.malformedSessionRow
        }
        var indexes: [String: String] = [:]
        if let indexesString = json["indexes"] as? String,
           let parsed = try? JSONSerialization.jsonObject(with: Data(indexesString.utf8)) as? [String: String] {
            indexes = parsed
        }
        return StoredSession(roomId: roomId, sessionId: storedSessionId, pickle: pickle, indexes: indexes)
    }

    // MARK: - Network

    func fetchEvent(account: Account, roomId: String, eventId: String) async throws -> [String: Any] {
        guard let url = Self.eventURL(homeserver: account.homeserver, roomId: roomId, eventId: eventId) else {
            throw EventDecryptorError.invalidURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.requestTimeout)
        request.setValue("Bearer \(account.accessToken)", forHTTPHeaderField: "Authorization")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.timeoutIntervalForResource = Self.requestTimeout
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw EventDecryptorError.malformedEvent }
        guard http.statusCode == 200 else {
            Self.log.error("Event request failed with HTTP \(http.statusCode, privacy: .public)")
            // An expired token and a signed-out session both answer
            // M_UNKNOWN_TOKEN. A homeserver of its own marks the expired one
            // with `soft_logout`, one behind an OIDC provider does not, so
            // a refresh is tried for either, as the SDK does when it holds
            // a refresh token (`Client._innerSync`).
            if http.statusCode == 401,
               let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               error["errcode"] as? String == "M_UNKNOWN_TOKEN" {
                throw EventDecryptorError.tokenExpired
            }
            throw EventDecryptorError.http(status: http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EventDecryptorError.malformedEvent
        }
        return json
    }

    /// `GET /_matrix/client/v3/rooms/{roomId}/event/{eventId}` with both ids
    /// percent encoded as single path segments (`!`, `$` and `:` included).
    static func eventURL(homeserver: URL, roomId: String, eventId: String) -> URL? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let room = roomId.addingPercentEncoding(withAllowedCharacters: unreserved),
              let event = eventId.addingPercentEncoding(withAllowedCharacters: unreserved)
        else {
            return nil
        }
        var base = homeserver.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: "\(base)/_matrix/client/v3/rooms/\(room)/event/\(event)")
    }

    // MARK: - Decryption

    func decrypt(
        content: [String: Any],
        roomId: String,
        eventId: String,
        originServerTs: Int64?,
        userId: String
    ) throws -> [String: Any] {
        guard let algorithm = content["algorithm"] as? String, algorithm == Self.megolmAlgorithm else {
            throw EventDecryptorError.unsupportedAlgorithm
        }
        guard let sessionId = content["session_id"] as? String,
              let ciphertext = content["ciphertext"] as? String
        else {
            throw EventDecryptorError.malformedEvent
        }
        // The Dart SDK drops a row whose session_id differs from the one it
        // asked for (KeyManager.loadInboundGroupSession). The room check is
        // stricter than the SDK, which keys rows by session id only: a key
        // shared for one room must not decrypt events in another.
        guard let stored = try readSession(sessionId: sessionId),
              stored.sessionId == sessionId,
              stored.roomId == roomId
        else {
            throw EventDecryptorError.unknownSession
        }

        let (plaintext, messageIndex) = try Self.megolmDecrypt(pickle: stored.pickle, userId: userId, ciphertext: ciphertext)

        // Replay check, as in Encryption.decryptRoomEventSync: a message index
        // already recorded for a different event means the ciphertext was
        // reused. An unrecorded index is accepted and left for the app to
        // record when it syncs.
        if let originServerTs,
           let seen = stored.indexes["key-\(messageIndex)"],
           seen != "\(eventId)|\(originServerTs)" {
            throw EventDecryptorError.replayedMessageIndex
        }

        guard let payload = try? JSONSerialization.jsonObject(with: Data(plaintext.utf8)) as? [String: Any] else {
            throw EventDecryptorError.malformedPlaintext
        }
        return payload
    }

    /// Calls into seam_nse_crypto. The pickle keys are derived from the user
    /// id inside the library, the same way the Dart SDK derives them.
    static func megolmDecrypt(pickle: String, userId: String, ciphertext: String) throws -> (String, UInt32) {
        var out: UnsafeMutablePointer<CChar>?
        var messageIndex: UInt32 = 0
        let code = seam_megolm_decrypt_for_user(pickle, userId, ciphertext, &out, &messageIndex)
        guard code == 0, let out else {
            log.error("Megolm decryption failed with code \(code, privacy: .public)")
            throw EventDecryptorError.decryption(code: code)
        }
        defer { seam_string_free(out) }
        return (String(cString: out), messageIndex)
    }
}

enum EventDecryptorError: Error {
    case notLoggedIn
    case invalidURL
    case http(status: Int)
    /// The homeserver does not know the access token: it has expired, or
    /// the session was signed out.
    case tokenExpired
    /// The session record in the keychain could not be read or written.
    case sessionRecord(OSStatus)
    case malformedEvent
    case malformedSessionRow
    case malformedPlaintext
    case unsupportedAlgorithm
    case unknownSession
    case roomMismatch
    case replayedMessageIndex
    /// A `SEAM_ERR_*` code from seam_nse_crypto.h.
    case decryption(code: Int32)
}

/// The parts of a (decrypted) event a notification needs.
struct NotificationEvent {
    struct Relation {
        /// `rel_type`: `m.replace` for edits, `m.annotation` for reactions,
        /// `m.thread` for thread messages.
        let relType: String?
        let eventId: String?
        /// The reaction key of an `m.annotation`.
        let key: String?
        /// `m.in_reply_to.event_id`.
        let inReplyTo: String?
        /// `is_falling_back` on thread relations: the reply is only a
        /// fallback for clients without threads.
        let isFallingBack: Bool
    }

    /// An `m.room.message` media `file`: an encrypted attachment and the
    /// JWK key, IV and hash needed to decrypt it.
    struct EncryptedFile {
        let url: String
        let key: String
        let iv: String
        let sha256: String
        /// The raw JSON object, for code that needs more than the fields above.
        let json: [String: Any]
    }

    let eventId: String
    let senderId: String
    let type: String
    let wasEncrypted: Bool
    /// When the server received the event, in milliseconds since the epoch.
    let originServerTs: Int64?
    let msgtype: String?
    let body: String?
    /// `format` of `formatted_body`, normally `org.matrix.custom.html`.
    let format: String?
    let hasFormattedBody: Bool
    /// `m.new_content` of an edit, which holds the replacement body.
    let newContentBody: String?
    let newContentMsgtype: String?
    /// Plain media `url` (an mxc URI) of an unencrypted attachment.
    let mediaUrl: String?
    let mediaFile: EncryptedFile?
    let mimetype: String?
    let relation: Relation?
    /// The iMessage effect the message was sent with (`messageEffectKey` in
    /// lib/utils/message_effects.dart), Apple's id.
    let effect: String?

    var isEdit: Bool { relation?.relType == "m.replace" }
    var isReaction: Bool { type == "m.reaction" || relation?.relType == "m.annotation" }

    init(
        eventId: String, senderId: String, type: String, content: [String: Any], wasEncrypted: Bool,
        originServerTs: Int64? = nil
    ) {
        self.eventId = eventId
        self.senderId = senderId
        self.type = type
        self.wasEncrypted = wasEncrypted
        self.originServerTs = originServerTs
        msgtype = content["msgtype"] as? String
        body = content["body"] as? String
        format = content["format"] as? String
        hasFormattedBody = content["formatted_body"] is String

        let newContent = content["m.new_content"] as? [String: Any]
        newContentBody = newContent?["body"] as? String
        newContentMsgtype = newContent?["msgtype"] as? String

        mediaUrl = content["url"] as? String
        if let file = content["file"] as? [String: Any],
           let url = file["url"] as? String,
           let key = (file["key"] as? [String: Any])?["k"] as? String,
           let iv = file["iv"] as? String,
           let sha256 = (file["hashes"] as? [String: Any])?["sha256"] as? String {
            mediaFile = EncryptedFile(url: url, key: key, iv: iv, sha256: sha256, json: file)
        } else {
            mediaFile = nil
        }
        mimetype = (content["info"] as? [String: Any])?["mimetype"] as? String
        effect = content["com.beeper.imessage.effect"] as? String

        if let relatesTo = content["m.relates_to"] as? [String: Any] {
            relation = Relation(
                relType: relatesTo["rel_type"] as? String,
                eventId: relatesTo["event_id"] as? String,
                key: relatesTo["key"] as? String,
                inReplyTo: (relatesTo["m.in_reply_to"] as? [String: Any])?["event_id"] as? String,
                isFallingBack: relatesTo["is_falling_back"] as? Bool ?? false
            )
        } else {
            relation = nil
        }
    }
}
