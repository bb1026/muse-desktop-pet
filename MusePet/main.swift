import AppKit
import CryptoKit
import AVFoundation

// Muse 桌面宠物 v2.1
let petVersion = "3.1"
let updateManifestURL = "https://raw.githubusercontent.com/bb1026/muse-desktop-pet/main/manifest.json"
// - 形象：多套装扮动态帧；「跟随 Muse」时，Muse 通过状态接口推送新装扮后自动切换
// - 状态接口：~/Library/Application Support/MusePet/status.json（Muse 更新，宠物轮询）
//   字段：updatedAt / tokensText / resetText / tasks[{name,status}] / alert / outfit
// - 新装扮接口：~/Library/Application Support/MusePet/Outfits/<名字>/<状态>/frame_000.png
// - 离线可用：全部本地资源，状态用最后一次缓存

let supportDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/MusePet")

struct PetTask: Codable { let name: String; let status: String }
struct PetStatus: Codable {
    var updatedAt: String?
    var tokensText: String?
    var resetText: String?
    var tasks: [PetTask]?
    var alert: String?
    var outfit: String?
    var remoteStatusURL: String?
    var spaces: [String]?
    var lines: [String]?
    var memories: [String]?
    var choices: [[String]]?
    var weather: String?
    var nickname: String?
    var petName: String?
    var skills: [String]?
}

enum Mode: String, CaseIterable {
    case auto = "自动（跟随电脑）"
    case work = "工作形态"
    case slack = "摸鱼形态"
    case tv = "陪看电视"
    case game = "游戏加油"
    case play = "自己玩耍"
}

enum FrontCategory { case muse, tv, game, work, other }

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PetView: NSView, NSMenuDelegate {
    private let imageView = NSImageView()
    private let bubble = NSTextField(labelWithString: "")
    private let choiceA = NSButton(title: "", target: nil, action: nil)
    private let choiceB = NSButton(title: "", target: nil, action: nil)
    private var frameCache: [String: [NSImage]] = [:]
    private var currentState = "idle"
    private var frameIndex = 0
    private var looping = true
    private var frameTimer: Timer?
    private var talkTimer: Timer?
    private var playTimer: Timer?
    private var statusTimer: Timer?
    private var bubbleWork: DispatchWorkItem?
    private var mouseDownPoint = NSPoint.zero
    private var windowOriginAtDown = NSPoint.zero
    private var didDrag = false
    private var hovering = false
    private var lastInteraction = Date()
    private var lastCategoryBubble: [String: Date] = [:]
    private var facingLeft = false

    var mode: Mode = .auto
    var frontCategory: FrontCategory = .other
    var outfitID: String = "follow"
    var latestVersion: String?
    var petExp: Int { get { UserDefaults.standard.integer(forKey: "PetExp") }
                      set { UserDefaults.standard.set(newValue, forKey: "PetExp") } }
    var petLevel: Int { petExp / 100 + 1 }
    var personality: String { get { UserDefaults.standard.string(forKey: "PetPersonality") ?? "活泼" }
                              set { UserDefaults.standard.set(newValue, forKey: "PetPersonality") } }
    func gainExp(_ amount: Int) {
        let oldLevel = petLevel
        petExp += amount
        if petLevel > oldLevel {
            play(state: "happy", loop: false)
            showBubble("主人，我升级啦！现在 Lv.\(petLevel)", seconds: 4)
        }
    }
    var updateTimer: Timer?
    var lastUpdateCheck: Date = .distantPast
    var talkEnabled = true
    var status: PetStatus?
    private var lastAlert: String?
    private var lastStatusOutfit: String?
    var onHideRequest: (() -> Void)?

    var petSize: CGFloat = 220 { didSet { layoutPet() } }

    let bundledOutfits: [(id: String, name: String)] = [
        ("default", "默认形象")
    ]
    let spaces: [String] = []

    private let lines: [String: [String]] = [
        "idea": ["主人，我有个想法…", "刚才飘过一个好念头", "突然想吃点热乎的",
                 "今天的云像个面包", "我在想怎么帮你省词元", "主人，灵感来了挡不住"],
        "bored": ["主人理理我嘛", "无聊到数灰尘了", "戳戳主人，在忙吗",
                  "陪我玩一会儿嘛", "我都快长蘑菇了"],
        "tv": ["这个剧情好急人", "主角还没主人聪明", "坏人要出来啦",
               "陪主人看电视最舒服", "咦，剧情反转了"],
        "game": ["主人这波操作帅呆了", "冲呀，把他们打败", "走位漂亮",
                 "别慌，残血也能反杀", "稳住别浪，主人"],
        "slack": ["嘘，一起偷偷懒", "摸鱼时光，快乐加倍", "累了就捏捏我回血",
                  "伸个懒腰，烦恼丢掉", "假装努力也是一种努力"],
        "work": ["主人敲键盘好认真", "搞定这个加鸡腿", "累了喝口水，我陪着",
                 "离下班又近一步", "相信主人，没难题"],
        "play": ["我在桌面上探险呢", "追着影子转圈圈", "刚才我跳得可高了",
                 "哼着歌，心情美滋滋", "发现一个小秘密，不告诉你"],
        "touch": ["主人，摸摸收到 ❣️", "嘿嘿，我在呢", "今天也陪你干活",
                  "双击我就能聊天哦", "主人，歇会儿眼睛"]
    ]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        addSubview(imageView)

        bubble.font = .systemFont(ofSize: 13, weight: .medium)
        bubble.textColor = NSColor(calibratedRed: 0.25, green: 0.16, blue: 0.14, alpha: 1)
        bubble.alignment = .center
        bubble.lineBreakMode = .byWordWrapping
        bubble.maximumNumberOfLines = 3
        bubble.wantsLayer = true
        bubble.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
        bubble.layer?.cornerRadius = 12
        bubble.layer?.borderWidth = 1
        bubble.layer?.borderColor = NSColor(calibratedRed: 0.85, green: 0.45, blue: 0.42, alpha: 0.55).cgColor
        bubble.layer?.shadowColor = NSColor.black.cgColor
        bubble.layer?.shadowOpacity = 0.18
        bubble.layer?.shadowRadius = 6
        bubble.layer?.shadowOffset = NSSize(width: 0, height: -2)
        bubble.isHidden = true
        addSubview(bubble)
        for button in [choiceA, choiceB] {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.isHidden = true
            addSubview(button)
        }
        choiceA.target = self; choiceA.action = #selector(chooseA)
        choiceB.target = self; choiceB.action = #selector(chooseB)

        if let savedMode = UserDefaults.standard.string(forKey: "PetMode"),
           let m = Mode(rawValue: savedMode) { mode = m }
        if let savedOutfit = UserDefaults.standard.string(forKey: "PetOutfit") { outfitID = savedOutfit }
        talkEnabled = UserDefaults.standard.object(forKey: "PetTalk") as? Bool ?? true

        unzipOutfitPacks()
        maybeGenerateAutoAvatar()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.maybeGenerateAutoAvatar()
        }
        scheduleUpdateChecks()
        layoutPet()
        play(state: "waking", loop: false)
        showBubble("\(status?.nickname ?? "主人")，我来啦 ❣️", seconds: 3.5)

        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.advanceFrame() }
        RunLoop.main.add(t, forMode: .common)
        frameTimer = t

        loadStatus(first: true)
        var tick = 0
        let st = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            self?.loadStatus(first: false)
            self?.unzipOutfitPacks()
            tick += 1
        }
        RunLoop.main.add(st, forMode: .common)
        statusTimer = st


        // 快捷键：Option+C 召唤到鼠标旁，Option+H 一键隐身
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, event.modifierFlags.contains(.option) else { return }
            if event.charactersIgnoringModifiers == "c" {
                let mouse = NSEvent.mouseLocation
                self.window?.setFrameOrigin(NSPoint(x: mouse.x - 60, y: mouse.y - 60))
                self.window?.orderFrontRegardless()
                self.showBubble("主人，我来啦", seconds: 2)
            } else if event.charactersIgnoringModifiers == "h" {
                self.toggleHide()
            }
        }
        // 剪贴板吐槽
        var lastChangeCount = NSPasteboard.general.changeCount
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            let count = NSPasteboard.general.changeCount
            guard count != lastChangeCount else { return }
            lastChangeCount = count
            if let text = NSPasteboard.general.string(forType: .string), text.count > 200 {
                self?.showBubble("主人复制了好长一段，我帮你看着", seconds: 3.5)
            }
        }
        // 健康提醒
        let healthLines = ["主人，喝口水吧", "站起来活动一下啦", "眨眨眼，看看远处", "伸个懒腰，休息一分钟"]
        Timer.scheduledTimer(withTimeInterval: 45 * 60, repeats: true) { [weak self] _ in
            self?.showBubble(healthLines.randomElement()!, seconds: 5)
            self?.gainExp(1)
        }
        // 昼夜：晚上打哈欠
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 22 || hour < 6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                self?.showBubble("夜深啦，我戴睡帽陪你 🥱", seconds: 4)
            }
        }


        // 天气伴侣 + 音乐律动
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true, UserDefaults.standard.object(forKey: "PetWeather") as? Bool ?? true else { return }
            if let weather = self.status?.weather, !weather.isEmpty {
                self.showBubble(weather, seconds: 5)
            }
        }
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true, UserDefaults.standard.object(forKey: "PetMusic") as? Bool ?? true else { return }
            let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
            if ["Music", "音乐", "Spotify", "网易云音乐", "QQ音乐"].contains(app) {
                self.play(state: "happy", loop: false)
            }
        }
        scheduleTalk()
        schedulePlay()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        frameTimer?.invalidate(); talkTimer?.invalidate()
        playTimer?.invalidate(); statusTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func layout() { super.layout(); layoutPet() }

    private func layoutPet() {
        let grow: CGFloat = hovering ? 6 : 0
        imageView.frame = NSRect(x: -grow / 2, y: -grow / 2,
                                 width: petSize + grow, height: petSize * 1.25 + grow)
        applyFacing()
        layoutBubble()
    }

    private func applyFacing() {
        guard let layer = imageView.layer else { return }
        layer.transform = facingLeft
            ? CATransform3DMakeScale(-1, 1, 1)
            : CATransform3DIdentity
    }

    private func layoutBubble() {
        guard !bubble.isHidden else { return }
        let maxWidth = petSize - 8
        let fit = bubble.sizeThatFits(NSSize(width: maxWidth - 20, height: 80))
        let width = min(maxWidth, fit.width + 22)
        let height = min(66, fit.height + 14)
        bubble.frame = NSRect(x: (petSize - width) / 2, y: petSize * 1.25 + 4,
                              width: width, height: height)
    }

    // MARK: - 装扮与动画

    func localOutfits() -> [(id: String, name: String, modified: Date)] {
        let dir = supportDir.appendingPathComponent("Outfits")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.compactMap { name in
            let idle = dir.appendingPathComponent("\(name)/idle")
            guard FileManager.default.fileExists(atPath: idle.path) else { return nil }
            let attrs = try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
            let modified = attrs?[.modificationDate] as? Date ?? Date.distantPast
            return (id: "local:\(name)", name: name, modified: modified)
        }.sorted { $0.modified > $1.modified }
    }

    /// 跟随 Muse 时：有 Muse 推送的新装扮就用最新的，否则用内置当前形象
    private func effectiveOutfitID() -> String {
        if outfitID == "default" {
            let auto = supportDir.appendingPathComponent("Outfits/自动头像/idle")
            if FileManager.default.fileExists(atPath: auto.path) { return "local:自动头像" }
        }
        if outfitID == "follow" {
            if let newest = localOutfits().first { return newest.id }
            return "default"
        }
        // 旧版留下的装扮名在本版不存在时，自动回退，避免宠物隐形
        if outfitID.hasPrefix("local:") {
            let name = String(outfitID.dropFirst(6))
            let idle = supportDir.appendingPathComponent("Outfits/\(name)/idle")
            if FileManager.default.fileExists(atPath: idle.path) { return outfitID }
        } else if let resourceURL = Bundle.main.resourceURL {
            let idle = resourceURL.appendingPathComponent("Outfits/\(outfitID)/idle")
            if FileManager.default.fileExists(atPath: idle.path) { return outfitID }
        }
        if let newest = localOutfits().first { return newest.id }
        return "default"
    }

    private func frames(for state: String) -> [NSImage] {
        let outfit = effectiveOutfitID()
        let key = "\(outfit)/\(state)"
        if let cached = frameCache[key] { return cached }
        var dir: URL?
        if outfit.hasPrefix("local:") {
            dir = supportDir.appendingPathComponent("Outfits/\(outfit.dropFirst(6))/\(state)")
        } else if let resourceURL = Bundle.main.resourceURL {
            dir = resourceURL.appendingPathComponent("Outfits/\(outfit)/\(state)")
        }
        var images: [NSImage] = []
        if let dir = dir {
            for i in 0..<60 {
                let url = dir.appendingPathComponent(String(format: "frame_%03d.png", i))
                if let image = NSImage(contentsOf: url) { images.append(image) }
            }
        }
        frameCache[key] = images
        return images
    }

    func play(state: String, loop: Bool) {
        let list = frames(for: state)
        guard !list.isEmpty else { return }
        currentState = state
        looping = loop
        frameIndex = 0
        imageView.image = list[0]
    }

    private func baseState() -> String {
        switch mode {
        case .work: return "working"
        case .slack, .tv: return "idle"
        case .game: return "making"
        case .play: return "idle"
        case .auto:
            switch frontCategory {
            case .muse, .work: return "working"
            case .game: return "making"
            case .tv, .other: return "idle"
            }
        }
    }

    private func advanceFrame() {
        let list = frames(for: currentState)
        guard !list.isEmpty else { return }
        frameIndex += 1
        if frameIndex >= list.count {
            if looping { frameIndex = 0 }
            else { play(state: baseState(), loop: true); return }
        }
        imageView.image = list[frameIndex]
    }

    func setOutfit(_ id: String, announce: Bool = true) {
        outfitID = id
        UserDefaults.standard.set(id, forKey: "PetOutfit")
        frameCache.removeAll()
        play(state: "happy", loop: false)
        if announce { showBubble("换好啦，主人好看吗") }
    }

    // MARK: - 气泡与随机说话

    func showBubble(_ text: String, seconds: TimeInterval = 3.5) {
        bubble.stringValue = text
        bubble.isHidden = false
        layoutBubble()
        bubbleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.bubble.isHidden = true }
        bubbleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func lineKey() -> String {
        switch mode {
        case .work: return "work"
        case .slack: return "slack"
        case .tv: return "tv"
        case .game: return "game"
        case .play: return "play"
        case .auto:
            switch frontCategory {
            case .tv: return "tv"
            case .game: return "game"
            case .muse, .work: return "work"
            case .other: return "idea"
            }
        }
    }


    private var choiceReplies: (String, String) = ("", "")

    func askChoice() {
        let fallback: [[String]] = [["主人，今天累不累？", "有点累", "不累", "那我陪你歇会儿", "主人真有精神"]]
        let pool = (status?.choices?.filter { $0.count >= 5 } ?? []) + fallback
        let picked = pool.randomElement()!
        let q = (picked[0], picked[1], picked[2], picked[3], picked[4])
        choiceReplies = (q.3, q.4)
        showBubble(q.0, seconds: 15)
        choiceA.title = q.1; choiceB.title = q.2
        let w = bounds.width
        choiceA.frame = NSRect(x: w / 2 - 92, y: bounds.height - 92, width: 88, height: 26)
        choiceB.frame = NSRect(x: w / 2 + 4, y: bounds.height - 92, width: 88, height: 26)
        choiceA.isHidden = false; choiceB.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            self?.choiceA.isHidden = true; self?.choiceB.isHidden = true
        }
    }

    @objc func chooseA() { answerChoice(choiceReplies.0) }
    @objc func chooseB() { answerChoice(choiceReplies.1) }

    private func answerChoice(_ reply: String) {
        choiceA.isHidden = true; choiceB.isHidden = true
        lastInteraction = Date()
        gainExp(3)
        play(state: "happy", loop: false)
        showBubble(reply, seconds: 3.5)
    }

    private func scheduleTalk() {
        talkTimer?.invalidate()
        let t = Timer(timeInterval: Double.random(in: 240...480), repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if self.talkEnabled, self.window?.isVisible == true {
                let bored = Date().timeIntervalSince(self.lastInteraction) > 900
                let key = bored ? "bored" : self.lineKey()
                if Int.random(in: 0..<3) == 0 {
                    self.askChoice()
                } else if let synced = self.status?.lines, !synced.isEmpty, Bool.random() {
                    self.showBubble(synced.randomElement()!)
                } else if let line = self.lines[key]?.randomElement() {
                    self.showBubble(line, seconds: 4)
                }
            }
            self.scheduleTalk()
        }
        RunLoop.main.add(t, forMode: .common)
        talkTimer = t
    }

    // MARK: - 自己玩耍（走动 + 动作）

    private func schedulePlay() {
        playTimer?.invalidate()
        let delay = mode == .play ? Double.random(in: 15...35) : Double.random(in: 60...120)
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if self.window?.isVisible == true {
                let playing = self.mode == .play
                    || (self.mode == .auto && self.frontCategory == .other)
                    || self.mode == .slack
                if playing {
                    self.play(state: ["making", "waking", "happy"].randomElement() ?? "making", loop: false)
                    if self.mode == .play, let line = self.lines["play"]?.randomElement() {
                        self.showBubble(line, seconds: 3)
                    }
                }
            }
            self.schedulePlay()
        }
        RunLoop.main.add(t, forMode: .common)
        playTimer = t
    }

    // MARK: - 状态接口（Muse 更新）

    private func loadStatus(first: Bool) {
        // 在线：Muse 软件那边通过接口提供；离线/失败：用本地缓存
        let url = supportDir.appendingPathComponent("status.json")
        let cacheURL = supportDir.appendingPathComponent("status-cache.json")
        var decoded: PetStatus?
        if let data = try? Data(contentsOf: url) {
            decoded = try? JSONDecoder().decode(PetStatus.self, from: data)
        }
        if decoded == nil, let data = try? Data(contentsOf: cacheURL) {
            decoded = try? JSONDecoder().decode(PetStatus.self, from: data)
        }
        guard let decoded = decoded else { return }
        status = decoded
        if let data = try? JSONEncoder().encode(decoded) {
            try? data.write(to: cacheURL)
        }
        fetchRemoteStatusIfNeeded()
        if let alert = decoded.alert, !alert.isEmpty, alert != lastAlert, !(alert.contains("🌧") && !(UserDefaults.standard.object(forKey: "PetWeather") as? Bool ?? true)) {
            lastAlert = alert
            if !first {
                play(state: "happy", loop: false)
                showBubble(alert, seconds: 6)
            }
        }
        if let outfit = decoded.outfit, outfit != lastStatusOutfit {
            let isFirst = lastStatusOutfit == nil
            lastStatusOutfit = outfit
            if outfitID == "follow" {
                frameCache.removeAll()
                play(state: "happy", loop: false)
                if !first && !isFirst { showBubble("主人，我换新形象啦") }
            }
        }
    }


    private var lastRemoteFetch = Date.distantPast
    private func fetchRemoteStatusIfNeeded() {
        guard let urlString = status?.remoteStatusURL,
              let url = URL(string: urlString),
              Date().timeIntervalSince(lastRemoteFetch) > 60 else { return }
        lastRemoteFetch = Date()
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self = self, let data = data,
                  let decoded = try? JSONDecoder().decode(PetStatus.self, from: data) else {
                return // 离线或失败：继续用本地缓存，不打扰主人
            }
            DispatchQueue.main.async {
                self.status = decoded
                let cacheURL = supportDir.appendingPathComponent("status-cache.json")
                try? data.write(to: cacheURL)
                let localURL = supportDir.appendingPathComponent("status.json")
                try? data.write(to: localURL)
                if let alert = decoded.alert, !alert.isEmpty, alert != self.lastAlert, !(alert.contains("🌧") && !(UserDefaults.standard.object(forKey: "PetWeather") as? Bool ?? true)) {
                    self.lastAlert = alert
                    self.play(state: "happy", loop: false)
                    self.showBubble(alert, seconds: 6)
                }
            }
        }.resume()
    }

    @objc func showTokens() {
        lastInteraction = Date()
        if let s = status {
            let text = [s.tokensText, s.resetText].compactMap { $0 }.joined(separator: "\n")
            showBubble(text.isEmpty ? "词元数据还没同步" : text, seconds: 6)
        } else {
            showBubble("词元数据还没同步，主人", seconds: 4)
        }
        play(state: "making", loop: false)
    }


    @objc func refreshTokens() {
        lastInteraction = Date()
        // 写更新请求，Muse 软件那边看到后推送最新词元到 status.json
        let request: [String: String] = [
            "requestedAt": ISO8601DateFormatter().string(from: Date()),
            "kind": "tokens"
        ]
        if let data = try? JSONSerialization.data(withJSONObject: request) {
            try? data.write(to: supportDir.appendingPathComponent("refresh-request.json"))
        }
        lastRemoteFetch = .distantPast
        fetchRemoteStatusIfNeeded()
        play(state: "making", loop: false)
        openChat()
        showBubble("正在更新词元，等 Muse 同步…", seconds: 5)
    }

    // MARK: - 在线更新

    private struct UpdateManifest: Codable {
        let version: String
        let notes: String?
        let mainSwiftURL: String
        let sha256: String
    }

    private func isNewer(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").map { Int($0) ?? 0 }
        let l = local.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(r.count, l.count) {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }



    private var updateInterval: Int {
        let saved = UserDefaults.standard.object(forKey: "PetUpdateInterval") as? Int
        return saved ?? 3600
    }

    private func scheduleUpdateChecks() {
        updateTimer?.invalidate()
        checkUpdateSilently()
        let interval = updateInterval
        guard interval > 0 else { return }
        updateTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(interval), repeats: true) { [weak self] _ in
            self?.checkUpdateSilently()
        }
    }

    @objc func setUpdateInterval(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "PetUpdateInterval")
        scheduleUpdateChecks()
        showBubble(sender.tag == 0 ? "自动检查更新已关闭" : "好，我会定时检查新版本", seconds: 2.5)
    }

    private func checkUpdateSilently() {
        lastUpdateCheck = Date()
        guard let url = URL(string: updateManifestURL + "?t=\(Int(Date().timeIntervalSince1970))") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self = self, let data = data,
                  let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data),
                  self.isNewer(manifest.version, than: petVersion) else { return }
            DispatchQueue.main.async {
                let firstNotice = self.latestVersion != manifest.version
                self.latestVersion = manifest.version
                if firstNotice {
                    self.play(state: "happy", loop: false)
                    self.showBubble("主人，有新版 v\(manifest.version)，右键点检查更新", seconds: 5)
                }
            }
        }.resume()
    }

    @objc func checkUpdate() {
        lastInteraction = Date()
        showBubble("正在检查更新…", seconds: 2.5)
        play(state: "making", loop: false)
        guard let url = URL(string: updateManifestURL + "?t=\(Int(Date().timeIntervalSince1970))") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let data = data,
                      let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: data) else {
                    self.showBubble("检查更新失败，网络不通或源没准备好", seconds: 4)
                    return
                }
                if self.isNewer(manifest.version, than: petVersion) {
                    self.showBubble("有新版 v\(manifest.version)，正在下载…", seconds: 4)
                    self.downloadAndInstall(manifest)
                } else {
                    self.play(state: "happy", loop: false)
                    self.showBubble("已经是最新版 v\(petVersion) 啦", seconds: 3)
                }
            }
        }.resume()
    }

    private func downloadAndInstall(_ manifest: UpdateManifest) {
        guard let url = URL(string: manifest.mainSwiftURL) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self, let data = data else {
                DispatchQueue.main.async { self?.showBubble("下载新版失败，主人稍后再试", seconds: 4) }
                return
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest.lowercased() == manifest.sha256.lowercased() else {
                DispatchQueue.main.async { self.showBubble("新版校验没通过，已取消更新", seconds: 4) }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = self.compileAndReplace(source: data)
                DispatchQueue.main.async {
                    if result {
                        self.showBubble("更新好啦，正在重启…", seconds: 2)
                        self.relaunch()
                    } else {
                        self.showBubble("编译新版失败，已保留旧版", seconds: 4)
                    }
                }
            }
        }.resume()
    }

    private func runProcess(_ launchPath: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let logData = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let log = "\(launchPath) \(arguments.joined(separator: " "))\n"
                    + (String(data: logData, encoding: .utf8) ?? "")
                try? log.write(to: supportDir.appendingPathComponent("update.log"),
                               atomically: true, encoding: .utf8)
            }
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func compileAndReplace(source: Data) -> Bool {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusePetUpdate-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let sourceURL = tmp.appendingPathComponent("main.swift")
            try source.write(to: sourceURL)
            let binaryURL = tmp.appendingPathComponent("MusePet")
            var systemInfo = utsname()
            uname(&systemInfo)
            let arch = withUnsafeBytes(of: &systemInfo.machine) { ptr -> String in
                let int8Ptr = ptr.baseAddress!.assumingMemoryBound(to: CChar.self)
                return String(cString: int8Ptr)
            }
            guard runProcess("/usr/bin/xcrun",
                             ["swiftc", "-O", "-target", "\(arch)-apple-macos13.0",
                              "-framework", "AppKit", "-framework", "AVFoundation",
                              sourceURL.path, "-o", binaryURL.path]) else { return false }
            let target = Bundle.main.bundleURL
                .appendingPathComponent("Contents/MacOS/MusePet")
            let backup = tmp.appendingPathComponent("MusePet.bak")
            try FileManager.default.copyItem(at: target, to: backup)
            do {
                _ = try FileManager.default.replaceItemAt(target, withItemAt: binaryURL)
            } catch {
                try? FileManager.default.copyItem(at: backup, to: target)
                return false
            }
            _ = runProcess("/usr/bin/codesign",
                           ["--force", "--deep", "--sign", "-", Bundle.main.bundlePath])
            return true
        } catch {
            return false
        }
    }

    private func relaunch() {
        let script = "sleep 1; open \"\(Bundle.main.bundlePath)\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", script]
        try? process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApp.terminate(nil)
        }
    }


    private func unzipOutfitPacks() {
        let dir = supportDir.appendingPathComponent("Outfits")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for item in items where item.lowercased().hasSuffix(".zip") {
            let zip = dir.appendingPathComponent(item)
            _ = runProcess("/usr/bin/unzip", ["-o", "-q", zip.path, "-d", dir.path])
            try? FileManager.default.removeItem(at: zip)
        }
    }


    // MARK: - 自动获取 Muse 头像形象

    private var avatarCacheDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Hatch/AvatarCache")
    }

    private func avatarSignature() -> String {
        let names = ["avatar_image.webp", "avatar_video.mp4", "avatar_call_idle_video.mp4",
                     "avatar_video_waking_up.mp4", "avatar_video_working.mp4",
                     "avatar_video_making_something.mp4"]
        return names.map { name in
            let path = avatarCacheDir.appendingPathComponent(name).path
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let date = attrs?[.modificationDate] as? Date
            return "\(name):\(date?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
    }

    func maybeGenerateAutoAvatar() {
        let signature = avatarSignature()
        guard signature.contains(where: { $0 != "0" }),
              UserDefaults.standard.string(forKey: "PetAvatarSignature") != signature + "|full13",
              FileManager.default.fileExists(atPath: avatarCacheDir.appendingPathComponent("avatar_image.webp").path)
        else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self = self, await self.generateAutoAvatar() else { return }
            UserDefaults.standard.set(signature + "|full13", forKey: "PetAvatarSignature")
            DispatchQueue.main.async {
                self.frameCache.removeAll()
                self.play(state: "happy", loop: false)
                self.showBubble("形象已跟随你的 Muse 头像", seconds: 3.5)
            }
        }
    }

    private func generateAutoAvatar() async -> Bool {
        let states: [(state: String, files: [String])] = [
            ("idle", ["avatar_video_waking_up.mp4", "avatar_video.mp4"]),
            ("waking", ["avatar_video_waking_up.mp4", "avatar_video.mp4"]),
            ("working", ["avatar_video_working.mp4", "avatar_video.mp4"]),
            ("making", ["avatar_video_making_something.mp4", "avatar_video.mp4"]),
            ("happy", ["avatar_video_waking_up.mp4", "avatar_video.mp4"])
        ]
        guard let legs = legsImage() else { return false }
        let outBase = supportDir.appendingPathComponent("Outfits/自动头像")
        var any = false
        for entry in states {
            guard let file = entry.files.first(where: {
                FileManager.default.fileExists(atPath: avatarCacheDir.appendingPathComponent($0).path)
            }) else { continue }
            let asset = AVURLAsset(url: avatarCacheDir.appendingPathComponent(file))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let duration = CMTimeGetSeconds(asset.duration)
            guard duration > 0 else { continue }
            let dir = outBase.appendingPathComponent(entry.state)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for i in 0..<50 {
                let time = CMTime(seconds: duration * Double(i) / 50.0, preferredTimescale: 600)
                guard let frame = try? await generator.image(at: time).image,
                      let composed = composeFullBody(frame: frame, legs: legs, state: entry.state, index: i),
                      let png = NSBitmapImageRep(cgImage: composed)
                        .representation(using: .png, properties: [:]) else { continue }
                let url = dir.appendingPathComponent(String(format: "frame_%03d.png", i + 1))
                try? png.write(to: url)
                any = true
            }
        }
        return any
    }

    private func legsImage() -> CGImage? {
        let url = avatarCacheDir.appendingPathComponent("avatar_image.webp")
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        guard let cropped = cg.cropping(to: rect) else { return nil }
        return removeWhiteBackground(cropped, width: cropped.width, height: cropped.height)
    }

    private func composeFullBody(frame: CGImage, legs: CGImage, state: String, index: Int) -> CGImage? {
        guard let transparent = removeWhiteBackground(frame, width: 300, height: 300) else { return nil }
        let width = 320, height = 400
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if state != "working", let full = cropToContent(legs) {
            let phase = Double(index) / 50.0 * .pi * 2
            let bob = sin(phase * 2) * 3
            let sway = sin(phase) * 2
            let targetHeight: CGFloat = 350 + CGFloat(sin(phase * 2)) * 4
            var drawWidth = targetHeight * CGFloat(full.width) / CGFloat(full.height)
            var drawHeight = targetHeight
            if drawWidth > 300 { drawWidth = 300; drawHeight = drawWidth * CGFloat(full.height) / CGFloat(full.width) }
            context.saveGState()
            context.translateBy(x: 160 + CGFloat(sway), y: 20)
            context.rotate(by: CGFloat(sin(phase)) * .pi / 180 * 0.8)
            context.draw(full, in: CGRect(x: -drawWidth / 2, y: CGFloat(bob), width: drawWidth, height: drawHeight))
            context.restoreGState()
        } else if let cropped = cropToContent(transparent) {
            let targetHeight: CGFloat = 350
            var drawWidth = targetHeight * CGFloat(cropped.width) / CGFloat(cropped.height)
            var drawHeight = targetHeight
            if drawWidth > 312 { drawWidth = 312; drawHeight = drawWidth * CGFloat(cropped.height) / CGFloat(cropped.width) }
            context.draw(cropped, in: CGRect(x: (320 - drawWidth) / 2, y: 400 - 15 - drawHeight, width: drawWidth, height: drawHeight))
        } else {
            context.draw(transparent, in: CGRect(x: 0, y: 40, width: 320, height: 320))
        }
        return context.makeImage()
    }


    private func cropToContent(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytesPerRow = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width {
                if pixels[y * bytesPerRow + x * 4 + 3] > 10 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        // CGContext 坐标原点在左下，裁剪矩形原点在左上，需翻转 y
        let rect = CGRect(x: minX, y: height - 1 - maxY,
                          width: maxX - minX + 1, height: maxY - minY + 1)
        return image.cropping(to: rect)
    }

    private func removeWhiteBackground(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytesPerRow = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        func isWhite(_ x: Int, _ y: Int) -> Bool {
            let i = y * bytesPerRow + x * 4
            return pixels[i] > 235 && pixels[i + 1] > 235 && pixels[i + 2] > 235
        }
        var visited = [Bool](repeating: false, count: width * height)
        var stack: [(Int, Int)] = []
        for x in 0..<width { stack.append((x, 0)); stack.append((x, height - 1)) }
        for y in 0..<height { stack.append((0, y)); stack.append((width - 1, y)) }
        while let (x, y) = stack.popLast() {
            if x < 0 || y < 0 || x >= width || y >= height { continue }
            let idx = y * width + x
            if visited[idx] || !isWhite(x, y) { continue }
            visited[idx] = true
            let i = y * bytesPerRow + x * 4
            pixels[i] = 0; pixels[i + 1] = 0; pixels[i + 2] = 0; pixels[i + 3] = 0
            stack.append((x + 1, y)); stack.append((x - 1, y))
            stack.append((x, y + 1)); stack.append((x, y - 1))
        }
        return context.makeImage()
    }

    // MARK: - 前台 App 分类

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let name = app.localizedName ?? ""
        let bundle = (app.bundleIdentifier ?? "").lowercased()
        let category = classify(name: name, bundle: bundle)
        let changed = category != frontCategory
        frontCategory = category
        guard mode == .auto, changed else { return }
        play(state: baseState(), loop: true)
        let key = "\(category)"
        if let last = lastCategoryBubble[key], Date().timeIntervalSince(last) < 600 { return }
        lastCategoryBubble[key] = Date()
        switch category {
        case .muse: showBubble("主人，我在听", seconds: 2.5)
        case .tv: if let l = lines["tv"]?.randomElement() { showBubble(l) }
        case .game: if let l = lines["game"]?.randomElement() { showBubble(l) }
        case .work: if let l = lines["work"]?.randomElement() { showBubble(l) }
        case .other: break
        }
    }

    private func classify(name: String, bundle: String) -> FrontCategory {
        if name == "Muse" { return .muse }
        let tvKeys = ["netflix", "youtube", "iina", "vlc", "infuse", "bilibili",
                      "iqiyi", "youku", "tencentvideo", "plex", "emby", "apple tv", "tv.app"]
        if tvKeys.contains(where: { bundle.contains($0) || name.lowercased().contains($0) })
            || name == "TV" || name.contains("哔哩哔哩") || name.contains("腾讯视频") || name.contains("爱奇艺") {
            return .tv
        }
        let gameKeys = ["steam", "epicgames", "gog", "battle.net", "riot", "minecraft",
                        "genshin", "honkai", "roblox", "leagueoflegends", "dota", "csgo", "pubg"]
        if gameKeys.contains(where: { bundle.contains($0) || name.lowercased().contains($0) })
            || bundle.contains(".game") || name.contains("原神") || name.contains("王者") {
            return .game
        }
        let workKeys = ["word", "excel", "powerpoint", "xcode", "vscode", "visual studio code",
                        "terminal", "iterm", "pages", "numbers", "keynote", "notion", "figma"]
        if workKeys.contains(where: { bundle.contains($0) || name.lowercased().contains($0) }) {
            return .work
        }
        return .other
    }

    // MARK: - 聊天与空间

    @objc func openChat() {
        lastInteraction = Date()
        let museRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.meta.endo"
        }
        if !museRunning {
            showBubble("主人，Muse 软件退出了，我帮你打开", seconds: 4)
        }
        // 用 Muse 的 hatch:// 协议唤醒窗口
        if let url = URL(string: "hatch://") {
            NSWorkspace.shared.open(url)
            showBubble("来啦，主人", seconds: 2)
            return
        }
        // 找到正在运行的 Muse 并把窗口拉到最前
        for app in NSWorkspace.shared.runningApplications {
            let name = (app.localizedName ?? "").lowercased()
            let bundle = (app.bundleIdentifier ?? "").lowercased()
            if name == "muse" || bundle == "com.meta.endo" || bundle.contains("muse") {
                app.unhide()
                app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                showBubble("来啦，主人", seconds: 2)
                return
            }
        }
        for path in ["/Applications/Muse.app", NSHomeDirectory() + "/Applications/Muse.app"]
        where FileManager.default.fileExists(atPath: path) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                               configuration: config, completionHandler: nil)
            showBubble("来啦，主人", seconds: 2)
            return
        }
        if let url = URL(string: "https://muse.ai") { NSWorkspace.shared.open(url) }
        showBubble("打开网页版聊天", seconds: 2)
    }

    @objc func openSpace(_ sender: NSMenuItem) {
        openChat()
        showBubble("主人，在 Muse 里打开「\(sender.title)」", seconds: 4)
    }

    // MARK: - 鼠标互动

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.18; layoutPet() }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.18; layoutPet() }
    }

    override func mouseDown(with event: NSEvent) {
        lastInteraction = Date()
        mouseDownPoint = NSEvent.mouseLocation
        windowOriginAtDown = window?.frame.origin ?? .zero
        didDrag = false
        if event.clickCount == 2 { openChat() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - mouseDownPoint.x
        let dy = now.y - mouseDownPoint.y
        if abs(dx) > 4 || abs(dy) > 4 { didDrag = true }
        guard didDrag else { return }
        window.setFrameOrigin(NSPoint(x: windowOriginAtDown.x + dx,
                                      y: windowOriginAtDown.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        lastInteraction = Date()
        if didDrag { savePosition() }
        else if event.clickCount == 1 { petMe() }
    }

    @objc func petMe() {
        lastInteraction = Date()
        gainExp(5)
        play(state: "happy", loop: false)
        if let aiLines = status?.lines, !aiLines.isEmpty, Bool.random() {
            showBubble(aiLines.randomElement()!)
        } else {
            showBubble(lines["touch"]?.randomElement() ?? "主人，我在呢")
        }
    }


    @objc func setPersonality(_ sender: NSMenuItem) {
        personality = sender.title
        gainExp(2)
        showBubble("好，以后我是\(sender.title)性格啦", seconds: 3)
    }

    @objc func showGrowth() {
        var text = "Lv.\(petLevel) · \(personality)性格"
        if let memories = status?.memories, !memories.isEmpty {
            text += "\n记得：\(memories.prefix(2).joined(separator: "；"))"
        }
        if let skills = status?.skills, !skills.isEmpty {
            text += "\n技能：\(skills.prefix(3).joined(separator: "、"))"
        }
        showBubble(text, seconds: 6)
    }




    @objc func toggleLogin() {
        let plistPath = NSHomeDirectory() + "/Library/LaunchAgents/com.musepet.autostart.plist"
        if FileManager.default.fileExists(atPath: plistPath) {
            try? FileManager.default.removeItem(atPath: plistPath)
            showBubble("开机自启动关啦", seconds: 2.5)
        } else {
            let appPath = Bundle.main.bundlePath
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>
            <key>Label</key><string>com.musepet.autostart</string>
            <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>\(appPath)</string></array>
            <key>RunAtLoad</key><true/>
            </dict></plist>
            """
            try? FileManager.default.createDirectory(atPath: NSHomeDirectory() + "/Library/LaunchAgents", withIntermediateDirectories: true)
            try? plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
            showBubble("开机自启动开啦", seconds: 2.5)
        }
    }

    @objc func toggleWeather() {
        let on = UserDefaults.standard.object(forKey: "PetWeather") as? Bool ?? true
        UserDefaults.standard.set(!on, forKey: "PetWeather")
        showBubble(!on ? "天气播报开啦" : "天气播报关啦", seconds: 2.5)
    }

    @objc func toggleMusic() {
        let on = UserDefaults.standard.object(forKey: "PetMusic") as? Bool ?? true
        UserDefaults.standard.set(!on, forKey: "PetMusic")
        showBubble(!on ? "音乐互动开啦" : "音乐互动关啦", seconds: 2.5)
    }


    @objc func syncPetData() {
        let request: [String: String] = [
            "requestedAt": ISO8601DateFormatter().string(from: Date()),
            "kind": "sync-all"
        ]
        if let data = try? JSONSerialization.data(withJSONObject: request) {
            try? data.write(to: supportDir.appendingPathComponent("refresh-request.json"))
        }
        copyMusePrompt()
        showBubble("正在同步，等 Muse 更新…", seconds: 5)
    }

    @objc func copyMusePrompt() {
        let text = "我装了 Muse 桌面宠物。以后定期把台词、互动问题、词元、任务、空间同步到我 Mac 的 ~/Library/Application Support/MusePet/status.json，性格语气跟随你在软件里的设置；换形象时生成形象包 zip 放进 ~/Library/Application Support/MusePet/Outfits/。"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        openChat()
        showBubble("复制好啦，粘贴发给 Muse", seconds: 4)
    }

    // MARK: - 菜单（右键与菜单栏共用构建）

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ title: String, _ action: Selector, to parent: NSMenu = menu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            parent.addItem(item)
            return item
        }

        _ = add("打开 Muse 聊天", #selector(openChat))
        _ = add("摸摸我", #selector(petMe))

        if !(status?.spaces ?? spaces).isEmpty {
        let spacesItem = NSMenuItem(title: "查看空间", action: nil, keyEquivalent: "")
        let spacesMenu = NSMenu()
        spacesMenu.autoenablesItems = false
        let hint = NSMenuItem(title: "只能拉起窗口，请手动打开空间", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        spacesMenu.addItem(hint)
        spacesMenu.addItem(.separator())
        for name in (status?.spaces ?? spaces) { _ = add(name, #selector(openSpace(_:)), to: spacesMenu) }
        spacesItem.submenu = spacesMenu
        menu.addItem(spacesItem)
        }

        let tokenTitle: String
        if let s = status, let t = s.tokensText {
            tokenTitle = "词元：\(t)"
        } else { tokenTitle = "词元：还没同步" }
        _ = add(tokenTitle, #selector(showTokens))
        _ = add("更新词元", #selector(refreshTokens))
        if let s = status, let r = s.resetText {
            let item = NSMenuItem(title: "重置：\(r)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        let tasksItem = NSMenuItem(title: "正在运行的任务", action: nil, keyEquivalent: "")
        let tasksMenu = NSMenu()
        if let tasks = status?.tasks, !tasks.isEmpty {
            for task in tasks {
                let item = NSMenuItem(title: "\(task.name) · \(task.status)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                tasksMenu.addItem(item)
            }
        } else {
            let item = NSMenuItem(title: "暂无同步数据", action: nil, keyEquivalent: "")
            item.isEnabled = false
            tasksMenu.addItem(item)
        }
        if let updated = status?.updatedAt {
            tasksMenu.addItem(.separator())
            let item = NSMenuItem(title: "更新于 \(updated)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            tasksMenu.addItem(item)
        }
        tasksItem.submenu = tasksMenu
        menu.addItem(tasksItem)
        menu.addItem(.separator())

        let modeItem = NSMenuItem(title: "形态", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for m in Mode.allCases {
            let item = add(m.rawValue, #selector(selectMode(_:)), to: modeMenu)
            item.representedObject = m.rawValue
            item.state = (m == mode) ? .on : .off
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let outfitItem = NSMenuItem(title: "更换装扮", action: nil, keyEquivalent: "")
        let outfitMenu = NSMenu()
        outfitMenu.autoenablesItems = false
        let outfitHint = NSMenuItem(title: "可由 Muse 生成形象并自动导入", action: nil, keyEquivalent: "")
        outfitHint.isEnabled = false
        outfitMenu.addItem(outfitHint)
        outfitMenu.addItem(.separator())
        for outfit in bundledOutfits {
            let item = add(outfit.name, #selector(selectOutfit(_:)), to: outfitMenu)
            item.representedObject = outfit.id
            item.state = (outfit.id == outfitID) ? .on : .off
        }
        for outfit in localOutfits() {
            let item = add(outfit.name, #selector(selectOutfit(_:)), to: outfitMenu)
            item.representedObject = outfit.id
            item.state = (outfit.id == outfitID) ? .on : .off
        }
        outfitItem.submenu = outfitMenu
        menu.addItem(outfitItem)
        _ = add("同步宠物数据", #selector(syncPetData))
        _ = add("复制提示语发给 Muse（让它同步宠物）", #selector(copyMusePrompt))
        let weatherOn = UserDefaults.standard.object(forKey: "PetWeather") as? Bool ?? true
        let weatherItem = add("天气播报：\(weatherOn ? "开" : "关")", #selector(toggleWeather))
        weatherItem.state = weatherOn ? .on : .off
        let musicOn = UserDefaults.standard.object(forKey: "PetMusic") as? Bool ?? true
        let musicItem = add("音乐互动：\(musicOn ? "开" : "关")", #selector(toggleMusic))
        musicItem.state = musicOn ? .on : .off

        let talkItem = add(talkEnabled ? "随机说话：开" : "随机说话：关", #selector(toggleTalk))
        talkItem.state = talkEnabled ? .on : .off
        menu.addItem(.separator())

        let updateTitle = (latestVersion != nil && isNewer(latestVersion!, than: petVersion))
            ? "检查更新（有新版 v\(latestVersion!)）" : "检查更新（当前 v\(petVersion)）"
        _ = add(updateTitle, #selector(checkUpdate))
        let intervalMenu = NSMenu()
        for (title, seconds) in [("关闭", 0), ("30 分钟", 1800), ("1 小时", 3600), ("6 小时", 21600), ("每天", 86400)] {
            let item = NSMenuItem(title: title, action: #selector(setUpdateInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            item.state = updateInterval == seconds ? .on : .off
            intervalMenu.addItem(item)
        }
        let intervalItem = NSMenuItem(title: "自动检查更新", action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)
        let loginOn = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/com.musepet.autostart.plist")
        let loginItem = add("开机自启动：\(loginOn ? "开" : "关")", #selector(toggleLogin))
        loginItem.state = loginOn ? .on : .off
        _ = add("回到右下角", #selector(moveToCorner))
        _ = add(window?.isVisible == true ? "隐藏宠物" : "显示宠物", #selector(toggleHide))
        menu.addItem(.separator())
        _ = add("退出宠物", #selector(quitApp))
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if Date().timeIntervalSince(lastUpdateCheck) > 60 { checkUpdateSilently() }
        guard menu.title == "MusePetStatus" else { return }
        let fresh = buildMenu()
        menu.removeAllItems()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }


    override func rightMouseDown(with event: NSEvent) {
        lastInteraction = Date()
        if Date().timeIntervalSince(lastUpdateCheck) > 60 { checkUpdateSilently() }
        NSMenu.popUpContextMenu(buildMenu(), with: event, for: self)
    }

    @objc func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let m = Mode(rawValue: raw) else { return }
        mode = m
        UserDefaults.standard.set(raw, forKey: "PetMode")
        lastInteraction = Date()
        play(state: baseState(), loop: true)
        let key = lineKey()
        if let line = lines[key]?.randomElement() { showBubble(line) }
        schedulePlay()
    }

    @objc func selectOutfit(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        lastInteraction = Date()
        setOutfit(id)
    }

    @objc func toggleTalk() {
        talkEnabled.toggle()
        UserDefaults.standard.set(talkEnabled, forKey: "PetTalk")
        showBubble(talkEnabled ? "好，我会偶尔说话" : "好，我安静陪着", seconds: 2.5)
    }

    @objc func toggleHide() {
        if window?.isVisible == true {
            showBubble("我躲到菜单栏啦", seconds: 1.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.onHideRequest?()
            }
        } else {
            onHideRequest?()
        }
    }

    private let sizes: [CGFloat] = [150, 185, 220, 260, 305]
    @objc func scaleUp() { resize(to: sizes.first(where: { $0 > petSize + 1 }) ?? petSize) }
    @objc func scaleDown() { resize(to: sizes.last(where: { $0 < petSize - 1 }) ?? petSize) }
    @objc func scaleDefault() { resize(to: 185) }

    private func resize(to newSize: CGFloat) {
        guard let window = window, newSize != petSize else { return }
        let old = window.frame
        petSize = newSize
        let height = newSize * 1.25 + 72
        window.setFrame(NSRect(x: old.maxX - newSize, y: old.minY, width: newSize, height: height),
                        display: true, animate: true)
        self.frame = NSRect(x: 0, y: 0, width: newSize, height: height)
        savePosition()
    }

    @objc func moveToCorner() {
        guard let window = window, let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: visible.maxX - window.frame.width - 24,
                                      y: visible.minY + 24))
        savePosition()
        showBubble("我回右下角啦", seconds: 2)
    }

    @objc func quitApp() {
        savePosition()
        NSApp.terminate(nil)
    }

    func savePosition() {
        guard let window = window else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "PetWindowFrame")
        UserDefaults.standard.set(Double(petSize), forKey: "PetSize")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: PetPanel?
    private var petView: PetView?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 单实例：已有宠物在跑就退出新的
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        if !others.isEmpty { NSApp.terminate(nil); return }
        NSApp.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)

        let savedSize = UserDefaults.standard.double(forKey: "PetSize")
        let petSize: CGFloat = savedSize > 0 ? CGFloat(savedSize) : 220
        let height = petSize * 1.25 + 72

        var origin = NSPoint(x: 200, y: 200)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            origin = NSPoint(x: visible.maxX - petSize - 24, y: visible.minY + 24)
        }
        if let saved = UserDefaults.standard.string(forKey: "PetWindowFrame") {
            let rect = NSRectFromString(saved)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) {
                origin = rect.origin
            }
        }

        let panel = PetPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: petSize, height: height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false

        let view = PetView(frame: NSRect(x: 0, y: 0, width: petSize, height: height))
        view.petSize = petSize
        view.onHideRequest = { [weak self] in self?.togglePanel() }
        panel.contentView = view
        panel.orderFrontRegardless()
        self.panel = panel
        self.petView = view

        // 菜单栏图标：隐藏宠物后从这里找回来
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = nil
            button.title = "🐾"
        }
        let statusMenu = view.buildMenu()
        statusMenu.title = "MusePetStatus"
        item.menu = statusMenu
        self.statusItem = item
    }

    private func togglePanel() {
        guard let panel = panel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            petView?.play(state: "waking", loop: false)
            petView?.showBubble("主人，我回来啦", seconds: 2.5)
        }
        if let fresh = petView?.buildMenu() { fresh.title = "MusePetStatus"; statusItem?.menu = fresh }
    }

    func applicationWillTerminate(_ notification: Notification) {
        petView?.savePosition()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
