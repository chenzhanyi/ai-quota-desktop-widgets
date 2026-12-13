// Fixture process only. Never linked into the app. Only receives synthetic events on stdin.
import Foundation
@main struct IslandDriver {
    static func main() throws {
        let event = try JSONDecoder().decode(IslandEvent.self, from: FileHandle.standardInput.readDataToEndOfFile())
        let card=TaskCard(event)
        guard event.acceptable else { exit(1) }
        if event.kind == .done { return }
        let result:[String:Any]?
        if event.kind == .approval { result=card.submission("decline") }
        else {
            guard card.drafts.count==3,event.questions[2].allowOther else { exit(3) }
            card.pick(0,0);card.pick(1,0);card.pick(1,1)
            if event.questions[2].mode != "text" { card.pick(2,nil) }
            card.drafts[2].text="AQ"
            result=card.submission("answers")
        }
        guard let result, card.submission("answers")==nil else { exit(4) }
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:result))
    }
}
