import Foundation

/// Splits a transcript into one piece of speech per annotation click.
///
/// What was said since the previous bubble goes into the bubble of the next click, with the
/// end of the sentence that is in progress at that click. A click that comes before any new
/// speech takes what is said after it instead, up to the sentence in progress at the
/// following click. So both "I talk, then I point" and "I point, then I talk" work, and the
/// function gives a stable answer when it is called again with more words during a live session.
public enum Segmenter {
    /// - Returns: the words of each bubble, and the words not attached to any bubble yet.
    public static func split(words: [Word], clicksMs: [Int],
                             windowMs: Int = 4000, pauseMs: Int = 350) -> (bubbles: [[Word]], rest: [Word]) {
        let count = words.count
        var cuts: [Int] = []
        var previous = 0
        for (i, click) in clicksMs.enumerated() {
            let next = i + 1 < clicksMs.count ? clicksMs[i + 1] : Int.max
            var cut = previous
            while cut < count, words[cut].start <= click { cut += 1 }

            if cut > previous {
                // Talked, then clicked: also take the end of the sentence in progress.
                while cut < count, words[cut].start < next, words[cut].start <= click + windowMs,
                      !isSentenceStart(words, cut, pauseMs) {
                    cut += 1
                }
            } else {
                // Clicked first: take what follows, until the next click.
                while cut < count, words[cut].start < next { cut += 1 }
                if next != Int.max, cut > previous {
                    // A sentence in progress at the next click belongs to that click.
                    let straddles = words[cut - 1].end > next
                    let continues = cut < count && !isSentenceStart(words, cut, pauseMs)
                    if straddles || continues {
                        var j = cut - 1
                        while j > previous, !isSentenceStart(words, j, pauseMs), words[j].start >= next - windowMs {
                            j -= 1
                        }
                        if isSentenceStart(words, j, pauseMs), words[j].start >= next - windowMs { cut = j }
                    }
                }
            }
            cuts.append(cut)
            previous = cut
        }

        var bubbles: [[Word]] = []
        var start = 0
        for cut in cuts {
            bubbles.append(Array(words[start..<cut]))
            start = cut
        }
        return (bubbles, Array(words[start...]))
    }

    /// The end of a text, cut at a word, for a place that only has room for the latest words.
    public static func tail(_ text: String, limit: Int) -> String {
        let end = text.suffix(limit)
        guard end.startIndex != text.startIndex else { return text }
        guard let space = end.firstIndex(of: " ") else { return "…" + end }
        return "…" + end[end.index(after: space)...]
    }

    public static func text(_ words: [Word]) -> String {
        words.map(\.text).joined(separator: " ")
    }

    private static func isSentenceStart(_ words: [Word], _ j: Int, _ pauseMs: Int) -> Bool {
        if j == 0 { return true }
        let before = words[j - 1]
        if words[j].start - before.end >= pauseMs { return true }
        if let last = before.text.last, ".?!…".contains(last) { return true }
        return false
    }
}
