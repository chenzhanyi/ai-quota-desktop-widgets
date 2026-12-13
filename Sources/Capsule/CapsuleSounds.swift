import AppKit

enum IslandCue: String, CaseIterable {
    case done, review, question, submitted

    var label: String {
        switch self {
        case .done: return "任務完成"
        case .review: return "需要審核"
        case .question: return "等待作答"
        case .submitted: return "已提交"
        }
    }
    var priority: Int {
        switch self {
        case .review: return 3
        case .question: return 2
        case .done: return 1
        case .submitted: return 0
        }
    }
    static func arrival(_ kind:TaskKind) -> Self {
        switch kind {
        case .done: return .done
        case .approval: return .review
        case .ask, .notice: return .question
        }
    }
}

protocol CueOutput {
    func play(_ cue:IslandCue, volume:Float)
    func stop()
}

final class LocalCueOutput: CueOutput {
    private var playing:NSSound?
    static func load(_ cue:IslandCue, bundle:Bundle = .main) -> NSSound? {
        // Packaged under Contents/Resources/Capsule in AI 額度.app.
        guard let url=bundle.url(forResource:cue.rawValue,withExtension:"wav",subdirectory:"Capsule")
                ?? bundle.url(forResource:cue.rawValue,withExtension:"wav") else { return nil }
        return NSSound(contentsOf:url,byReference:false)
    }
    func play(_ cue:IslandCue, volume:Float) {
        guard let sound=Self.load(cue) else { return }
        stop()
        sound.volume=volume
        playing=sound
        sound.play()
    }
    func stop() { playing?.stop(); playing=nil }
}

// Only newly accepted events and explicit, acknowledged submissions reach this queue.
// A display refresh, Space change, or return to a draft never replays a cue.
final class IslandSounds: NSObject {
    private let defaults: UserDefaults
    private let available: () -> Bool
    private let output: CueOutput
    private let levels: [(String,Float)] = [("輕柔",0.32),("標準",0.64),("清晰",1)]
    // Namespaced inside the main app's preferences. Only the capsule reads these keys.
    private let master="capsule.audio.enabled", level="capsule.audio.level"
    private var seen=[String]()
    private var last=[IslandCue:TimeInterval]()
    private var pending:(cue:IslandCue,id:String,expires:Double?)?
    private var work:DispatchWorkItem?
    private var nextSlot:TimeInterval=0
    private var items=[NSMenuItem]()
    private var volumeItems=[NSMenuItem]()
    private var uptime:TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var volume:Float { levels[defaults.integer(forKey:level)].1 }
    private func key(_ cue:IslandCue) -> String { "capsule.audio."+cue.rawValue }

    init(defaults:UserDefaults = .standard, output:CueOutput = LocalCueOutput(), legacy:UserDefaults? = nil,
         available:@escaping ()->Bool) {
        self.defaults=defaults
        self.output=output
        self.available=available
        super.init()
        // One-time import from the standalone AIQuota Island (build 12) preferences.
        if let legacy, defaults.object(forKey:"capsule.audio.migrated") == nil {
            for name in ["enabled","level"]+IslandCue.allCases.map(\.rawValue) {
                if let value=legacy.object(forKey:"audio."+name) { defaults.set(value,forKey:"capsule.audio."+name) }
            }
            defaults.set(true,forKey:"capsule.audio.migrated")
        }
        var initial:[String:Any]=[master:true,level:1]
        for cue in IslandCue.allCases { initial[key(cue)]=true }
        defaults.register(defaults:initial)
        if !levels.indices.contains(defaults.integer(forKey:level)) { defaults.removeObject(forKey:level) }
    }

    func arrived(_ e:IslandEvent) {
        guard e.acceptable else { return }
        let review = e.kind == .notice && !e.demo && e.questions.isEmpty && e.grokRoute?.isForm != true
        enqueue(review ? .review : .arrival(e.kind),e)
    }
    func closed(_ card:TaskCard, state:String) {
        if let job=pending,job.id==card.event.id,job.cue != .submitted { cancelPending() }
        if state=="accepted" && card.busy && card.event.isInteractive {
            enqueue(.submitted,card.event)
        }
    }
    private func enqueue(_ cue:IslandCue,_ event:IslandEvent) {
        let token=cue.rawValue+"|"+event.id
        guard !seen.contains(token), available() else { return }
        seen.append(token)
        if seen.count>128 { seen.removeFirst() }
        guard defaults.bool(forKey:master), defaults.bool(forKey:key(cue)),
              uptime - (last[cue] ?? -10) >= 1.25 else { return }
        if let current=pending, current.cue.priority >= cue.priority { return }
        pending=(cue,event.id,event.expires)
        guard work==nil else { return }
        // Combine bursts from several sources, keeping the most actionable sound.
        let item=DispatchWorkItem { [weak self] in self?.flush() }
        work=item
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0.075,nextSlot-uptime),execute:item)
    }
    private func flush() {
        let job=pending
        pending=nil; work=nil
        guard let job, available(), defaults.bool(forKey:master), defaults.bool(forKey:key(job.cue)),
              (job.expires ?? .infinity)>Date().timeIntervalSince1970 else { return }
        last[job.cue]=uptime
        play(job.cue)
    }
    private func play(_ cue:IslandCue) {
        nextSlot=uptime+0.72
        output.play(cue,volume:volume)
    }
    private func cancelPending() {
        work?.cancel(); work=nil; pending=nil
    }
    func silence() {
        cancelPending()
        output.stop()
    }

    // MARK: - 偏好設定頁使用的狀態與操作（與選單共用同一組偏好鍵）

    var enabled: Bool {
        get { defaults.bool(forKey:master) }
        set { defaults.set(newValue,forKey:master); if !newValue { silence() } }
    }
    var levelIndex: Int {
        get { defaults.integer(forKey:level) }
        set { if levels.indices.contains(newValue) { defaults.set(newValue,forKey:level) } }
    }
    func isEnabled(_ cue:IslandCue) -> Bool { defaults.bool(forKey:key(cue)) }
    func setEnabled(_ cue:IslandCue,_ on:Bool) {
        defaults.set(on,forKey:key(cue))
        if !on { silence() }
    }
    /// 試聽：總開關關閉或目前不允許發聲（鎖屏、膠囊停用）時不播放。
    func audition(_ cue:IslandCue) {
        guard available(),defaults.bool(forKey:master) else { return }
        play(cue)
    }

    func menu() -> NSMenu {
        let menu=NSMenu(title:"提示音")
        menu.autoenablesItems=false
        func add(_ parent:NSMenu,_ title:String,_ action:Selector?,_ value:String?=nil) -> NSMenuItem {
            let item=parent.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target=self
            item.representedObject=value
            return item
        }
        items=[add(menu,"啟用提示音",#selector(toggle(_:)),master)]
        menu.addItem(.separator())
        for cue in IslandCue.allCases {
            items.append(add(menu,cue.label,#selector(toggle(_:)),key(cue)))
        }
        menu.addItem(.separator())
        let volumes=NSMenu(title:"音量"), previews=NSMenu(title:"試聽")
        volumes.autoenablesItems=false
        previews.autoenablesItems=false
        add(menu,"音量",nil).submenu=volumes
        add(menu,"試聽",nil).submenu=previews
        volumeItems=levels.enumerated().map { index,level in
            let item=add(volumes,level.0,#selector(changeVolume(_:)))
            item.tag=index
            return item
        }
        for cue in IslandCue.allCases { _=add(previews,cue.label,#selector(preview(_:)),cue.rawValue) }
        update(menu)
        return menu
    }
    private func update(_ menu:NSMenu) {
        for item in items {
            guard let k=item.representedObject as? String else { continue }
            item.state=defaults.bool(forKey:k) ? .on : .off
        }
        for item in volumeItems { item.state=item.tag==defaults.integer(forKey:level) ? .on : .off }
        menu.items.last?.isEnabled=defaults.bool(forKey:master)
    }
    @objc private func toggle(_ item:NSMenuItem) {
        guard let k=item.representedObject as? String, let menu=item.menu else { return }
        defaults.set(!defaults.bool(forKey:k),forKey:k)
        if !defaults.bool(forKey:k) { silence() }
        update(menu)
    }
    @objc private func changeVolume(_ item:NSMenuItem) {
        guard let menu=item.menu?.supermenu, levels.indices.contains(item.tag) else { return }
        defaults.set(item.tag,forKey:level)
        update(menu)
    }
    @objc private func preview(_ item:NSMenuItem) {
        guard let raw=item.representedObject as? String, let cue=IslandCue(rawValue:raw) else { return }
        audition(cue)
    }
}
