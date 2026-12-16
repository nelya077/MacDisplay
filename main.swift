import ServiceManagement
import SwiftUI
import AppKit

typealias ID = CGDirectDisplayID
extension NSScreen {
    var did: ID { (deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
    static var external: [NSScreen] { screens.filter { $0.did != 0 && CGDisplayIsBuiltin($0.did) == 0 && CGDisplayIsInMirrorSet($0.did) == 0 } }
}
let queue = DispatchQueue(label:"local.macdisplay.ddc")
func ddc(_ id: ID,_ command:String,_ value:Int? = nil) -> Int? {
    guard CGDisplayIsOnline(id) != 0, CGDisplayIsBuiltin(id) == 0, CGDisplayIsInMirrorSet(id) == 0 else { return nil }
    let p = Process(), pipe = Pipe()
    guard let helper = Bundle.main.url(forAuxiliaryExecutable:"m1ddc") else { return nil }
    p.executableURL = helper
    p.arguments = ["display","id=\(id)",command,"luminance"] + (value.map { [String($0)] } ?? [])
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline:.now()+3) { if p.isRunning { p.terminate() } }
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    if let value { return value }
    return Int(String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
}

final class Monitor: ObservableObject {
    let id: ID
    let name: String
    @Published var level = 100.0
    @Published var maximum: Int?
    @Published var note = "Проверка DDC/CI…"
    @Published var current: MonitorMode?
    @Published var choices: [MonitorMode] = []
    private var shade: NSWindow?
    private var generation=0
    private var activeWrite:DispatchWorkItem?
    private var writing=false
    private var lastRaw=0
    private var goal=0
    private var gentle=false
    private var probing=false
    private var connected=true
    private var paused=false
    private var curve=LightCurve()
    private let preference:String
    private var ignoreUntil=Date.distantPast
    @Published private(set) var lux:Int?
    @Published private(set) var autoLight:Bool
    @Published private(set) var ready=false
    var live:NSScreen? { connected ? NSScreen.external.first { $0.did == id } : nil }

    init(_ screen:NSScreen) {
        id=screen.did
        name=screen.localizedName
        let sn=CGDisplaySerialNumber(screen.did)
        let unit=sn==0 ? CGDisplayUnitNumber(screen.did) : sn
        preference="light.\(CGDisplayVendorNumber(screen.did)).\(CGDisplayModelNumber(screen.did)).\(unit)"
        autoLight=UserDefaults.standard.object(forKey:preference+".enabled") as? Bool ?? true
        curve.bias=UserDefaults.standard.object(forKey:preference+".offset") as? Double
        refresh()
        probe()
    }
    func refresh() {
        current=MonitorMode.current(id)
        choices=modes(id)
        if let screen=live {shade?.setFrame(screen.frame,display:true)}
    }
    func probe() {
        guard !writing, !probing, connected, !paused else {return}
        generation += 1
        let token=generation
        probing=true
        if !ready {note="Проверка DDC/CI…"}
        queue.async { [weak self,id] in
            let raw=ddc(id,"get")
            let top=raw == nil ? nil : ddc(id,"max")
            DispatchQueue.main.async {
                guard let self, self.generation==token else {return}
                self.probing=false
                if let raw,let top,top>0,(0...top).contains(raw) {
                    self.shade?.orderOut(nil)
                    self.maximum=top
                    self.lastRaw=raw
                    self.goal=raw
                    self.level=Double(raw)*100/Double(top)
                    self.note="Подсветка монитора · DDC/CI"
                } else if self.maximum == nil {
                    self.note="Программное затемнение"
                } else {
                    self.note="Нет ответа DDC/CI"
                }
                self.ready=true
            }
        }
    }
    private func storeReference() {
        UserDefaults.standard.set(curve.bias,forKey:preference+".offset")
    }
    func setAuto(_ on:Bool) {
        autoLight=on
        UserDefaults.standard.set(on,forKey:preference+".enabled")
        if on {
            curve.calibrate(level)
            storeReference()
        } else {
            if gentle && writing {
                activeWrite?.cancel()
                writing=false
                generation += 1
                probe()
            }
            lux=nil
            curve.clear()
        }
    }
    func sample(_ reading:Double?) {
        guard autoLight,connected,!paused,ready,!probing else {return}
        guard let reading, reading.isFinite, reading>=0,reading<=1_000_000 else {
            if lux != nil {lux=nil;curve.clear()}
            return
        }
        let rounded=Int(reading.rounded())
        if lux != rounded {lux=rounded}
        let initial=curve.bias==nil
        let value=curve.sample(reading,current:level)
        if initial {storeReference()}
        guard Date()>=ignoreUntil,!writing,let value else {return}
        adjust(value,automatic:true)
    }
    func adjust(_ value:Double,automatic:Bool=false) {
        guard let screen=live,ready,!paused else {return}
        if probing {generation += 1; probing=false}
        let target=min(100,max(5,value.rounded()))
        if !automatic {
            ignoreUntil=Date().addingTimeInterval(8)
            if autoLight {curve.calibrate(target);storeReference()}
            BrightnessHUD.shared.show(target,on:screen)
        }
        if automatic && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            withAnimation(.smooth(duration:0.65)) {level=target}
        } else {level=target}
        gentle=automatic
        if let maximum {
            goal=max(1,Int((target*Double(maximum)/100).rounded()))
            if !writing {advance()}
        } else {
            note="Программное затемнение"
            if shade==nil {
                let w=NSWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
                w.backgroundColor = .black
                w.isOpaque=false
                w.ignoresMouseEvents=true
                w.hasShadow=false
                w.level = .screenSaver
                w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
                w.alphaValue=0
                shade=w
            }
            guard let shade else {return}
            shade.setFrame(screen.frame,display:true)
            shade.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : (automatic ? 1.0:0.18)
                shade.animator().alphaValue=1-target/100
            } completionHandler: { [weak self] in
                if self?.level==100 {shade.orderOut(nil)}
            }
        }
    }
    // One outstanding DDC write per monitor. Recompute from the latest target on every reply.
    private func advance() {
        guard connected,!paused,maximum != nil,goal != lastRaw else {writing=false;return}
        writing=true
        let next=BrightnessRamp.next(lastRaw,goal,slowly:gentle)
        let delay=gentle ? 0.095 : 0.018
        let token=generation
        let job=DispatchWorkItem { [weak self,id] in
            guard self != nil else {return}
            let success=ddc(id,"set",next) != nil
            DispatchQueue.main.async { [weak self] in
                guard let self,self.generation==token else {return}
                guard success else {
                    self.writing=false
                    self.maximum=nil
                    self.level=100
                    self.note="Ошибка DDC/CI · доступно затемнение"
                    self.ignoreUntil=Date().addingTimeInterval(15)
                    return
                }
                self.activeWrite=nil
                self.lastRaw=next
                self.advance()
            }
        }
        activeWrite=job
        queue.asyncAfter(deadline:.now()+delay,execute:job)
    }
    func sleep() {
        activeWrite?.cancel()
        paused=true
        generation += 1
        probing=false
        writing=false
        curve.clear()
        lux=nil
    }
    func wake() {
        paused=false
        probe()
    }
    func disconnect() {
        connected=false
        sleep()
        shade?.orderOut(nil)
    }
    func enableHiDPI() {
        guard live != nil else { return }
        refresh()
        guard let exact = DisplayModes(choices,current:current).matchingHiDPI else {
            let alert = NSAlert()
            alert.messageText = "HiDPI недоступен для этого режима"
            alert.informativeText = "Выберите другое разрешение или частоту в меню. Текущий режим сохранён."
            alert.runModal()
            return
        }
        apply(exact)
    }
    func apply(_ mode:MonitorMode) {
        guard live != nil, let old = MonitorMode.current(id), !old.matches(mode) else { return }
        defer { refresh() }
        let alert = NSAlert()
        let success = setMode(mode,on:id)
        guard success, let actual = MonitorMode.current(id), mode.matches(actual) else {
            let unchanged = MonitorMode.current(id).map { old.matches($0) } ?? false
            let restored = unchanged || (live != nil && setMode(old,on:id))
            alert.messageText = "macOS не применила \(mode.title)"
            if !restored { alert.informativeText = "Проверьте разрешение в настройках дисплеев macOS." }
            alert.runModal()
            return
        }
        alert.messageText = "Оставить \(actual.title)?"
        alert.informativeText = "Через 15 секунд вернётся прежнее разрешение."
        alert.addButton(withTitle:"Оставить")
        alert.addButton(withTitle:"Вернуть")
        let timer = Timer(timeInterval:15,repeats:false) { _ in NSApp.abortModal() }
        RunLoop.main.add(timer,forMode:.modalPanel)
        NSApp.activate()
        let result = alert.runModal()
        timer.invalidate()
        if result != .alertFirstButtonReturn, live != nil, !setMode(old,on:id) {
            let error = NSAlert()
            error.messageText = "Не удалось восстановить разрешение. Откройте настройки дисплеев macOS."
            error.runModal()
        }
    }
}

enum KeyTarget: String, CaseIterable {
    case automatic = "По курсору", mac = "Mac", external = "Монитор"
    func resolve(_ point: CGPoint, screens: [(ID, CGRect)], selected: ID) -> ID? {
        switch self {
        case .mac: return nil
        case .external: return screens.contains { $0.0 == selected } ? selected : nil
        case .automatic: return screens.first { $0.1.contains(point) }?.0
        }
    }
}

final class Controller: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var monitors: [Monitor] = []
    @Published var selected: ID = 0
    @Published var enabled = false
    @Published var routing = KeyTarget(rawValue: UserDefaults.standard.string(forKey:"keyTarget") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(routing.rawValue,forKey:"keyTarget"); checkKeys() }
    }
    @Published var trusted = false
    var target:Monitor? { monitors.first { $0.id == selected } }
    let builtIn = BuiltInDisplay()
    let login = LoginControl()
    let panel = NSPopover()
    lazy var item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
    lazy var keys = BrightnessKeys { [weak self] step in
        guard let self,
              let id = self.routing.resolve(NSEvent.mouseLocation, screens:NSScreen.external.map { ($0.did, $0.frame) }, selected:self.selected),
              let m = self.monitors.first(where: { $0.id == id }), m.ready else { return false }
        DispatchQueue.main.async {
            m.adjust(m.level + Double(step)*5)
        }
        return true
    }
    private let sensor=AmbientSensor()
    private let sensorQueue=DispatchQueue(label:"local.macdisplay.light",qos:.utility)
    private var sampling=false
    private var asleep=false
    private func readAmbient() {
        guard !sampling,!asleep,monitors.contains(where:{$0.autoLight}) else {return}
        guard NSScreen.screens.contains(where: { CGDisplayIsBuiltin($0.did) != 0 && CGDisplayIsAsleep($0.did)==0 }) else {
            monitors.forEach{$0.sample(nil)}
            return
        }
        sampling=true
        sensorQueue.async { [weak self] in
            guard let self else {return}
            let lux=self.sensor.readLux()
            DispatchQueue.main.async {
                self.sampling=false
                if !self.asleep {self.monitors.forEach{$0.sample(lux)}}
            }
        }
    }
    @objc func sleepDisplays() {
        asleep=true
        monitors.forEach{$0.sleep()}
    }
    @objc func wakeDisplays() {
        asleep=false
        scan()
        monitors.forEach{$0.wake()}
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            guard let self,!self.asleep else {return}
            self.monitors.filter{$0.maximum==nil}.forEach{$0.probe()}
            self.readAmbient()
        }
    }
    private var panelTimer:Timer?
    var poll:Timer?
    func applicationDidFinishLaunching(_ notification:Notification) {
        login.installIfRequested()
        item.button?.image = NSImage(systemSymbolName:"display",accessibilityDescription:"MacDisplay")
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "MacDisplay · Яркость дисплеев"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        panel.behavior = .transient
        panel.delegate = self
        NotificationCenter.default.addObserver(self,selector:#selector(scan),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        let center=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self,selector:#selector(sleepDisplays),name:name,object:nil)
        }
        for name in [NSWorkspace.didWakeNotification,NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self,selector:#selector(wakeDisplays),name:name,object:nil)
        }
        scan()
        poll = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in self?.checkKeys(); self?.readAmbient() }
        if CommandLine.arguments.contains("--show") { toggle() }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.65) { [weak self] in self?.readAmbient() }
    }
    @objc func scan() {
        builtIn.refresh()
        let screens = NSScreen.external
        for m in monitors where !screens.contains(where:{$0.did == m.id}) { m.disconnect() }
        monitors = screens.map { s in
            if let m = monitors.first(where:{$0.id == s.did}) { m.refresh(); return m }
            return Monitor(s)
        }
        if target == nil { selected = monitors.first?.id ?? 0 }
        checkKeys()
    }
    func checkKeys() {
        let access = AXIsProcessTrusted()
        if access != trusted { trusted = access }
        if access && target != nil && routing != .mac { keys.start() }
        else { keys.stop() }
        if enabled != keys.active { enabled = keys.active }
    }
    private func fitPanel(_ height:CGFloat, on screen:NSScreen?) {
        let available = (screen?.visibleFrame.height ?? 640) - 48
        let size = NSSize(width:338,height:min(ceil(height), max(100, floor(available))))
        if panel.contentSize != size { panel.contentSize = size }
    }
    @objc func toggle() {
        if panel.isShown { panel.performClose(nil); return }
        login.refresh()
        scan()
        if let m = target, m.maximum != nil { m.probe() }
        if let b = item.button {
            // The status item may now be on a different screen, or the controls may have changed.
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? b.window?.screen
            let content = Dashboard(c:self)
            let height = NSHostingView(rootView:content).fittingSize.height
            let host = NSHostingController(rootView:ScrollView(.vertical) {
                content.onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { [weak self] value in
                    guard let self, value > 0 else { return }
                    self.fitPanel(value,on:self.panel.contentViewController?.view.window?.screen ?? screen)
                }
            }.scrollBounceBehavior(.basedOnSize))
            host.sizingOptions = []
            panel.contentViewController = host
            fitPanel(height,on:screen)
            NSApp.activate()
            panel.show(relativeTo:b.bounds,of:b,preferredEdge:.minY)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if !panel.isShown { toggle() }
        return true
    }
}
extension Controller:NSPopoverDelegate {
    func popoverDidShow(_ notification:Notification) {
        panelTimer?.invalidate()
        let timer=Timer(timeInterval:0.3,repeats:true) { [weak self] _ in self?.builtIn.refresh() }
        panelTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func popoverDidClose(_ notification:Notification) {
        panelTimer?.invalidate()
        panelTimer=nil
        builtIn.setEditing(false)
        panel.contentViewController = nil
    }
}
struct DisplayControls: View {
    @ObservedObject var m:Monitor
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            BrightnessRow(title:m.name,icon:"display",label:"Яркость внешнего монитора",
                value:m.level,minimum:5,available:m.ready,adjust:{m.adjust($0)})
            Toggle(isOn:Binding(get:{m.autoLight},set:{m.setAuto($0)})) {
                HStack(spacing:6) {
                    Text("Автояркость монитора")
                    Spacer()
                    if m.autoLight {
                        Text(m.lux.map { "\($0) лк" } ?? "Ожидание датчика")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                }
            }.toggleStyle(.switch).controlSize(.small).disabled(!m.ready)
             .accessibilityLabel("Автояркость")
             .help("По датчику света MacBook. Установите комфортную яркость вручную, чтобы запомнить её для текущего освещения.")
            ResolutionControls(m:m)
        }
    }
}

struct ResolutionControls: View {
    @ObservedObject var m:Monitor

    private func items(_ list:[MonitorMode],rates:Bool=false,defaultMode:MonitorMode?=nil) -> some View {
        ForEach(list,id:\.title) { mode in
            let changesRate = m.current.map { $0.refreshRate != mode.refreshRate } ?? false
            let isDefault = mode.resolution == defaultMode?.resolution && mode.retina == defaultMode?.retina
            let size = mode.resolution.title + (isDefault ? " (по умолчанию)" : "")
            let title = rates ? mode.frequency : size + (changesRate ? " · " + mode.frequency : "")
            Button {
                DispatchQueue.main.async { m.apply(mode) }
            } label: {
                if mode.title == m.current?.title { Label(title,systemImage:"checkmark") }
                else { Text(title) }
            }
        }
    }

    private func picker(_ name:String,_ text:String,_ list:DisplayModes,rates:Bool=false) -> some View {
        Menu {
            if rates {
                items(list.rates,rates:true)
            } else {
                if !list.standard.isEmpty {
                    Section("Стандартные") { items(list.standard,defaultMode:list.defaultMode) }
                }
                if !list.primary.isEmpty {
                    Section("HiDPI") {
                        items(list.primary,defaultMode:list.defaultMode)
                        if !list.additional.isEmpty {
                            Menu("Ещё HiDPI") { items(list.additional,defaultMode:list.defaultMode) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing:4) {
                Text(text).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.82)
                Image(systemName:"chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.frame(maxWidth:.infinity).frame(height:32).contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .glassEffect(.regular.interactive(),in:.capsule)
        .accessibilityLabel(name).accessibilityValue(text)
    }

    var body:some View {
        let list = DisplayModes(m.choices,current:m.current)
        if !list.standard.isEmpty || !list.primary.isEmpty {
            HStack(spacing:7) {
                if m.current?.retina == true {
                    Label("HiDPI",systemImage:"checkmark").font(.callout.weight(.medium))
                        .foregroundStyle(Color.accentColor).fixedSize()
                } else {
                    Button("HiDPI") { m.enableHiDPI() }
                    .buttonStyle(.glassProminent).controlSize(.regular)
                    .accessibilityLabel("Включить HiDPI")
                    .help(list.matchingHiDPI?.title ?? "HiDPI недоступен при текущем разрешении и частоте")
                }
                picker("Разрешение",m.current?.resolution.title ?? "Разрешение",list)
                if let current=m.current {
                    picker("Частота обновления",current.frequency,list,rates:true)
                        .frame(width:96).disabled(list.rates.count < 2)
                }
            }
        } else {
            Text("Нет доступных разрешений").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct LoginRow: View {
    @ObservedObject var login:LoginControl
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Toggle(isOn:Binding(get:{login.enabled},set:{login.setEnabled($0)})) {
                Text("Запускать при входе").frame(maxWidth:.infinity,alignment:.leading)
            }.toggleStyle(.switch).controlSize(.small)
            if let notice=login.notice {
                Text(notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button("Объекты входа…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.link)
            }
        }
    }
}

struct MonitorTitle: View {
    @ObservedObject var c:Controller
    @ObservedObject var m:Monitor
    var body:some View {
        VStack(alignment:.leading,spacing:2) {
            if c.monitors.count > 1 {
                Picker("Монитор",selection:$c.selected) {
                    ForEach(c.monitors,id:\.id) { Text($0.name).tag($0.id) }
                }.labelsHidden().lineLimit(1).frame(maxWidth:190)
            } else {
                Text("MacDisplay").font(.headline)
            }
            Text(m.maximum != nil && m.note.contains("Подсветка") ? "Внешний монитор · DDC/CI" : m.note)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct Dashboard: View {
    @ObservedObject var c:Controller
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            HStack(spacing:11) {
                Image(systemName:"display")
                    .font(.system(size:18,weight:.medium))
                    .foregroundStyle(.white).frame(width:38,height:38)
                    .background(Color.accentColor.gradient,in:Circle())
                    .accessibilityHidden(true)
                if let m=c.target { MonitorTitle(c:c,m:m) }
                else { Text("MacDisplay").font(.headline) }
                Spacer(minLength:0)
                Menu {
                    Button {
                        c.scan()
                        c.target?.probe()
                    } label: { Label("Обновить дисплеи",systemImage:"arrow.clockwise") }
                    Button {
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
                    } label: { Label("Настройки дисплеев…",systemImage:"display") }
                    Divider()
                    Button { NSApp.terminate(nil) } label: { Label("Завершить MacDisplay",systemImage:"power") }
                        .keyboardShortcut("q")
                } label: {
                    Image(systemName:"ellipsis").font(.body.bold()).frame(width:30,height:30).contentShape(Circle())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .glassEffect(.regular.interactive(),in:.circle)
                    .accessibilityLabel("Меню MacDisplay").help("Меню MacDisplay")
            }
            BuiltInControls(display:c.builtIn)
            if let m=c.target {
                DisplayControls(m:m).id(m.id)
            } else {
                Text("Подключите внешний монитор и выберите расширенный рабочий стол.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Text("Клавиши яркости").fontWeight(.medium)
                    Spacer()
                    Text("F1 / F2").font(.caption).foregroundStyle(.secondary)
                }
                RoutePicker(selection:$c.routing)
                if !c.trusted && c.routing != .mac {
                    Button("Разрешить управление клавишами…") {
                        let opts = ["AXTrustedCheckOptionPrompt":true] as CFDictionary
                        _ = AXIsProcessTrustedWithOptions(opts)
                        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }.buttonStyle(.link).font(.callout)
                } else if c.trusted && !c.enabled && c.target != nil && c.routing != .mac {
                    Text("Клавиши пока управляют только Mac.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            LoginRow(login:c.login)
            Button { NSApp.terminate(nil) } label: {
                Label("Завершить MacDisplay",systemImage:"power")
                    .frame(maxWidth:.infinity)
            }.buttonStyle(.glass).controlSize(.large)
        }.padding(.horizontal,18).padding(.vertical,15).frame(width:338).fixedSize(horizontal:false,vertical:true)
    }
}
let app = NSApplication.shared
if CommandLine.arguments.contains("--test-light") {
    var curve=LightCurve()
    precondition(curve.sample(57,current:71)==nil)
    precondition(curve.sample(58,current:71)==nil)
    var current=71.0
    for _ in 0..<8 {current=curve.sample(3,current:current) ?? current}
    precondition(current<55)
    print("Dark",current)
    for _ in 0..<8 {current=curve.sample(900,current:current) ?? current}
    precondition(current>90)
    print("Bright",current)
    curve.calibrate(45)
    precondition(curve.sample(900,current:45)==nil)
    for start in stride(from:0,through:100,by:5) {
        for end in 0...100 {
            for gentle in [true,false] {
                var raw=start
                while raw != end {
                    let step=BrightnessRamp.next(raw,end,slowly:gentle)
                    precondition(abs(step-end)<abs(raw-end) && (min(start,end)...max(start,end)).contains(step))
                    raw=step
                }
            }
        }
    }
    print("Ramps OK. Sensor:",AmbientSensor().readLux() as Any)
    exit(0)
}
if CommandLine.arguments.contains("--test-modes") {
    // Exercise the private format without changing the display configuration.
    func fixture(_ width:Int,_ height:Int,_ hz:Int,_ scale:Int=2) -> MonitorMode? {
        var words=[UInt32](repeating:0,count:53)
        words[2]=UInt32(width)
        words[3]=UInt32(height)
        words[46]=212
        words[47]=UInt32(hz)*65536
        words[48]=3
        words[50]=UInt32(width*scale)
        words[51]=UInt32(height*scale)
        words[52]=Float(scale).bitPattern
        return MonitorMode(description:words,index:0)
    }
    let wanted=fixture(2048,1152,100)!
    let alternatives=[fixture(1280,720,100)!,fixture(2048,1152,75)!]
    precondition(fixture(2048,1152,100,1)==nil)
    precondition(MonitorMode(description:[],index:0)==nil)
    precondition(DisplayModes(alternatives,current:wanted).matchingHiDPI==nil)
    precondition(DisplayModes(alternatives+[wanted],current:wanted).matchingHiDPI?.matches(wanted)==true)
    let sizes = [(1280,720),(1024,576),(960,540),(960,600),(840,525),(800,600),(1280,720)]
        .map { Resolution(width:$0.0,height:$0.1) }
    precondition(Resolution.primary(sizes,active:nil) == Array(sizes.prefix(3)))
    precondition(Resolution.primary([],active:nil).isEmpty)
    let standardSizes = [2560,2048,1920,1600,1280].map { Resolution(width:$0,height:$0*9/16) }
    precondition(Resolution.primary(standardSizes + [Resolution(width:1920,height:1200),Resolution(width:1344,height:756)],active:nil) == standardSizes)
    let many = [3840,3200,2560,2048,1920,1600,1280,960].map { Resolution(width:$0,height:$0*9/16) }
    let short = Resolution.primary(many,active:many.last)
    precondition(short.count == 5 && short.first == many.first && short.last == many.last)
    for screen in NSScreen.external {
        let options = modes(screen.did)
        let current = MonitorMode.current(screen.did)
        let list = DisplayModes(options,current:current)
        print(screen.localizedName,list.primary.map(\.title))
        print("Additional",list.additional.map(\.title))
        if let match=list.matchingHiDPI {
            print("HiDPI button:",match.title,"render",match.pixelWidth,"x",match.pixelHeight)
        }
        print("Standard",list.standard.map(\.title),"Default",list.defaultMode?.title ?? "—")
        precondition(list.primary.count <= 5 && Set(list.primary.map(\.resolution)).count == list.primary.count)
        let standardOnly = DisplayModes(options.filter { !$0.retina },current:current)
        precondition(standardOnly.primary.isEmpty && standardOnly.additional.isEmpty)
        let supported = Dictionary(grouping:options.filter(\.retina),by:\.resolution)
        for option in options {
            let menu = DisplayModes(options,current:option)
            let expected = options.first { $0.retina && $0.resolution == option.resolution && abs($0.refreshRate-option.refreshRate) < 0.001 }
            precondition(menu.matchingHiDPI?.title == expected?.title)
            let all = menu.primary + menu.additional
            precondition(all.allSatisfy(\.retina) && all.count == supported.count)
            precondition(Set(all.map(\.resolution)) == Set(supported.keys))
            for mode in all {
                let hz = supported[mode.resolution]!.map(\.refreshRate)
                precondition(mode.refreshRate == (hz.contains(option.refreshRate) ? option.refreshRate : hz.max()!))
            }
            precondition(menu.standard.allSatisfy { !$0.retina })
            precondition(Set(menu.standard.map(\.resolution)).count == menu.standard.count)
            precondition(menu.rates.allSatisfy { $0.retina == option.retina && $0.resolution == option.resolution })
            precondition(menu.rates.contains { $0.title == option.title })
            let selectedGroup = option.retina ? menu.primary : menu.standard
            precondition(selectedGroup.contains { $0.title == option.title })
        }
        print("Checked",options.count,"modes")
    }
    exit(0)
}
if CommandLine.arguments.contains("--test-routing") {
    let displays: [(ID, CGRect)] = [(3,CGRect(x:-1200,y:0,width:1200,height:800)),(4,CGRect(x:0,y:900,width:1200,height:800))]
    let mac = CGPoint(x:300,y:300), left = CGPoint(x:-30,y:20)
    precondition(KeyTarget.automatic.resolve(mac,screens:displays,selected:3) == nil)
    precondition(KeyTarget.automatic.resolve(left,screens:displays,selected:4) == 3)
    precondition(KeyTarget.automatic.resolve(CGPoint(x:5,y:950),screens:displays,selected:3) == 4)
    precondition(KeyTarget.mac.resolve(left,screens:displays,selected:3) == nil)
    precondition(KeyTarget.external.resolve(mac,screens:displays,selected:4) == 4)
    precondition(KeyTarget.external.resolve(mac,screens:[],selected:4) == nil)
    for screen in NSScreen.screens {
        let id = KeyTarget.automatic.resolve(CGPoint(x:screen.frame.midX,y:screen.frame.midY),screens:NSScreen.external.map{($0.did,$0.frame)},selected:0)
        print(screen.localizedName,id.map(String.init) ?? "macOS")
        precondition(id == (NSScreen.external.contains(screen) ? screen.did : nil))
    }
    print("OK")
    exit(0)
}
if CommandLine.arguments.contains("--check") {
    for s in NSScreen.external {
        let list = modes(s.did)
        print(s.localizedName,MonitorMode.current(s.did)?.title ?? "?",list.count,"modes")
        print(list.filter{$0.retina}.prefix(15).map{$0.title})
        print("DDC",ddc(s.did,"get") ?? -1,ddc(s.did,"max") ?? -1)
    }
    print("AX",AXIsProcessTrusted())
    exit(0)
}
if CommandLine.arguments.contains("--login-status") {
    print("Login status:", SMAppService.mainApp.status.rawValue, "enabled:", SMAppService.mainApp.status == .enabled)
    exit(0)
}
let controller = Controller()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
