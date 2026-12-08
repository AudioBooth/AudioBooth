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
    case 0x3000...0x30FF,
      0x31F0...0x31FF,
      0x3400...0x4DBF,
      0x4E00...0x9FFF,
      0xF900...0xFAFF,
      0xFF00...0xFFEF,
      0x20000...0x2A6DF:
      true
    default:
      false
    }
  }

  private static func containsScriptWithoutSpaces(_ text: some StringProtocol) -> Bool {
    text.unicodeScalars.contains { scalar in
      if isCJK(scalar) {
        return true
      }
      switch scalar.value {
      case 0x0E00...0x0EFF,
        0x1000...0x109F,
        0x1780...0x17FF:
        return true
      default:
        return false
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
    let normalized: String
    if containsCJK(token) {
      let folded = token.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
      normalized = katakanaToHiragana(folded)
    } else {
      normalized = token.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
    }
    let alphanumerics = normalized.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
    let stripped = String(String.UnicodeScalarView(alphanumerics))
    return abbreviationExpansions[stripped] ?? stripped
  }

  static func makeTokenizer(language: String? = nil) -> NLTokenizer {
    let tokenizer = NLTokenizer(unit: .word)
    if let language, !language.isEmpty {
      let nlLanguage = NLLanguage(rawValue: language)
      if nlLanguage != .undetermined {
        tokenizer.setLanguage(nlLanguage)
      }
    }
    return tokenizer
  }

  static func normalizedWords(in text: String) -> [String] {
    normalizedWordsWithRanges(in: text).map(\.word)
  }

  static func normalizedWordsWithRanges(
    in text: String,
    tokenizer: NLTokenizer? = nil
  ) -> [(word: String, range: Range<String.Index>)] {
    guard containsScriptWithoutSpaces(text) else {
      return text.wordTokens.compactMap { token in
        let word = normalize(token)
        return word.isEmpty ? nil : (word: word, range: token.startIndex..<token.endIndex)
      }
    }

    let tokenizer = tokenizer ?? NLTokenizer(unit: .word)
    tokenizer.string = text
    defer { tokenizer.string = nil }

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
