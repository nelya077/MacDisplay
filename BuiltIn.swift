import AppKit
import SwiftUI

/// The built-in display is controlled independently of the DDC/CI pipeline.
final class BuiltInDisplay: ObservableObject {
    private typealias Reader = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Writer = @convention(c) (UInt32, Float) -> Int32
    private let read: Reader?
    private let write: Writer?
    private var display: ID?
    private var editing = false
    private var lastChange=Date.distantPast
    @Published private(set) var present = false
    @Published private(set) var value = 0.0
    @Published private(set) var message: String?

    init() {
        let handle=dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",RTLD_LAZY)
        read=handle.flatMap { dlsym($0,"DisplayServicesGetBrightness") }.map {unsafeBitCast($0,to:Reader.self)}
        write=handle.flatMap { dlsym($0,"DisplayServicesSetBrightness") }.map {unsafeBitCast($0,to:Writer.self)}
    }
    private var screen:NSScreen? {
        NSScreen.screens.first { $0.did != 0 && CGDisplayIsBuiltin($0.did) != 0 && CGDisplayIsActive($0.did) != 0 }
    }
    func refresh() {
        let id=screen?.did
        if id != display {
            display=id
            present=id != nil
            editing=false
            message=nil
            lastChange = .distantPast
        }
        guard let id, !editing, Date().timeIntervalSince(lastChange)>0.45 else {return}
        var level:Float=0
        guard let read, write != nil, read(id,&level)==0, level.isFinite, (0...1).contains(level) else {
            message="Яркость MacBook недоступна"
            return
        }
        if message != nil {message=nil}
        let newValue=Double(level)*100
        if abs(newValue-value)>0.001 {value=newValue}
    }
    func setEditing(_ active:Bool) {editing=active}
    func adjust(_ requested:Double) {
        guard let display, let screen, screen.did==display, let write, requested.isFinite else {return}
        let newValue=min(100,max(0,requested))
        guard write(display,Float(newValue/100))==0 else {
            message="Не удалось изменить яркость MacBook"
            editing=false
            return
        }
        value=newValue
        lastChange=Date()
        BrightnessHUD.shared.show(value,on:screen)
    }
}

struct BrightnessRow:View {
    let title:String
    let icon:String
    let label:String
    let value:Double
    let minimum:Double
    let available:Bool
    let adjust:(Double)->Void
    var editing:(Bool)->Void = { _ in }

    var body:some View {
        VStack(spacing:6) {
            HStack(spacing:7) {
                Image(systemName:icon).frame(width:18).foregroundStyle(.secondary)
                Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer()
                if available {
                    Text(value/100, format:.percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary)
                } else {Text("—").foregroundStyle(.secondary)}
            }
            HStack(spacing:10) {
                Image(systemName:"sun.min.fill").font(.body).accessibilityHidden(true)
                Slider(value:Binding(get:{value},set:adjust),in:minimum...100,onEditingChanged:editing)
                    .disabled(!available)
                    .accessibilityLabel(label)
                    .accessibilityValue(available ? "\(Int(value.rounded())) %" : "Недоступно")
                Image(systemName:"sun.max.fill").font(.title3).accessibilityHidden(true)
            }.foregroundStyle(.secondary)
        }
    }
}

struct BuiltInControls:View {
    @ObservedObject var display:BuiltInDisplay
    var body:some View {
        if display.present {
            BrightnessRow(title:"MacBook",icon:"laptopcomputer",label:"Яркость MacBook",
                value:display.value,minimum:0,available:display.message==nil,
                adjust:display.adjust,editing:display.setEditing)
            if let message=display.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
