//
//  NotificationService.swift
//  Notification Extension
//
//  Created by Christian Pauly on 26.08.25.
//

import CommonCrypto
import CryptoKit
import Intents
import UIKit
import UniformTypeIdentifiers
import Foundation
import UserNotifications
import os

class NotificationService: UNNotificationServiceExtension {

    var contentHandler: ((UNNotificationContent) -> Void)?
    var bestAttemptContent: UNMutableNotificationContent?

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler:
            @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        bestAttemptContent =
            (request.content.mutableCopy() as? UNMutableNotificationContent)

        guard let bestAttemptContent = bestAttemptContent else { return }

        // Uncomment to read the push message payload:
        // os_log("[SeamPush] New message received: %{public}@", log: .default, type: .error, bestAttemptContent.userInfo)
        os_log("[SeamPush] New message received")


        var unread: Int?
        if let countsJson = bestAttemptContent.userInfo["counts"] as? String,
            let counts = try? JSONDecoder().decode(
                NotificationCounts.self,
                from: countsJson.data(using: .utf8)!
            )
        {
            unread = counts.unread
        } else if let count = bestAttemptContent.userInfo["unread_count"] as? NSNumber {
            unread = count.intValue
        }
        if let unread = unread {
            bestAttemptContent.badge = NSNumber(integerLiteral: unread)
        }

        // Check if notification contains room ID and event ID:
        guard let roomId = bestAttemptContent.userInfo["room_id"] as? String,
            let eventId = bestAttemptContent.userInfo["event_id"] as? String
        else {
            os_log("[SeamPush] Room ID or Event ID is missing!")
            let emptyContent = UNMutableNotificationContent()
            emptyContent.badge = bestAttemptContent.badge
            contentHandler(emptyContent)
            return
        }

        // Set thread identifier and fallback body:
        bestAttemptContent.body = String(
            localized: "New message - open app to read",
            comment: "Default notification body"
        )

        // Set badge and fallback title:
        bestAttemptContent.title = String(
            localized: "\(unread ?? 1) unread messages",
            comment: "Default notification title"
        )

        // Create database path:
        guard let containerPath = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: "group.dev.threeonetwo.seam"
            ) else {
                os_log("[SeamPush] Unable to get container path!")
                contentHandler(bestAttemptContent)
                return
        }

        // The account the push is for names its database. A gateway that
        // relays the pusher's data sends it as `client_name`, or inside the
        // `devices` list as a JSON string; without either, the databases in
        // the app group are tried in turn, which is right for one account.
        var clientNames: [String] = []
        if let name = bestAttemptContent.userInfo["client_name"] as? String {
            clientNames = [name]
        } else if let devicesJson = bestAttemptContent.userInfo["devices"] as? String,
            let devices = try? JSONDecoder().decode(
                [NotificationDevice].self,
                from: devicesJson.data(using: .utf8)!
            ),
            let name = devices.first?.data.client_name
        {
            clientNames = [name]
        } else {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: containerPath.path)) ?? []
            // `<account>.search.sqlite` is the message search index.
            clientNames = files.filter { $0.hasSuffix(".sqlite") && !$0.hasSuffix(".search.sqlite") }
                .map { String($0.dropLast(".sqlite".count)) }
                .sorted()
        }

        // Open database:
        var opened: (name: String, database: SqlCipherDatabase)?
        var openError = "No account database in the app group"
        for name in clientNames {
            do {
                let path = containerPath.appendingPathComponent("\(name).sqlite").path
                opened = (name, try getDatabase(path: path))
                break
            } catch {
                openError = String(describing: error)
            }
        }
        guard let (clientName, database) = opened else {
            os_log("[SeamPush] Unable to open database: %{public}@", type: .error, openError)
            bestAttemptContent.userInfo["error"] = openError
            contentHandler(bestAttemptContent)
            return
        }

        bestAttemptContent.threadIdentifier = "\(clientName)_\(roomId)"

        // The app handles a tap or a button on this notification through
        // the flutter_local_notifications plugin, which only answers for
        // notifications that carry its own keys. `payload` is the app's
        // FluffyChatPushPayload; the `present` keys are false, so a push that
        // arrives while the app is open shows no banner. The category names
        // the buttons (`darwinMessageCategory` in lib/utils/push_helper.dart);
        // a message with a one-time code gets another once it is decrypted.
        bestAttemptContent.categoryIdentifier = "seam.message"
        bestAttemptContent.userInfo["NotificationId"] = NSNumber(
            value: Int32(truncatingIfNeeded: eventId.hashValue))
        bestAttemptContent.userInfo["payload"] = "\(clientName)|\(roomId)|\(eventId)"
        for key in ["presentAlert", "presentSound", "presentBadge", "presentBanner", "presentList"] {
            bestAttemptContent.userInfo[key] = NSNumber(value: false)
        }

        // Get room name:
        var roomName = getRoomNameFromDatabase(
            database: database,
            roomId: roomId
        )
        var roomAvatarUrl = getRoomAvatarFromDatabase(database: database, roomId: roomId)
        // A chat with a name of its own, or with more than one other person,
        // is shown as a group: the banner then names the group and the
        // sender. Any other chat is shown as the sender alone.
        var isGroup = roomName != nil

        // Fall back to room heroes if no explicit room name
        if roomName == nil || roomAvatarUrl == nil {
            if let heroes = getRoomheroesFromDatabase(
                database: database,
                roomId: roomId
            ) {
                if heroes.count > 1 { isGroup = true }
                if !heroes.isEmpty {
                    roomName =
                        roomName
                        ?? heroes.map { hero in
                            hero.content.displayname
                                ?? String(localized: "Someone")
                        }.joined(separator: ", ")
                    roomAvatarUrl = roomAvatarUrl ?? heroes.first?.content.avatar_url
                } else {
                    roomName = roomName ?? String(localized: "Empty chat")
                }
            } else {
                roomName = roomName ?? String(localized: "New chat")
            }
        }

        if let roomName = roomName {
            bestAttemptContent.title = roomName
            bestAttemptContent.userInfo["room_name"] = roomName
        }
        
        if let roomAvatarUrl = roomAvatarUrl {
            bestAttemptContent.userInfo["room_avatar"] = roomAvatarUrl
        }
        let roomAvatar = roomAvatarUrl
        let groupFlag = isGroup

        // The push carries only ids. Fetch the event and decrypt it here so
        // the banner shows who wrote and what; when that fails the banner
        // keeps the placeholder body set above.
        Task {
            do {
                let decryptor = EventDecryptor(database: database, clientName: clientName)
                let event = try await decryptor.event(roomId: roomId, eventId: eventId)
                let senderProfile = getUserFromDatabase(
                    database: database, userId: event.senderId, roomId: roomId)?.content
                let sender = senderProfile?.displayname ?? event.senderId
                let text =
                    event.isReaction
                    ? event.relation?.key
                    : (event.isEdit ? event.newContentBody : nil) ?? event.body
                // Read after the event was loaded, as loading it may have
                // refreshed the access token.
                let account = try? decryptor.readAccount()
                // A chat the app lists in Junk is delivered quietly, and
                // without the sender's pictures or a place among the
                // system's conversations.
                if let account,
                    self.listedInJunk(
                        database: database, roomId: roomId, roomName: bestAttemptContent.title,
                        event: event, ownUserId: account.userId)
                {
                    if let text { bestAttemptContent.body = text }
                    Self.deliverQuietly(bestAttemptContent)
                    contentHandler(bestAttemptContent)
                    return
                }
                if let text {
                    // In a chat with one other person the title already is
                    // their name.
                    if sender != bestAttemptContent.title {
                        bestAttemptContent.subtitle = sender
                    }
                    bestAttemptContent.body = text

                    // As a communication notification the banner carries the
                    // sender's picture where the app icon would be, and in
                    // a group the group's picture and name with it.
                    // A message with a one-time code offers Copy code in
                    // place of Mute (`darwinCodeCategory`), and the button
                    // takes the code from the payload's last field
                    // (`FluffyChatPushPayload.code`).
                    if let account,
                        let code = Self.oneTimeCode(of: event, ownUserId: account.userId)
                    {
                        bestAttemptContent.categoryIdentifier = "seam.code"
                        bestAttemptContent.userInfo["payload"] = "\(clientName)|\(roomId)|\(eventId)|\(code)"
                    }
                    let senderAvatarFile = await self.avatarFile(
                        mxc: senderProfile?.avatar_url, account: account, containerPath: containerPath)
                    let roomAvatarFile = await self.avatarFile(
                        mxc: roomAvatar, account: account, containerPath: containerPath)
                    if let picture = await self.pictureAttachment(of: event, account: account) {
                        bestAttemptContent.attachments = [picture]
                    }
                    if let communication = Self.communicationContent(
                        from: bestAttemptContent,
                        roomId: roomId,
                        roomName: bestAttemptContent.title,
                        isGroup: groupFlag,
                        groupAvatar: roomAvatarFile,
                        senderId: event.senderId,
                        senderName: sender,
                        senderAvatar: senderAvatarFile ?? (groupFlag ? nil : roomAvatarFile))
                    {
                        contentHandler(communication)
                        return
                    }
                }
            } catch {
                os_log("[SeamPush] Unable to load event: %{public}@", type: .error, String(describing: error))
            }
            contentHandler(bestAttemptContent)
        }
    }

    /// The thread every quiet Junk notification is filed under. The app
    /// removes the delivered notifications of this thread when it comes to
    /// the front (`JunkNotifications` in Runner/AppDelegate.swift).
    static let junkThreadIdentifier = "junk"

    /// Makes `content` a notification that only joins the list in
    /// Notification Center: no banner, no sound and no lit screen. The
    /// extension cannot withhold a notification, which takes the
    /// `com.apple.developer.usernotifications.filtering` entitlement.
    static func deliverQuietly(_ content: UNMutableNotificationContent) {
        content.interruptionLevel = .passive
        content.sound = nil
        content.threadIdentifier = junkThreadIdentifier
    }

    /// Whether the app lists the chat of `event` in Junk, as `_listedInJunk`
    /// in lib/utils/push_helper.dart decides for the notifications the app
    /// shows itself: the rules and what surrounds them are in `ChatJunk`.
    /// `roomName` is the chat's name as the notification's title has it.
    ///
    /// Everything is read from the account's database. A chat counts as
    /// one-to-one SMS only when `m.direct` lists it under ghosts of an SMS
    /// bridge alone and no bridge state calls it a group; the app also
    /// takes a bridge's word for a chat `m.direct` does not list. Whatever
    /// cannot be read makes the answer false.
    func listedInJunk(
        database: SqlCipherDatabase, roomId: String, roomName: String, event: NotificationEvent,
        ownUserId: String
    ) -> Bool {
        do {
            func accountData(_ type: String) throws -> String? {
                try database.scalar(query: "SELECT v FROM box_account_data WHERE k=?", args: [type])
            }
            guard ChatJunk.junkIsOn(settingsContent: try accountData("dev.threeonetwo.seam.chat_categories"))
            else { return false }
            // The user's own pick for the chat stands in for the rules.
            let correction = ChatJunk.correction(
                roomAccountDataEvent: try database.scalar(
                    query: "SELECT v FROM box_room_account_data WHERE k=?",
                    args: [[roomId, "dev.threeonetwo.seam.chat_category"].joined(separator: "|")]))
            if let correction { return correction == "junk" }

            let partners = ChatJunk.directPartners(directContent: try accountData("m.direct"), roomId: roomId)
            let isSms =
                !partners.isEmpty
                && partners.allSatisfy { ChatJunk.bridgeId(ofUser: $0).map(ChatJunk.smsBridges.contains) ?? false }
            var facts = ChatJunk.Facts(sender: roomName, text: event.body ?? "")
            facts.isSms = isSms
            // Checked before the slower reads below, which most pushes
            // then never need.
            guard ChatJunk.rulesSayJunk(facts) else { return false }

            for type in ["m.bridge", "uk.half-shot.bridge"] {
                let states = try database.execute(
                    query: "SELECT v FROM box_preload_room_states WHERE instr(k, ?) = 1",
                    args: [[roomId, type, ""].joined(separator: "|")])
                for state in states where ChatJunk.bridgeSaysOneToOne(bridgeStateEvent: state.first ?? nil) == false {
                    return false
                }
            }
            if ChatJunk.isInMergedContact(
                contactsContent: try accountData("im.fluffychat.merged_contacts"), roomId: roomId)
            {
                return false
            }
            facts.sentCount = try sentCount(database: database, roomId: roomId, ownUserId: ownUserId)
            return ChatJunk.rulesSayJunk(facts)
        } catch {
            os_log("[SeamPush] Unable to read the chat's category: %{public}@", type: .error, String(describing: error))
            return false
        }
    }

    /// How many messages `ownUserId` sent among the newest events stored
    /// for the room, counted up to `ChatJunk.sentForPersonal`: what
    /// `SentCounts` in lib/utils/chat_categories/sent_counts.dart reads
    /// from the same store, messages still being sent included.
    func sentCount(database: SqlCipherDatabase, roomId: String, ownUserId: String) throws -> Int {
        func eventIds(_ fragment: String) throws -> [String] {
            ChatJunk.eventIds(
                timelineFragment: try database.scalar(
                    query: "SELECT v FROM box_timeline_fragments WHERE k=?",
                    args: [[roomId, fragment].joined(separator: "|")]))
        }
        var count = 0
        for eventId in try eventIds("SENDING") + eventIds("").prefix(ChatJunk.scannedEvents) {
            let stored = try database.scalar(
                query: "SELECT v FROM box_events WHERE k=?",
                args: [[roomId, eventId].joined(separator: "|")])
            if ChatJunk.isSent(storedEvent: stored, by: ownUserId) { count += 1 }
            if count >= ChatJunk.sentForPersonal { break }
        }
        return count
    }

    /// How long after it was sent a code is offered for copying, in seconds:
    /// `oneTimeCodeLifetime` in lib/utils/one_time_code.dart.
    static let oneTimeCodeLifetime: Double = 10 * 60

    /// The one-time code in `event` (`OneTimeCode.find`) when it is a text
    /// message or notice from someone other than `ownUserId` that was not
    /// sent with invisible ink, which keeps its text hidden, and was sent
    /// at most `oneTimeCodeLifetime` before `now`. These are the conditions
    /// of `oneTimeCodeOf` in lib/utils/one_time_code.dart, which the app
    /// applies to the notifications it shows itself: change the two
    /// together. A redacted message has no body, so it has no code.
    static func oneTimeCode(of event: NotificationEvent, ownUserId: String, now: Date = Date()) -> String? {
        // The Matrix SDK reads a message without `msgtype` as text.
        let msgtype = event.msgtype ?? "m.text"
        guard event.type == "m.room.message", event.senderId != ownUserId,
            msgtype == "m.text" || msgtype == "m.notice",
            event.effect != "com.apple.MobileSMS.expressivesend.invisibleink",
            let body = event.body
        else { return nil }
        if let sent = event.originServerTs,
            now.timeIntervalSince1970 * 1000 - Double(sent) > oneTimeCodeLifetime * 1000
        {
            return nil
        }
        return OneTimeCode.find(in: body)
    }

    /// `content` restyled as a message from `senderName`, or nil when the
    /// system refuses, which it does without the communication notifications
    /// entitlement.
    private static func communicationContent(
        from content: UNMutableNotificationContent,
        roomId: String,
        roomName: String,
        isGroup: Bool,
        groupAvatar: URL?,
        senderId: String,
        senderName: String,
        senderAvatar: URL?
    ) -> UNNotificationContent? {
        let senderImage =
            senderAvatar.flatMap { try? Data(contentsOf: $0) }.map { INImage(imageData: $0) }
            ?? initialsImage(for: senderName, seed: senderId)
        let person = INPerson(
            personHandle: INPersonHandle(value: senderId, type: .unknown),
            nameComponents: nil,
            displayName: senderName,
            image: senderImage,
            contactIdentifier: nil,
            customIdentifier: senderId
        )
        // The system shows a message as a group's only when it has more than
        // one recipient, so a group gets the user and the sender.
        let me = INPerson(
            personHandle: INPersonHandle(value: nil, type: .unknown),
            nameComponents: nil,
            displayName: nil,
            image: nil,
            contactIdentifier: nil,
            customIdentifier: nil,
            isMe: true
        )
        // The intent carries no message text: the donated interaction can be
        // kept in the system's suggestions store, and the banner's body is
        // the notification content's own (`updating(from:)` keeps it).
        let intent = INSendMessageIntent(
            recipients: isGroup ? [me, person] : nil,
            outgoingMessageType: .outgoingMessageText,
            content: nil,
            speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: roomName) : nil,
            conversationIdentifier: roomId,
            serviceName: nil,
            sender: person,
            attachments: nil
        )
        if isGroup {
            let groupImage =
                groupAvatar.flatMap { try? Data(contentsOf: $0) }.map { INImage(imageData: $0) }
                ?? initialsImage(for: roomName, seed: roomId)
            intent.setImage(groupImage, forParameterNamed: \.speakableGroupName)
        }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate(completion: nil)
        // The system writes the title and subtitle from the intent.
        content.subtitle = ""
        do {
            return try content.updating(from: intent)
        } catch {
            os_log("[SeamPush] Not a communication notification: %{public}@", type: .error, String(describing: error))
            return nil
        }
    }

    /// A round picture with the first letter of `name`, for someone or some
    /// chat without a picture, in a colour that stays the same for `seed`.
    private static func initialsImage(for name: String, seed: String) -> INImage {
        let size = CGSize(width: 192, height: 192)
        let hue = CGFloat(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        let letter = String(name.drop(while: { !$0.isLetter && !$0.isNumber }).prefix(1)).uppercased()
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(hue: hue, saturation: 0.45, brightness: 0.75, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 88, weight: .semibold),
                .foregroundColor: UIColor.white,
            ]
            let bounds = (letter as NSString).size(withAttributes: attributes)
            (letter as NSString).draw(
                at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2),
                withAttributes: attributes)
        }
        return INImage(imageData: image.pngData() ?? Data())
    }

    override func serviceExtensionTimeWillExpire() {
        // Called just before the extension will be terminated by the system.
        // Use this as an opportunity to deliver your "best attempt" at modified content, otherwise the original push payload will be used.
        if let contentHandler = contentHandler,
            let bestAttemptContent = bestAttemptContent
        {
            contentHandler(bestAttemptContent)
        }
    }

    func getDatabase(path: String) throws -> SqlCipherDatabase {
        // Fetch database key
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "flutter_secure_storage_service",
            kSecAttrAccount as String: "database_password",
            kSecReturnData as String: true,
            kSecAttrAccessGroup as String: "group.dev.threeonetwo.seam",
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        guard status == errSecSuccess,
            let data = item as? Data,
            let key = String(data: data, encoding: .utf8)
        else {
            throw DatabaseKeyError.keychain(status)
        }
        
        return try SqlCipherDatabase.open(path: path, key: key)
    }

    func getUserFromDatabase(
        database: SqlCipherDatabase,
        userId: String,
        roomId: String
    ) -> UserEventJson? {
        let roomMemberDatabaseKey = [roomId, userId].joined(separator: "|")
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_room_members WHERE k=?",
            args: [roomMemberDatabaseKey]
        ) else {
            return nil
        }
        return try? JSONDecoder().decode(
            UserEventJson.self,
            from: Data(event.utf8),
        )
    }

    func getRoomAvatarFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> String?
    {
        // Database key format: "roomId|eventType|stateKey"
        let roomAvatarDatabaseKey = [roomId, "m.room.avatar", ""].joined(
            separator: "|"
        )
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_preload_room_states WHERE k=?",
            args: [roomAvatarDatabaseKey]
        ) else {
            return nil
        }
        
        let roomAvatarEvent = try? JSONDecoder().decode(
            RoomAvatarEventJson.self,
            from: event.data(using: .utf8)!
        )
        if let avatarUrl = roomAvatarEvent?.content.url, !avatarUrl.isEmpty {
            return avatarUrl
        }
        return nil
    }
    
    func getRoomNameFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> String?
    {
        // Database key format: "roomId|eventType|stateKey"
        let roomNameDatabaseKey = [roomId, "m.room.name", ""].joined(
            separator: "|"
        )
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_preload_room_states WHERE k=?",
            args: [roomNameDatabaseKey]
        ) else {
            return nil
        }
        
        let roomNameEvent = try? JSONDecoder().decode(
            RoomNameEventJson.self,
            from: event.data(using: .utf8)!
        )
        if let name = roomNameEvent?.content.name, !name.isEmpty {
            return name
        }
        return nil
    }

    func getRoomheroesFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> [UserEventJson]?
    {
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_rooms WHERE k=?",
            args: [roomId]
        ) else {
            return nil
        }
        
        let room = try? JSONDecoder().decode(
            RoomJson.self,
            from: event.data(using: .utf8)!
        )
        let heroes = room?.summary.heroes.map { hero in
            return getUserFromDatabase(
                database: database,
                userId: hero,
                roomId: roomId
            )
        }.compactMap { $0 }
        return heroes
    }
    
    /// The most a picture may weigh to be shown. The extension is ended by
    /// the system at a few tens of megabytes of memory, and an encrypted
    /// picture is held in memory twice while it is decrypted.
    static let maxPictureBytes = 6_000_000

    /// The picture of an image message or a sticker, to show in the
    /// notification, or nil for any other message and when it cannot be
    /// loaded. An unencrypted picture comes as a thumbnail from the
    /// homeserver; an encrypted one is downloaded whole, checked against its
    /// hash and decrypted here (AES-256-CTR, as the Matrix specification's
    /// encrypted attachments).
    func pictureAttachment(of event: NotificationEvent, account: EventDecryptor.Account?) async
        -> UNNotificationAttachment?
    {
        guard event.msgtype == "m.image" || event.type == "m.sticker",
            !event.isEdit, let account = account
        else { return nil }
        let encrypted = event.mediaFile
        guard let mxc = encrypted?.url ?? event.mediaUrl else { return nil }
        let parts = mxc.replacingOccurrences(of: "mxc://", with: "").split(separator: "/")
        guard parts.count == 2 else { return nil }
        var base = account.homeserver.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        guard let server = String(parts[0]).addingPercentEncoding(withAllowedCharacters: allowed),
            let mediaId = String(parts[1]).addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        let path =
            encrypted == nil
            ? "thumbnail/\(server)/\(mediaId)?width=800&height=600&method=scale"
            : "download/\(server)/\(mediaId)"
        guard let url = URL(string: "\(base)/_matrix/client/v1/media/\(path)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Bearer \(account.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (downloaded, response) = try? await URLSession.shared.data(for: request),
            let http = response as? HTTPURLResponse, http.statusCode == 200,
            !downloaded.isEmpty, downloaded.count <= Self.maxPictureBytes
        else {
            os_log("[SeamPush] Unable to download picture!")
            return nil
        }

        var data = downloaded
        // A thumbnail's type is the homeserver's choice; an encrypted
        // picture's is what the sender declared.
        var type = (http.value(forHTTPHeaderField: "Content-Type")).flatMap { UTType(mimeType: $0) }
        if let encrypted = encrypted {
            guard let plain = Self.decryptAttachment(downloaded, file: encrypted) else {
                os_log("[SeamPush] Unable to decrypt picture!")
                return nil
            }
            data = plain
            type = event.mimetype.flatMap { UTType(mimeType: $0) }
        }
        guard let type = type, type.conforms(to: .image) else {
            os_log("[SeamPush] Picture has no image type")
            return nil
        }

        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(type.preferredFilenameExtension ?? "jpg")
        do {
            try data.write(to: file)
            // The system moves the file into its own store.
            return try UNNotificationAttachment(
                identifier: "picture", url: file,
                options: [UNNotificationAttachmentOptionsTypeHintKey: type.identifier])
        } catch {
            os_log("[SeamPush] Unable to attach picture: %{public}@", type: .error, String(describing: error))
            return nil
        }
    }

    /// `ciphertext` decrypted with the key and counter block of `file`, or
    /// nil when its SHA-256 is not the one the event names or a value is
    /// malformed.
    static func decryptAttachment(_ ciphertext: Data, file: NotificationEvent.EncryptedFile) -> Data? {
        // The specification writes these as unpadded base64, the key as
        // base64url.
        func decode(_ text: String) -> Data? {
            var padded = text.replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            while padded.count % 4 != 0 { padded += "=" }
            return Data(base64Encoded: padded)
        }
        guard let key = decode(file.key), key.count == kCCKeySizeAES256,
            let iv = decode(file.iv), iv.count == kCCBlockSizeAES128,
            let hash = decode(file.sha256),
            Data(SHA256.hash(data: ciphertext)) == hash
        else { return nil }

        var cryptor: CCCryptorRef?
        let created = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding), ivBytes.baseAddress, keyBytes.baseAddress, key.count,
                    nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
            }
        }
        guard created == kCCSuccess, let cryptor = cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }
        var plain = Data(count: ciphertext.count)
        var moved = 0
        let status = plain.withUnsafeMutableBytes { out in
            ciphertext.withUnsafeBytes { input in
                CCCryptorUpdate(cryptor, input.baseAddress, ciphertext.count, out.baseAddress, ciphertext.count, &moved)
            }
        }
        guard status == kCCSuccess, moved == ciphertext.count else { return nil }
        return plain
    }

    /// The picture at `mxc` as a file, or nil without one. The app keeps the
    /// pictures it has shown in notifications in `fluffychat_download_cache`
    /// in the app group (`getIosNotificationAvatar`); one that is not there
    /// is fetched from the homeserver as a small thumbnail and kept under
    /// the same name.
    func avatarFile(mxc: String?, account: EventDecryptor.Account?, containerPath: URL) async -> URL? {
        guard let mxc = mxc else { return nil }
        let parts = mxc.replacingOccurrences(of: "mxc://", with: "").split(separator: "/")
        guard parts.count == 2 else { return nil }
        let folder = containerPath.appendingPathComponent("fluffychat_download_cache")
        let host = String(parts[0]).replacingOccurrences(of: ".", with: "_")
        let file = folder.appendingPathComponent("notification_\(host)_\(parts[1]).jpg")
        if FileManager.default.fileExists(atPath: file.path) { return file }

        guard let account = account else { return nil }
        var base = account.homeserver.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        guard let server = String(parts[0]).addingPercentEncoding(withAllowedCharacters: allowed),
            let mediaId = String(parts[1]).addingPercentEncoding(withAllowedCharacters: allowed),
            let url = URL(
                string: "\(base)/_matrix/client/v1/media/thumbnail/\(server)/\(mediaId)?width=192&height=192&method=crop")
        else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.setValue("Bearer \(account.accessToken)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty
        else {
            os_log("[SeamPush] Unable to download avatar!")
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }
}

struct UserEventJson: Decodable {
    struct UserEventContentJson: Decodable {
        let displayname: String?
        let avatar_url: String?
    }
    let content: UserEventContentJson
}

struct RoomNameEventJson: Decodable {
    struct RoomNameEventContentJson: Decodable {
        let name: String?
    }
    let content: RoomNameEventContentJson
}

struct RoomAvatarEventJson: Decodable {
    struct RoomAvatarEventContentJson: Decodable {
        let url: String?
    }
    let content: RoomAvatarEventContentJson
}

struct RoomJson: Decodable {
    struct RoomSummaryJson: Decodable {
        let heroes: [String]
        enum CodingKeys: String, CodingKey {
            case heroes = "m.heroes"
        }
    }
    let summary: RoomSummaryJson
}

struct NotificationDevice: Decodable {
    struct NotificationDeviceData: Decodable {
        let client_name: String?
    }
    let data: NotificationDeviceData
}
struct NotificationCounts: Decodable {
    let unread: Int?
}

enum DatabaseKeyError: Error { case keychain(OSStatus), invalidData }
