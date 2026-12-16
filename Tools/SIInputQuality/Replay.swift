import Foundation
@testable import SICore

struct Query: Decodable {
    let id, input, context, language: String
    let references: [String]
    let correction: Bool
}

struct Observation: Encodable {
    let id: String
    let engineRank, windowRank: Int?
    let pageSize: Int
    let microseconds: Int
    var selections: Int?
}

@main
enum Replay {
    static func measure(_ query: Query) -> Observation {
        var session = InputSession(candidateGeneration: .deferred)
        session.configure(languages: [.simplifiedChinese, .english],
                          pinyinCorrectionMode: query.correction ? .conservative : .off)
        var window = CandidateSelection()
        let start = DispatchTime.now().uptimeNanoseconds
        session.setPrecedingText(query.context.isEmpty ? nil : query.context)
        session.append(query.input)
        session.resolveCandidates()
        window.update(session.candidates)
        let elapsed = DispatchTime.now().uptimeNanoseconds - start

        var output = ""
        var count = 0
        func matches(_ candidate: InputCandidate) -> Bool {
            guard !candidate.isLiteral, !candidate.hasCompletion, !candidate.hasLiteralSegments,
                  !candidate.text.isEmpty else { return false }
            let language = candidate.isMixed ? "mixed" : candidate.language?.rawValue
            guard query.language == "mixed" || query.language == language else { return false }
            if query.language == "mixed" && count == 0 && !candidate.isPartial && !candidate.isMixed {
                return false
            }
            let bytes = (output + candidate.text).utf8
            return query.references.contains {
                candidate.isPartial ? $0.utf8.count > bytes.count && $0.utf8.starts(with: bytes)
                    : $0.utf8.elementsEqual(bytes)
            }
        }
        func rank(_ candidates: [InputCandidate]) -> Int? {
            candidates.firstIndex { !$0.isPartial && matches($0) }.map { $0 + 1 }
        }
        var result = Observation(id: query.id, engineRank: rank(session.candidates),
                                 windowRank: rank(window.candidates), pageSize: window.visiblePageSize,
                                 microseconds: Int(elapsed / 1000))
        while !session.buffer.isEmpty {
            precondition(session.pendingCandidateRequest == nil)
            precondition(window.candidates.contains { $0.isLiteral && $0.text.utf8.elementsEqual(session.buffer.utf8) })
            // Prefer a whole match, then the longest matching output prefix in window order.
            var choice: InputCandidate?
            for item in window.candidates where matches(item) {
                if !item.isPartial { choice = item; break }
                if item.text.utf8.count > (choice?.text.utf8.count ?? 0) { choice = item }
            }
            guard let choice else { return result }
            let previous = session.buffer
            let commit = session.commitResult(choice, reason: window.confirmationReason(for: choice))
            precondition(commit.candidate != nil && !commit.input.isEmpty &&
                         (commit.input + session.buffer).utf8.elementsEqual(previous.utf8) &&
                         commit.text.utf8.elementsEqual(choice.text.utf8))
            output += commit.text
            count += 1
            if !session.buffer.isEmpty {
                session.setPrecedingText(query.context + output)
                session.resolveCandidates()
                window.update(session.candidates)
            }
        }
        precondition(query.references.contains { $0.utf8.elementsEqual(output.utf8) })
        result.selections = count
        return result
    }

    static func main() throws {
        guard RustConversion.shared != nil else { throw CocoaError(.fileReadCorruptFile) }
        _ = measure(Query(id: "warmup", input: "nihao", context: "", language: "zh-Hans",
                          references: ["你好"], correction: false))
        let encoder = JSONEncoder()
        while let line = readLine() {
            let query = try JSONDecoder().decode(Query.self, from: Data(line.utf8))
            let observation = measure(query)
            FileHandle.standardOutput.write(try encoder.encode(observation))
            FileHandle.standardOutput.write(Data([10]))
        }
    }
}
