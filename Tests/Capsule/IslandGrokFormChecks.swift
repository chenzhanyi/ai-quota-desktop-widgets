// Synthetic only. Does not look at any windows or connect to any account.
import Foundation

@main struct GrokFormChecks {
    static func check(_ ok:Bool,_ label:String) {
        guard ok else { print("FAIL "+label); exit(1) }
        print("PASS "+label)
    }
    static func main() throws {
        func step(_ title:String = "報告內容",_ labels:[String] = ["摘要","圖表","附錄"],
                  _ multi:Bool = true,_ other:Bool = false,_ progress:String = "第 2 步，共 3 步",
                  _ next:String = "下一步",selected:Set<Int> = [],text:String = "") -> GrokStep? {
            try? GrokStep(title:title,labels:labels,multiple:multi,hasText:other,progress:progress,
                          next:next,selected:selected,text:text)
        }
        let multi = step()!
        let single = step("報告語言",["繁體中文","English"],false,false,"Step 1 of 3","Next")!
        let free = step("備註",["無備註"],false,true,"第 3 步，共 3 步","完成")!
        check(single.number == 1 && single.total == 3 && single.question.mode == "single","single choice from English progress")
        check(multi.question.mode == "multiple" && multi.number == 2,"multiple choice from Chinese progress")
        check(free.question.allowOther && free.number == free.total,"final step supports a custom answer")
        check(step("備註",[],false,true,"Step 1 of 1","Submit")?.question.mode == "text","one step free response")
        check(step("備註",[],false,false) == nil,"receipt without controls is not a question")
        check(["第 0 步，共 3 步","第 4 步，共 3 步","Step 1 of 13","Step 1 of 3 more","2/3"].allSatisfy {
            GrokStep.progress($0) == nil
        },"ambiguous or unbounded progress")
        check(["完成","跳過","Allow","批准","傳送訊息"].allSatisfy {
            step("選擇",["一"],false,false,"Step 1 of 3",$0) == nil
        },"never accept skip, approval, chat send or early final action")
        check(step("選擇",["一"],false,false,"Step 3 of 3","Next") == nil,"final step needs a matching action")
        check(step("選擇",["一","一"]) == nil && step("選擇",["一","一（推薦）"]) == nil,"duplicate or visually colliding choices")
        check(step("請提供密碼") == nil && step("選擇",["Approve","Cancel"]) == nil &&
              step("API key") == nil && step("授權") == nil,"sensitive prompts and permission choices")
        check(step("選擇",["A\u{202e}B"]) == nil,"bidirectional override")
        check(!multi.matches(step("報告內容",["圖表","摘要","附錄"])!) && !multi.matches(single),"changed content, order or type")
        let picks = Draft(selected:[0,1])
        check(!single.accepts(picks) && multi.accepts(picks) && !multi.accepts(Draft()),"single and multiple selection limits")
        check(!multi.accepts(Draft(selected:[99])) && !multi.accepts(Draft(selected:[-1])),"out of range input")
        let note = Draft(custom:true,text:"AQ")
        check(free.accepts(note) && !multi.accepts(note) && !free.accepts(Draft(custom:true,text:"無備註")),"custom input only in permitted field")
        check(!free.accepts(Draft(custom:true,text:String(repeating:"a",count:501))) &&
              !free.accepts(Draft(custom:true,text:"  ")),"oversized and blank answer blocked")
        check(step(selected:[1])?.accepts(picks) == false &&
              step("備註",[],false,true,text:"已填")?.accepts(note) == false,"existing choices and text stay untouched")
        check(step("多選",["A","B"],true,true)?.accepts(Draft(selected:[0],custom:true,text:"C")) == false,
              "mixed write modes fail closed")
        var base = GrokTask(bot:"B",window:7,salt:"local")!
        base.view = .selected; base.message = 20
        var question = base
        question.view = .questionnaire; question.state = .attention; question.message = 21
        func first(_ changes:[Delivery]) -> IslandEvent? {
            for case .show(let e) in changes { return e }
            return nil
        }
        var passive = GrokTasks()
        check(passive.update([question]).isEmpty,"default opt-out does not replay existing forms")
        _ = passive.update([base])
        check(first(passive.update([question]))?.grokRoute == nil,"read-only mode cannot write")
        var stream = GrokTasks()
        let e = first(stream.update([question],native:true))!
        check(e.grokRoute?.key == base.key && e.grokRoute?.message == 21 && e.grokRoute?.window == 7 &&
              e.kind == .notice && e.questions.isEmpty,"opt-in starts from an anchored notice only")
        check(stream.update([question],native:true).isEmpty,"same card never replays on each poll")
        let remote = try JSONDecoder().decode(IslandEvent.self,from:JSONEncoder().encode(e))
        check(remote.grokRoute == nil,"native link never serialized")
        var next = question; next.message = 22
        let replacement = stream.update([next],native:true)
        check(replacement.count == 2 && first(replacement)?.id != e.id && first(replacement)?.grokRoute?.message == 22,
              "a new native form replaces the old ticket")
        stream.revisit()
        check(first(stream.update([next],native:true))?.grokRoute?.message == 22,"explicit menu revisit restores an unanswered ticket")
        let collision = stream.update([next,next],native:true)
        check(collision.count == 1 && first(collision) == nil,"same-name duplicates revoke the ticket")
        var working = base; working.state = .working
        _ = stream.update([working],native:true)
        check(stream.update([base],native:true).isEmpty,"one quiet poll is insufficient")
        let done = first(stream.update([base],native:true))
        check(done?.grokRoute?.isForm == false && done?.kind == .done && done?.completionText == "回合已結束",
              "selected completed Bot exposes only native chat")
        var other = base; other.view = .background
        _ = stream.update([working],native:true)
        _ = stream.update([other],native:true)
        check(first(stream.update([other],native:true))?.grokRoute == nil,"background completion cannot open another Bot")
        let inbox = Inbox()
        inbox.add(e)
        let old = inbox.first!
        let ask = IslandEvent(id:e.id,provider:.grok,kind:.ask,source:"原生問卷",session:e.session,
                              questions:[multi.question],grokRoute:e.grokRoute)
        var loaded = ask
        loaded.grokRoute?.step = multi.number
        loaded.grokRoute?.total = multi.total
        check(!ask.supportsLockedNativeReply && loaded.permitsLockedSubmission(replies:false,nativeForms:true),
              "only a previously read Grok form is eligible while locked")
        check(inbox.replaceFirst(old,with:ask) && !inbox.replaceFirst(old,with:ask) && inbox.cards.count == 1,
              "stale panel cannot advance the same step twice")
        let card = inbox.first!
        card.pick(0,0); card.pick(0,1)
        check(card.answered == 1 && card.submission("answers") == nil && card.submission("defer") == nil,
              "native replies never use the MCP or Hook socket")
        var expired = ask; expired.expires = Wire.now-1
        check(!inbox.replaceFirst(card,with:expired),"expired next page cannot be shown")
    }
}
