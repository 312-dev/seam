//
//  OneTimeCode.swift
//  Notification Service Extension
//

import Foundation

/// Finds the one-time passcode in a message, so that a push for one gets
/// the Copy code button (`NotificationService.oneTimeCode(of:ownUserId:now:)`)
/// and is not taken for Junk (`ChatJunk.rulesSayJunk`).
///
/// This is a port of `findOneTimeCode` in lib/utils/one_time_code.dart,
/// which picks the buttons of every notification the app shows itself. The
/// two must give the same answer for every text: change them together, and
/// run the cases of test/utils/one_time_code_test.dart through this file
/// with scripts/check_one_time_code_swift.py.
///
/// The Dart regular expressions work on UTF-16 code units with ASCII `\d`,
/// `\w` and `\b`, ASCII-only case folding and JavaScript's `\s`. ICU's
/// classes are wider, so the patterns here spell those classes out, match
/// against a copy of the text with only A to Z lowercased, and test single
/// characters by code unit.
enum OneTimeCode {
    /// JavaScript's `\s`, which Dart's regular expressions use.
    private static let space =
        #"[\t\n\x{0B}\f\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}]"#

    /// Not preceded or followed by an ASCII word character: Dart's `\b`
    /// next to a word character.
    private static let notWordBefore = "(?<![A-Za-z0-9_])"
    private static let notWordAfter = "(?![A-Za-z0-9_])"

    /// Words that say a number nearby is a one-time passcode.
    private static let keyword = try! NSRegularExpression(
        pattern: notWordBefore
            + "(?:codes?|otp|passcodes?|pass code|verification|verify|pin|one[- ]time|2fa|is your)"
            + notWordAfter)

    /// "Enter 604117 to sign in", "Use 5521 for login": a verb that puts
    /// the number in front of signing in counts as a keyword.
    private static let signInPhrase = try! NSRegularExpression(
        pattern: notWordBefore + "(?:enter|use)\(space)+[0-9]{4,8}\(space)+(?:to|for)\(space)+"
            + "(?:sign|log)(?:\(space)|-)?in" + notWordAfter)

    /// The keywords a code of letters and digits must be near. "is your"
    /// and "verify" are left out: they sit next to order and account numbers.
    private static let passcodeKeyword = try! NSRegularExpression(
        pattern: notWordBefore + "(?:codes?|otp|passcodes?|pass code|verification|pin)" + notWordAfter)

    /// A code of capital letters and digits, 6 to 8 of them or two groups
    /// of 3 or 4 joined by a hyphen ("7Q2X9B", "A7K-39Q"), standing on its
    /// own: not after "#", which marks an order or reference number. Matched
    /// against the text as written, not the lowercased copy.
    private static let alphanumericCode = try! NSRegularExpression(
        pattern: "(?<![A-Za-z0-9_#-])(?:[A-Z0-9]{3,4}-[A-Z0-9]{3,4}|[A-Z0-9]{6,8})(?![A-Za-z0-9_-])")

    /// Promotion words that make a code of letters and digits a coupon
    /// ("Use code THANKS10 for 10% off").
    private static let promotion = try! NSRegularExpression(
        pattern: notWordBefore + "(?:promo|coupon|discount|use code|with code|off)" + notWordAfter + "|%")

    /// A run of digits, its groups joined by single spaces or hyphens, so
    /// "123 456", "555-123-4567" and "2024-05-12" are each one run.
    private static let digitRun = try! NSRegularExpression(pattern: "[0-9]+(?:[ -][0-9]+)*")

    /// Text after a number that makes it an amount.
    private static let amountAfter = try! NSRegularExpression(
        pattern: "^\(space)*(?:%|(?:usd|eur|gbp|dollars?|euros?|pounds?|k|m)\(notWordAfter))")

    /// What may stand between a keyword and the number it introduces. `\z`,
    /// because ICU's `$` also matches before a final line break, which
    /// Dart's does not.
    private static let introducer = try! NSRegularExpression(
        pattern: "^\(space)*(?:[:#-]\(space)*|is\(space)+)?\\z")

    /// How far a code may be from its keyword, in UTF-16 code units.
    private static let maxKeywordDistance = 40

    /// Dart's `String.trimRight` whitespace.
    private static let trimmed: Set<UInt16> = [
        0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, 0x1680,
        0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007, 0x2008, 0x2009, 0x200A,
        0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF,
    ]

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }
    private static func isLetter(_ unit: UInt16) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
    }
    private static func isWord(_ unit: UInt16) -> Bool {
        isDigit(unit) || isLetter(unit) || unit == 0x5F
    }
    private static func isIn(_ unit: UInt16, _ characters: String) -> Bool {
        characters.utf16.contains(unit)
    }

    /// The one-time passcode in `text`, or nil if there is none.
    ///
    /// A code is 4 to 8 digits, or two groups of 3 or 4 digits split by a
    /// space or hyphen ("123 456"), within a few words of a keyword such as
    /// "code", "OTP", "PIN", "verification" or "is your", or put in front of
    /// signing in ("Enter 604117 to sign in"). Numbers that read as part of
    /// a phone number, a date, a price or another longer number are
    /// skipped, and so is a bare year unless the keyword introduces it
    /// ("code: 2024"). A digit code comes back as digits only.
    ///
    /// A code of capital letters and digits ("7Q2X9B", "A7K-39Q") needs at
    /// least two digits and a letter, a passcode keyword such as "code" or
    /// "PIN" within the same few words, and no promotion words in the text
    /// ("promo", "% off"). It comes back as written, hyphen included.
    ///
    /// When several candidates qualify, the one closest to a keyword wins.
    static func find(in text: String) -> String? {
        let units = Array(text.utf16)
        let lowered = units.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }
        let subject = NSString(characters: lowered, length: lowered.count)
        let original = NSString(characters: units, length: units.count)
        let whole = NSRange(location: 0, length: subject.length)

        let keywords =
            (keyword.matches(in: subject as String, range: whole)
            + signInPhrase.matches(in: subject as String, range: whole)).map(\.range)
        if keywords.isEmpty { return nil }

        var best: String?
        var bestDistance = maxKeywordDistance + 1
        func consider(_ code: String, _ run: NSRange, _ near: [NSRange]) {
            for keyword in near {
                let distance = distanceBetween(keyword, run)
                if distance >= bestDistance { continue }
                if isYear(code) && !introduces(subject, keyword, run) { continue }
                best = code
                bestDistance = distance
            }
        }

        for match in digitRun.matches(in: subject as String, range: whole) {
            if let code = codeOfRun(units, subject, match.range) {
                consider(code, match.range, keywords)
            }
        }
        if promotion.firstMatch(in: subject as String, range: whole) == nil {
            let passcodeKeywords = passcodeKeyword.matches(in: subject as String, range: whole).map(\.range)
            for match in alphanumericCode.matches(in: original as String, range: whole) {
                let code = original.substring(with: match.range)
                let digits = code.utf16.filter(isDigit).count
                if digits < 2 || !code.utf16.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) { continue }
                consider(code, match.range, passcodeKeywords)
            }
        }
        return best
    }

    /// How many code units lie between `keyword` and `run`, 0 if they overlap.
    private static func distanceBetween(_ keyword: NSRange, _ run: NSRange) -> Int {
        keyword.upperBound <= run.location
            ? run.location - keyword.upperBound
            : keyword.location >= run.upperBound
                ? keyword.location - run.upperBound
                : 0
    }

    /// The digits of `run` if its shape and surroundings fit a code.
    private static func codeOfRun(_ units: [UInt16], _ subject: NSString, _ run: NSRange) -> String? {
        let groups = subject.substring(with: run).split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == " " || $0 == "-" })
        let digits = groups.joined()
        if groups.count == 1 {
            if digits.count < 4 || digits.count > 8 { return nil }
        } else if groups.count != 2 || groups.contains(where: { $0.count < 3 || $0.count > 4 }) {
            return nil
        }

        let before: UInt16? = run.location == 0 ? nil : units[run.location - 1]
        let after: UInt16? = run.upperBound == units.count ? nil : units[run.upperBound]
        // Glued to a word or symbol: "x1234", "$1234", "+1234", "(555)", or
        // part of a date, decimal or path: "12/05", "1,234", "1.5", "10:30".
        if let before, isWord(before) || isIn(before, "$€£¥+(/.,:") { return nil }
        if let after, isWord(after) || after == 0x25 /* % */ { return nil }
        if let after, isIn(after, "/.,:"), run.upperBound + 1 < units.count,
            isDigit(units[run.upperBound + 1])
        {
            return nil
        }
        // "G-123456" is a code; "12-123456" was already one run.
        if before == 0x2D /* - */, run.location >= 2, !isLetter(units[run.location - 2]) {
            return nil
        }
        // The tail of a longer number: "(555) 123-4567", "$ 1234".
        var end = run.location
        while end > 0 && trimmed.contains(units[end - 1]) { end -= 1 }
        if end > 0 {
            let last = units[end - 1]
            if isDigit(last) || isIn(last, ")$€£¥") { return nil }
        }
        let rest = NSRange(location: run.upperBound, length: units.count - run.upperBound)
        if amountAfter.firstMatch(in: subject as String, range: rest) != nil { return nil }
        return digits
    }

    private static func isYear(_ code: String) -> Bool {
        guard code.count == 4, let value = Int(code) else { return false }
        return value >= 1900 && value <= 2099
    }

    /// Whether `keyword` directly introduces `run`, as in "code 2024",
    /// "PIN: 2024" or "code is 2024".
    private static func introduces(_ subject: NSString, _ keyword: NSRange, _ run: NSRange) -> Bool {
        guard keyword.upperBound <= run.location else { return false }
        let between = NSRange(location: keyword.upperBound, length: run.location - keyword.upperBound)
        return introducer.firstMatch(in: subject as String, range: between) != nil
    }
}
