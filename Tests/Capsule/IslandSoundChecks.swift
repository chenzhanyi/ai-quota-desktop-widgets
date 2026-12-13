// The app's real event/menu logic runs against a silent recorder, never the system speaker.
import AppKit

private final class Recorder: CueOutput {
    var events=[IslandCue]()
    var volume:Float=0
    var stops=0
    func play(_ cue:IslandCue,volume:Float) { events.append(cue); self.volume=volume }
    func stop() { stops += 1 }
}

@main struct SoundChecks {
    private static func check(_ ok:Bool,_ label:String) {
        guard ok else { print("FAIL "+label); exit(1) }
        print("PASS "+label)
    }
    private static func settle(_ interval:TimeInterval=0.15) {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:interval))
    }
    private static func item(_ menu:NSMenu,_ label:String) -> NSMenuItem {
        guard let item=menu.item(withTitle:label) else { fatalError("missing "+label) }
        return item
    }
    private static func press(_ menu:NSMenu,_ label:String) {
        let mi=item(menu,label)
        guard let action=mi.action,NSApp.sendAction(action,to:mi.target,from:mi) else { fatalError("missing action") }
    }
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let path=CommandLine.arguments.dropFirst().first ?? "AIQuota Island.app"
        guard let bundle=Bundle(path:URL(fileURLWithPath:path).path) else { fatalError("build the app first") }
        for cue in IslandCue.allCases {
            let sound=LocalCueOutput.load(cue,bundle:bundle)
            check(sound.map { (0.20...0.75).contains($0.duration) } ?? false, cue.rawValue+" packaged WAV decoded by NSSound")
        }
        let suite="local.aiquota.island.tests."+UUID().uuidString
        let prefs=UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        var active=true
        let sink=Recorder()
        func engine() -> IslandSounds { IslandSounds(defaults:prefs,output:sink,available:{active}) }
        for provider in Service.allCases {
            if provider == .grok {
                check([TaskKind.done,.ask,.notice].map(IslandCue.arrival) == [.done,.question,.question],
                      "Grok Bot routes completion, MCP question and read-only attention")
                continue
            }
            let samples:[TaskKind]=[.done,.approval,.ask,.notice]
            check(samples.map { IslandCue.arrival(IslandEvent.sample($0,provider).kind) } ==
                  [.done,.review,.question,.question],provider.title+" routes completion, approval and both question sources")
        }
        let sounds=engine(), menu=sounds.menu()
        let sample=IslandEvent.sample(.done)
        sounds.arrived(sample)
        settle()
        check(sink.events == [.done] && sink.volume==0.64,"default volume and completion")
        sounds.arrived(sample)
        sounds.arrived(.sample(.done))
        settle(0.78)
        check(sink.events == [.done],"duplicate and rapid completions stay quiet")
        let group=engine()
        group.arrived(.sample(.done))
        group.arrived(.sample(.ask))
        group.arrived(.sample(.approval))
        settle()
        check(sink.events == [.done,.review],"a burst prioritizes permission review")
        let single=TaskCard(.sample(.ask,single:true))
        sounds.arrived(single.event)
        settle()
        check(sink.events.last == .question,"question cue for a new request")
        sink.events=[]
        sounds.closed(single,state:"accepted")
        settle()
        check(sink.events.isEmpty,"an unsolicited receipt has no sound")
        let valid=engine()
        single.pick(0,0)
        _ = single.submission("answers")
        for state in ["uncertain","expired","cancelled","deferred","resolved"] {
            valid.closed(single,state:state)
        }
        settle()
        check(sink.events.isEmpty,"no submission tone for failed or external resolutions")
        valid.closed(single,state:"accepted")
        valid.closed(single,state:"accepted")
        settle()
        check(sink.events == [.submitted],"confirmed submission sounds once")
        let stale=engine()
        sink.events=[]
        let cancelled=TaskCard(.sample(.approval))
        stale.arrived(cancelled.event)
        stale.closed(cancelled,state:"cancelled")
        settle()
        check(sink.events.isEmpty,"cancellation invalidates queued alert")
        stale.arrived(.sample(.ask))
        active=false
        settle()
        stale.arrived(.sample(.approval))
        active=true
        settle()
        check(sink.events.isEmpty,"lock before playback and locked arrivals stay silent on resume")
        stale.arrived(.sample(.ask))
        stale.silence()
        settle()
        check(sink.events.isEmpty && sink.stops>0,"sleep stops current and queued audio")
        let levels=item(menu,"音量").submenu!
        press(levels,"輕柔")
        let previews=item(menu,"試聽").submenu!
        press(previews,"需要審核")
        check(sink.events == [.review] && sink.volume==0.32,"menu preview uses the selected local gain")
        press(menu,"任務完成")
        let fresh=engine(), freshMenu=fresh.menu()
        fresh.arrived(.sample(.done))
        settle()
        check(sink.events == [.review] && item(freshMenu,"任務完成").state == .off &&
              item(item(freshMenu,"音量").submenu!,"輕柔").state == .on,"per-event preference and volume persist")
        fresh.arrived(.sample(.notice))
        press(freshMenu,"啟用提示音")
        press(item(freshMenu,"試聽").submenu!,"已提交")
        settle()
        check(sink.events == [.review] && !item(freshMenu,"試聽").isEnabled,"master mute cancels pending audio and preview")
        press(freshMenu,"啟用提示音")
        fresh.arrived(.sample(.notice))
        settle()
        check(sink.events == [.review,.question] && item(freshMenu,"任務完成").state == .off,"unmuting preserves individual choices")
        // The Preferences tab uses the same keys as the menu.
        let settingsAPI=engine()
        check(!settingsAPI.isEnabled(.done) && settingsAPI.levelIndex==0 && settingsAPI.enabled,"settings API reads the saved choices")
        settingsAPI.setEnabled(.done,true)
        settingsAPI.levelIndex=2
        let menuView=engine().menu()
        check(item(menuView,"任務完成").state == .on && item(item(menuView,"音量").submenu!,"清晰").state == .on,"settings API changes persist")
        let before=sink.events.count
        settingsAPI.enabled=false
        settingsAPI.audition(.review)
        active=false
        settingsAPI.enabled=true
        settingsAPI.audition(.review)
        check(sink.events.count==before,"settings preview stays silent when muted or unavailable")
        active=true
        settingsAPI.audition(.review)
        check(sink.events.count==before+1 && sink.events.last == .review && sink.volume==1,"settings preview plays at the chosen volume")
        settingsAPI.levelIndex=9
        check(settingsAPI.levelIndex==2,"out-of-range volume is ignored")
    }
}
