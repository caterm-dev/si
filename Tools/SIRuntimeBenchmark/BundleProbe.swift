// Run each case in a fresh simulator process to exercise RustConversion.shared.
import Foundation
import SICore

@main
struct BundleProbe {
    static func main() async {
        let ready = await CandidateEngine.prepareResources()
        let kind = Bundle.main.bundleURL.pathExtension
        precondition(kind == CommandLine.arguments[1])
        precondition(ready == (CommandLine.arguments[2] == "ready"))

        var session = InputSession()
        session.configure(languages: [.english, .simplifiedChinese], pinyinCorrectionMode: .conservative)
        session.append("nihao")
        precondition(session.candidates.contains { $0.text == "你好" } == ready)
        precondition(session.candidates.contains { $0.isLiteral && $0.text == "nihao" })
        precondition(session.commit() == "nihao")
        guard ready else { return }

        session.append("he")
        precondition(session.candidates.contains { $0.language == .simplifiedChinese })
        precondition(session.candidates.contains { $0.language == .english })
        precondition(session.candidates.contains { $0.isLiteral })
        session.reset()
        session.append("nihoa")
        precondition(session.candidates.contains { $0.isPinyinCorrection && $0.text == "你好" })
        session.reset()
        session.append("biruzhege")
        guard let prefix = session.candidates.first(where: { $0.text == "比如" && $0.isPartial }) else {
            preconditionFailure("Missing prefix")
        }
        session.trimCaches()
        precondition(session.commit(prefix) == "比如" && session.buffer == "zhege")
        let next = await CandidateEngine.nextWords(after: "我")
        precondition(next.contains("想"))
    }
}
