import Foundation
import NaturalLanguage

nonisolated struct TranscribedWord: Sendable, Equatable {
  let text: String
  let normalized: String
  let start: TimeInterval
  let end: TimeInterval
}

nonisolated enum ReadAlongText {
  private static let abbreviationExpansions: [String: String] = [
    "mr": "mister", "mrs": "missus", "ms": "miss", "dr": "doctor",
    "st": "saint", "prof": "professor", "vs": "versus", "etc": "etcetera",
  ]

  static func isCJK(_ scalar: UnicodeScalar) -> Bool {
    switch scalar.value {
    case 0x3000...0x303F,  // CJK Symbols and Punctuation
      0x3040...0x309F,  // Hiragana
      0x30A0...0x30FF,  // Katakana
      0x31F0...0x31FF,  // Katakana Phonetic Extensions
      0x3400...0x4DBF,  // CJK Unified Ideographs Extension A
      0x4E00...0x9FFF,  // CJK Unified Ideographs
      0xF900...0xFAFF,  // CJK Compatibility Ideographs
      0xFF00...0xFFEF,  // Halfwidth and Fullwidth Forms
      0x20000...0x2A6DF:  // CJK Unified Ideographs Extension B
      true
    default:
      false
    }
  }

  static func containsScriptWithoutSpaces(_ text: some StringProtocol) -> Bool {
    text.unicodeScalars.contains { scalar in
      switch scalar.value {
      case 0x0E00...0x0E7F,  // Thai
        0x0E80...0x0EFF,  // Lao
        0x1000...0x109F,  // Myanmar
        0x1780...0x17FF,  // Khmer
        0x3040...0x309F,  // Hiragana
        0x30A0...0x30FF,  // Katakana
        0x31F0...0x31FF,  // Katakana Phonetic Extensions
        0x3400...0x4DBF,  // CJK Extension A
        0x4E00...0x9FFF,  // CJK Unified Ideographs
        0xF900...0xFAFF,  // CJK Compatibility Ideographs
        0xFF65...0xFF9F,  // Halfwidth Katakana
        0x20000...0x2A6DF:  // CJK Extension B
        true
      default:
        false
      }
    }
  }

  private static func containsCJK(_ text: some StringProtocol) -> Bool {
    text.unicodeScalars.contains(where: isCJK)
  }

  private static func katakanaToHiragana(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(text.unicodeScalars.count)
    for scalar in text.unicodeScalars {
      if (0x30A1...0x30F6).contains(scalar.value),
        let hiragana = UnicodeScalar(scalar.value - 0x60)
      {
        scalars.append(hiragana)
      } else {
        scalars.append(scalar)
      }
    }
    return String(scalars)
  }

  static func normalize(_ token: some StringProtocol) -> String {
    if containsCJK(token) {
      // Preserve Japanese dakuten/handakuten (は/ば/ぱ) while normalizing width and case.
      let folded = token.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
      let hiragana = katakanaToHiragana(folded)
      let alphanumerics = hiragana.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
      let stripped = String(String.UnicodeScalarView(alphanumerics))
      return abbreviationExpansions[stripped] ?? stripped
    }

    let folded = token.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    let alphanumerics = folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
    let stripped = String(String.UnicodeScalarView(alphanumerics))
    return abbreviationExpansions[stripped] ?? stripped
  }

  static func normalizedWords(in text: String) -> [String] {
    normalizedWordsWithRanges(in: text).map(\.word)
  }

  static func normalizedWordsWithRanges(in text: String) -> [(word: String, range: Range<String.Index>)] {
    guard containsScriptWithoutSpaces(text) else {
      return text.wordTokens.compactMap { token in
        let word = normalize(token)
        return word.isEmpty ? nil : (word: word, range: token.startIndex..<token.endIndex)
      }
    }

    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.string = text
    var results: [(word: String, range: Range<String.Index>)] = []
    tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
      let word = normalize(text[range])
      if !word.isEmpty {
        results.append((word: word, range: range))
      }
      return true
    }
    return results
  }
}

nonisolated private extension StringProtocol {
  var wordTokens: [SubSequence] {
    split(whereSeparator: { !$0.isLetter && !$0.isNumber })
  }
}
