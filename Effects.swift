import SwiftUI
import AppKit

struct LightCurve {
    var bias: Double?
    var filtered: Double?
    var last: Double?
    static func coordinate(_ lux:Double) -> Double { log2(1 + max(0,lux) / 5) * 10 }
    mutating func clear() { filtered=nil; last=nil }
    mutating func calibrate(_ value:Double) {
        filtered=last
        bias=last.map { value - $0 }
    }
    mutating func sample(_ lux:Double, current:Double) -> Double? {
        let point=Self.coordinate(lux)
        last=point
        let smooth=(filtered ?? point)*0.55 + point*0.45
        filtered=smooth
        guard let bias else { calibrate(current); return nil }
        let target=max(5,min(100,(smooth + bias).rounded()))
        return abs(target-current) >= 3 ? target : nil
    }
}
enum BrightnessRamp {
    static func next(_ from:Int, _ to:Int, slowly:Bool) -> Int {
        let delta=to-from
        let stride=max(1,Int(ceil(Double(abs(delta))/(slowly ? 12 : 4))))
        return from + (delta < 0 ? -1 : 1)*min(abs(delta),stride)
    }
}

private final class Meter:ObservableObject {
    @Published var value:Double = 0
}
private struct Indicator: View {
    @ObservedObject var meter:Meter
    @Environment(\.accessibilityReduceMotion) var reduce
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:"sun.max.fill")
                .font(.system(size:23,weight:.medium))
                .frame(width:28,height:28)
            HStack(spacing:1) {
                ForEach(0..<16,id:\.self) { segment in
                    Rectangle()
                        .fill(.primary.opacity(0.18))
                        .overlay(alignment:.leading) {
                            GeometryReader { g in
                                let fill=min(1,max(0,meter.value*0.16-Double(segment)))
                                Rectangle().fill(.primary).frame(width:g.size.width*fill)
                            }
                        }
                }
            }
            .frame(width:214,height:4)
            .clipShape(Capsule())
        }
        .padding(.leading,22).padding(.trailing,31)
        .frame(width:307,height:66)
        .glassEffect(.regular,in:.capsule)
        .animation(reduce ? nil : .smooth(duration:0.18),value:meter.value)
        .frame(width:327,height:86)
    }
}

final class BrightnessHUD {
    static let shared=BrightnessHUD()
    private let meter=Meter()
    private var hide:Timer?
    private var serial=0
    private lazy var window:NSPanel = {
        let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:327,height:86),
                          styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isFloatingPanel=true
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.screenSaver.rawValue+1)
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        panel.hidesOnDeactivate=false
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow=false
        panel.ignoresMouseEvents=true
        panel.isReleasedWhenClosed=false
        panel.contentView=NSHostingView(rootView:Indicator(meter:meter))
        return panel
    }()
    func show(_ level:Double,on screen:NSScreen) {
        serial += 1
        let token=serial
        hide?.invalidate()
        // The panel has a transparent 10 pt margin around the glass.
        let frame=screen.visibleFrame
        let final=NSPoint(x:round(frame.maxX-window.frame.width),y:round(frame.maxY-window.frame.height))
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !window.isVisible || window.screen != screen || window.frame.origin != final {
            window.setFrameOrigin(final)
            window.alphaValue=0
            window.orderFrontRegardless()
        }
        meter.value=level
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration=reduce ? 0 : 0.13
            window.animator().alphaValue=1
        }
        let timer=Timer(timeInterval:1.15,repeats:false) { [weak self] _ in
            guard let self, self.serial==token else {return}
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration=reduce ? 0 : 0.22
                self.window.animator().alphaValue=0
            } completionHandler: {
                if self.serial==token {self.window.orderOut(nil)}
            }
        }
        hide=timer
        RunLoop.main.add(timer,forMode:.common)
    }
}

struct RoutePicker: View {
    @Binding var selection:KeyTarget
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        let modes=KeyTarget.allCases
        let index=modes.firstIndex(of:selection) ?? 0
        HStack(spacing:0) {
            ForEach(modes,id:\.self) { mode in
                let selected=mode == selection
                Button {
                    withAnimation(reduce ? nil : .spring(duration:0.36,bounce:0.16)) {
                        selection=mode
                    }
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size:12.5,weight:selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(maxWidth:.infinity).frame(height:30)
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
                 .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .background {
            GeometryReader { g in
                let width=g.size.width / CGFloat(modes.count)
                Capsule().fill(Color.accentColor.opacity(0.13))
                    .frame(width:width,height:g.size.height)
                    .glassEffect(.regular.tint(Color.accentColor.opacity(0.21)),in:.capsule)
                    .offset(x:width*CGFloat(index))
            }.allowsHitTesting(false)
        }
        .padding(3).background(.primary.opacity(0.07),in:Capsule())
        .help("«По курсору» меняет яркость экрана под указателем.")
    }
}
