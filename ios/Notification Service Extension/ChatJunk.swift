//
//  ChatJunk.swift
//  Notification Service Extension
//

import Foundation

/// Decides whether a push is for a chat the app lists in Junk, so that the
/// extension can deliver it quietly (`NotificationService.deliverQuietly`).
///
/// This is a port of the one path of `categorizeChat` in
/// lib/utils/chat_categories/category_rules.dart that ends in Junk, with the
/// rules tried before it, and of what `ChatCategorizer.categoryOf` and
/// `ChatCategorySettings.listedCategory` put around the rules. The two must
/// agree on every chat the extension calls Junk: change them together, and
/// run the rows of tool/chat_categories and the cases of
/// test/utils/chat_categories/category_rules_test.dart through this file
/// with scripts/check_chat_junk_swift.py.
///
/// Where the extension cannot tell what the app knows, it answers not Junk,
/// so the push is shown as any other.
///
/// The Dart regular expressions work on UTF-16 code units with ASCII `\d`,
/// `\w` and `\b` and ASCII-only case folding. ICU's classes are wider, so
/// the patterns here spell those classes out and match the patterns that
/// ignore case against a copy of the text with only A to Z lowercased.
enum ChatJunk {
    /// How many messages the user must have sent in a chat before it is
    /// Personal whatever it says: `sentForPersonal` in category_rules.dart.
    static let sentForPersonal = 3

    /// The newest stored events the sent messages are counted in: `_scanned`
    /// in lib/utils/chat_categories/sent_counts.dart.
    static let scannedEvents = 500

    /// Bridges that carry SMS and RCS, the only chats the rules sort:
    /// `_smsBridges` in lib/utils/chat_categories/category_list.dart.
    static let smsBridges: Set<String> = ["gmessages", "imessage"]

    /// What the rules read of a chat: `ChatCategoryFacts` in
    /// category_rules.dart.
    struct Facts {
        /// The chat's name: a number, a short code, a sender ID or a
        /// person's name.
        var sender: String
        /// The body of the message the push is for.
        var text: String
        var isGroup = false
        var savedContact = false
        var sentCount = 0
        var isSms = true
    }

    // MARK: - The rules

    /// Dart's `\b`: between an ASCII word character and anything else.
    private static let boundary =
        "(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"

    /// JavaScript's `\s`, which Dart's regular expressions use.
    private static let space =
        #"[\t\n\x{0B}\f\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}]"#

    /// `_scam` in category_rules.dart, matched against the lowercased copy.
    private static let scam = try! NSRegularExpression(
        pattern: "(?:unpaid toll|toll (?:bill|balance|charge)|avoid (?:a )?\\$?[0-9]+ (?:late )?fee"
            + "|on hold due|incomplete address|redeliver|update within|locked|suspended"
            + "|verify your identity|unusual activity|you(?:'ve| have)? won|congratulations"
            + "|claim (?:now|your)|gift card|prize|pre-?approved|no credit check"
            + "|\(boundary)loan\(boundary)"
            + "|crypto|bitcoin|usdt|investment opportunity|\\$[0-9]+(?:/| per )day|part[- ]time job"
            + "|recruiter|work from home|act now|final notice)")

    /// `_strongUpdate` in category_rules.dart, matched against the
    /// lowercased copy.
    private static let strongUpdate = try! NSRegularExpression(
        pattern: "\(boundary)(?:shipped|has shipped|delivered|out for delivery|tracking|track(?:ing)?:"
            + "|order\(space)*#?\(space)*[0-9]|order (?:is |was |has )?(?:confirmed|ready|placed)"
            + "|prescription|\(boundary)rx\(boundary)|refill|pharmacy|claim\\(?s?\\)?|appointment"
            + "|card ending|ending in [0-9]|purchase (?:of|was)|charge (?:of|at)"
            + "|payment (?:of|to|was|received|is due|due)|bill (?:of|is)|autopay"
            + "|\(boundary)flight\(boundary)|boarding|departs|gate [a-z]?[0-9]|reservation|confirmed for"
            + "|table for|check[- ]?in|your room|your driver|is arriving|plate"
            + "|parking|toll|results are|test results|password (?:was|has been) "
            + "(?:changed|reset)|new sign[- ]in|new login|signed in|outage"
            + "|restoration|school is closed|closed tomorrow|weather (?:alert|warning)"
            + "|warning in effect|ready for pickup|is ready|renews? on|balance"
            + "|statement|fraud alert|did you (?:attempt|make|authorize)"
            + "|received|thank you for your (?:payment|order))\(boundary)")

    /// `_link` in category_rules.dart, which does not ignore case: matched
    /// against the text as written.
    private static let link = try! NSRegularExpression(
        pattern: "(?:https?://|www\\.|\(boundary)[A-Za-z0-9_-]+\\.(?:com|net|org|co|ly|example|info|xyz|top)\(boundary))")

    /// The characters `senderKindOf` drops from a sender before reading it
    /// as a number: JavaScript's `\s` and `().-`.
    private static let droppedFromSender: Set<UInt16> = [
        0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0x1680,
        0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200A,
        0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF,
        0x28, 0x29, 0x2E, 0x2D,
    ]

    /// Whether `senderKindOf` reads `sender`, not a saved contact, as
    /// `SenderKind.number`: an ordinary ten-digit number, with or without
    /// "+" and the country code 1, that is not toll-free.
    static func isOrdinaryNumber(_ sender: String) -> Bool {
        var digits = sender.utf16.filter { !droppedFromSender.contains($0) }
        if digits.first == 0x2B /* + */ { digits.removeFirst() }
        guard digits.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return false }
        if digits.count == 11, digits[0] == 0x31 /* 1 */ { digits.removeFirst() }
        guard digits.count == 10 else { return false }
        // Toll-free: 800, 833, 844, 855, 866, 877, 888.
        let tollFree =
            digits[0] == 0x38 && digits[1] == digits[2]
            && (digits[1] == 0x30 || (digits[1] >= 0x33 && digits[1] <= 0x38))
        return !tollFree
    }

    /// What the three patterns find in `text`.
    static func signals(in text: String) -> (scam: Bool, link: Bool, strongUpdate: Bool) {
        let units = Array(text.utf16)
        let lowered = units.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }
        let subject = NSString(characters: lowered, length: lowered.count) as String
        let original = NSString(characters: units, length: units.count) as String
        let whole = NSRange(location: 0, length: units.count)
        return (
            scam.firstMatch(in: subject, range: whole) != nil,
            link.firstMatch(in: original, range: whole) != nil,
            strongUpdate.firstMatch(in: subject, range: whole) != nil
        )
    }

    /// Whether `categorizeChat` sorts a chat with these facts into Junk:
    /// scam words from an ordinary number in a one-to-one SMS chat the user
    /// has not sent `sentForPersonal` messages in, when the message holds
    /// no one-time code, which makes it Codes.
    static func rulesSayJunk(_ facts: Facts) -> Bool {
        if facts.isGroup || facts.savedContact || !facts.isSms { return false }
        if facts.sentCount >= sentForPersonal { return false }
        guard isOrdinaryNumber(facts.sender) else { return false }
        if OneTimeCode.find(in: facts.text) != nil { return false }
        let found = signals(in: facts.text)
        return found.scam && (found.link || !found.strongUpdate)
    }

    // MARK: - What the account stores

    /// Whether a decoded JSON value is the boolean `false`, which a 0 is
    /// not.
    private static func isFalse(_ value: Any?) -> Bool {
        (value as? NSNumber).map { $0 === kCFBooleanFalse } ?? false
    }

    private static func object(_ json: String?) -> [String: Any]? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Whether the switches in the content of the account data event
    /// `dev.threeonetwo.seam.chat_categories` leave Junk on, as
    /// `ChatCategorySettings.isOn` reads them: on unless the master switch
    /// or Junk's own is `false`. No event means on.
    static func junkIsOn(settingsContent json: String?) -> Bool {
        guard let content = object(json) else { return true }
        if isFalse(content["enabled"]) { return false }
        if let categories = content["categories"] as? [String: Any], isFalse(categories["junk"]) {
            return false
        }
        return true
    }

    /// The category the user moved the chat to, from its stored room
    /// account data event `dev.threeonetwo.seam.chat_category`, or nil when
    /// there is none or it names no category (`chatCategoryCorrection`).
    static func correction(roomAccountDataEvent json: String?) -> String? {
        guard let content = object(json)?["content"] as? [String: Any],
            let name = content["category"] as? String,
            ["personal", "updates", "codes", "offers", "junk"].contains(name)
        else { return nil }
        return name
    }

    /// The users the content of the `m.direct` account data event lists
    /// `roomId` under: one for a one-to-one chat, none for a chat that is
    /// not listed.
    static func directPartners(directContent json: String?, roomId: String) -> [String] {
        guard let content = object(json) else { return [] }
        return content.keys.sorted().filter { userId in
            (content[userId] as? [Any])?.contains(where: { $0 as? String == roomId }) ?? false
        }
    }

    /// The bridge `userId` is named like a ghost of, the part of its
    /// localpart before the first underscore, or nil: `bridgeIdOfUser` in
    /// lib/utils/merged_contacts/network_colors.dart.
    static func bridgeId(ofUser userId: String) -> String? {
        guard userId.hasPrefix("@") else { return nil }
        let localpart = userId.dropFirst().prefix { $0 != ":" }
        guard let underscore = localpart.firstIndex(of: "_"), underscore != localpart.startIndex else {
            return nil
        }
        return String(localpart[..<underscore])
    }

    /// What a stored `m.bridge` state event says the room is, as
    /// `RoomBridge.oneToOne` reads it: by `com.beeper.room_type.v2` when
    /// there, where only `dm` is one-to-one, else by `com.beeper.room_type`,
    /// `dm` or `group`. Nil when the event does not say.
    static func bridgeSaysOneToOne(bridgeStateEvent json: String?) -> Bool? {
        guard let content = object(json)?["content"] as? [String: Any] else { return nil }
        if let type = content["com.beeper.room_type.v2"] as? String, !type.isEmpty {
            return type == "dm"
        }
        switch content["com.beeper.room_type"] as? String {
        case "dm": return true
        case "group": return false
        default: return nil
        }
    }

    /// Whether the content of the `im.fluffychat.merged_contacts` account
    /// data event lists `roomId` in a contact that was not removed. The app
    /// asks more of a merged contact (two rooms it still has), so this says
    /// saved for some chats the app does not, which only keeps their pushes
    /// loud.
    static func isInMergedContact(contactsContent json: String?, roomId: String) -> Bool {
        guard let contacts = object(json)?["contacts"] as? [String: Any] else { return false }
        for case let contact as [String: Any] in contacts.values {
            if contact["removed"] as? Bool == true { continue }
            if let rooms = contact["rooms"] as? [Any], rooms.contains(where: { $0 as? String == roomId }) {
                return true
            }
        }
        return false
    }

    /// Whether a stored event is a message `userId` sent, as
    /// `SentCounts._isSent` counts them.
    static func isSent(storedEvent json: String?, by userId: String) -> Bool {
        guard let event = object(json),
            event["sender"] as? String == userId,
            let type = event["type"] as? String
        else { return false }
        return ["m.room.message", "m.room.encrypted", "m.sticker"].contains(type)
    }

    /// The event IDs a stored timeline fragment lists.
    static func eventIds(timelineFragment json: String?) -> [String] {
        guard let data = json?.data(using: .utf8),
            let list = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
        else { return [] }
        return list.compactMap { $0 as? String }
    }
}
