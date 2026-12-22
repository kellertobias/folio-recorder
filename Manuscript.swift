import Foundation

// Fit a short spoken passage anywhere in a long manuscript. Voting on rare
// words bounds the number of cells even when a whole book is attached.
struct Manuscript {
  let tokens: [String]
  let keys: [String]
  private let locations: [String: [Int]]

  init(_ text: String) {
    tokens = text.split { $0.isWhitespace || "–—".contains($0) }.map(String.init)
      .filter { !Word.normalize($0).isEmpty }
    keys = tokens.map(Word.normalize)
    var index = [String: [Int]]()
    for (i, key) in keys.enumerated() { index[key, default: []].append(i) }
    locations = index
  }

  struct Alignment {
    // One manuscript position per heard word. nil is an extra spoken word.
    let positions: [Int?]
    let hits: Int
    let score: Int
    var ambiguous = false
    var first: Int? { positions.compactMap { $0 }.first }
    var last: Int? { positions.compactMap { $0 }.last }
  }

  func align(_ words: [Word], near: Int? = nil) -> Alignment? {
    guard !words.isEmpty, !keys.isEmpty else { return nil }
    let heard = words.map { $0.key }
    var votes = [Int: Int]()
    for (i, key) in heard.enumerated() {
      guard let matches = locations[key], matches.count <= 512 else { continue }
      for j in matches { votes[j - i, default: 0] += matches.count < 8 ? 3 : 1 }
    }
    var seeds = votes.keys.sorted {
      let a = votes[$0]!
      let b = votes[$1]!
      return a == b ? $0 < $1 : a > b
    }
    if let near { seeds.insert(near, at: 0) }
    if keys.count <= 240 { seeds = [0] }
    var ranges = [Range<Int>]()
    for seed in seeds {
      let range =
        keys.count <= 240
        ? keys.indices : max(0, seed - 12)..<min(keys.count, seed + heard.count + 12)
      if ranges.contains(where: {
        $0.contains(max(0, seed - 5)) && $0.contains(min(keys.count - 1, seed + heard.count + 5))
      }) {
        continue
      }
      ranges.append(range)
      if ranges.count == 6 { break }
    }
    var best: Alignment?
    for range in ranges {
      let width = range.count + 1
      var path = [UInt8](repeating: 0, count: (heard.count + 1) * width)
      var row = [Int](repeating: 0, count: width)
      for (i, key) in heard.enumerated() {
        var next = [Int](repeating: 0, count: width)
        next[0] = -4 * (i + 1)
        for j in 1..<width {
          let pair = row[j - 1] + (key == keys[range.lowerBound + j - 1] ? 5 : -3)
          let extra = row[j] - 4
          let skipped = next[j - 1] - 4
          let score = max(pair, extra, skipped)
          next[j] = score
          path[(i + 1) * width + j] = score == pair ? 1 : score == extra ? 2 : 3
        }
        row = next
      }
      let high = row.max()!
      guard high >= 1, high >= (best?.score ?? 0) else { continue }
      for finish in row.indices where row[finish] == high {
        var i = heard.count
        var j = finish
        var positions = [Int?](repeating: nil, count: i)
        var hits = 0
        while i > 0 && j > 0 {
          let step = path[i * width + j]
          if step != 2 { j -= 1 }
          if step != 3 { i -= 1 }
          if step == 1 {
            let at = range.lowerBound + j
            positions[i] = at
            if heard[i] == keys[at] { hits += 1 }
          }
        }
        var result = Alignment(positions: positions, hits: hits, score: high)
        if let old = best, old.score == high {
          if old.first == result.first { continue }
          result.ambiguous = true
          if abs((old.first ?? 0) - (near ?? 0)) <= abs((result.first ?? 0) - (near ?? 0)) {
            best?.ambiguous = true
            continue
          }
        }
        best = result
      }
    }
    return best
  }

  enum Decision: Equatable {
    case replace(Int, Int)
    case review, unknown
  }
  // Insist on evidence from both sides of the click. The restart must cover
  // the discarded words and agree with the text at least as well as take one.
  func decision(_ before: [Word], _ after: [Word]) -> Decision {
    guard let a = align(before), let b = align(after, near: a.first),
      let start = b.first, let end = a.last, let newEnd = b.last,
      a.hits >= 2, b.hits >= 2
    else { return .unknown }
    guard !a.ambiguous, !b.ambiguous, b.positions.first == start,
      start <= end, newEnd >= end, let i = a.positions.firstIndex(of: start)
    else { return .review }
    let old = i..<before.count
    let shared = old.compactMap { a.positions[$0] }.filter { b.positions.contains($0) }
    let exact = old.filter { k in
      guard let j = a.positions[k], let l = b.positions.firstIndex(of: j) else { return false }
      return before[k].key == keys[j] && after[l].key == keys[j]
    }.count
    guard shared.count >= 2, exact >= 2,
      let last = b.positions.lastIndex(where: { ($0 ?? Int.max) <= end })
    else { return .review }
    func mistakes(_ words: [Word], _ alignment: Alignment, _ range: ClosedRange<Int>) -> Int {
      var cost = end - start + 1
      for k in range {
        if let j = alignment.positions[k] {
          if keys[j] == words[k].key { cost -= 1 }
        } else {
          cost += 1
        }
      }
      return cost
    }
    let previous = mistakes(before, a, i...(before.count - 1))
    let replacement = mistakes(after, b, 0...last)
    guard replacement <= previous, replacement <= max(1, exact / 3),
      previous <= max(2, exact), after[0].key == keys[start] || before[i].key == after[0].key
    else { return .review }
    return .replace(i, exact)
  }
}

struct ReadingWord {
  let word: Word
  let position: Int?
  let differs: Bool
  let missing: String
}

extension Manuscript {
  func reading(_ words: [Word], near: Int?) -> [ReadingWord] {
    let alignment = align(words, near: near)
    var previous: Int?
    return words.enumerated().map { i, w in
      let pos = alignment?.positions[i]
      var missing = ""
      if let j = pos {
        if let p = previous, j > p + 1 { missing = tokens[(p + 1)..<j].joined(separator: " ") }
        previous = j
      }
      return ReadingWord(
        word: w, position: pos,
        differs: alignment != nil && (pos.map { keys[$0] != w.key } ?? true), missing: missing)
    }
  }
}

extension Array where Element == ReadingWord {
  func indexAt(_ t: Double) -> Int {
    var low = 0
    var high = count
    while low < high {
      let mid = low + (high - low) / 2
      if self[mid].word.time <= t { low = mid + 1 } else { high = mid }
    }
    return Swift.max(0, low - 1)
  }
}
