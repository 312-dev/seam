import Cocoa
import FlutterMacOS

/// Checks the message input's spelling with `NSSpellChecker` for
/// lib/utils/mac_spell_check.dart. Flutter's macOS embedding has no spell
/// check service, so without this the composer underlines nothing.
///
/// `check` takes `[languageTag, text]` and answers a list of maps with
/// `startIndex`, `endIndex` and up to five `suggestions`, misspellings only.
/// The language follows System Settings (Keyboard, Text Input, Spelling), as
/// in other Mac apps, so the tag Flutter sends is not used. `learn` adds a
/// word to the user's dictionary; `ignore` accepts it for this run of Seam,
/// through one spell document tag that every check uses.
enum SpellCheckChannel {
  static let name = "chat.fluffy.fluffychat/spell_check"
  private static let maxSuggestions = 5
  private static var documentTag = NSSpellChecker.uniqueSpellDocumentTag()
  private static var channel: FlutterMethodChannel?

  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "check":
        guard let args = call.arguments as? [Any], args.count == 2,
          let text = args[1] as? String
        else {
          result(
            FlutterError(code: "bad_args", message: "Expected [languageTag, text].", details: nil))
          return
        }
        result(check(text))
      case "learn":
        guard let word = call.arguments as? String else {
          result(FlutterError(code: "bad_args", message: "Expected a word.", details: nil))
          return
        }
        NSSpellChecker.shared.learnWord(word)
        result(nil)
      case "ignore":
        guard let word = call.arguments as? String else {
          result(FlutterError(code: "bad_args", message: "Expected a word.", details: nil))
          return
        }
        NSSpellChecker.shared.ignoreWord(word, inSpellDocumentWithTag: documentTag)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private static func check(_ text: String) -> [[String: Any]] {
    let checker = NSSpellChecker.shared
    let length = (text as NSString).length
    var orthography: NSOrthography?
    var wordCount = 0
    let results = checker.check(
      text,
      range: NSRange(location: 0, length: length),
      types: NSTextCheckingResult.CheckingType.spelling.rawValue,
      options: nil,
      inSpellDocumentWithTag: documentTag,
      orthography: &orthography,
      wordCount: &wordCount)
    let language = orthography?.dominantLanguage ?? checker.language()
    return results.compactMap { found in
      guard found.resultType == .spelling, found.range.length > 0 else { return nil }
      let guesses =
        checker.guesses(
          forWordRange: found.range, in: text, language: language,
          inSpellDocumentWithTag: documentTag) ?? []
      return [
        "startIndex": found.range.location,
        "endIndex": found.range.location + found.range.length,
        "suggestions": Array(guesses.prefix(maxSuggestions)),
      ]
    }
  }
}
