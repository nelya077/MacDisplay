import Foundation
import CoreGraphics
import IOKit.graphics

struct Resolution: Hashable {
    let width: Int
    let height: Int
    var title: String { "\(width) × \(height)" }
    var aspect: Double { Double(width) / Double(height) }
    var longEdge: Int { max(width,height) }

    // Use the display's shape, not a fixed 16:9 list. Always keep the active size.
    static func primary(_ sizes: [Resolution], active: Resolution?) -> [Resolution] {
        let unique = Set(sizes).sorted {
            $0.width == $1.width ? $0.height > $1.height : $0.width > $1.width
        }
        guard let largest = unique.max(by: { $0.width*$0.height < $1.width*$1.height }) else { return [] }
        let matching = unique.filter { abs($0.aspect / largest.aspect - 1) < 0.02 }
        let common = [7680,6016,5120,3840,3440,3200,3008,2880,2560,2304,2240,2048,1920,1680,1600,1440,1280,1024,960]
        var keep = Set([largest])
        if let active, unique.contains(active) { keep.insert(active) }
        for size in matching where keep.count < 5 && common.contains(size.longEdge) {
            keep.insert(size)
        }
        for size in matching where keep.count < 3 { keep.insert(size) }
        return unique.filter { keep.contains($0) }
    }
}

struct MonitorMode {
    let resolution: Resolution
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let ioFlags: UInt32
    let native: CGDisplayMode?
    let index: Int32?

    var retina: Bool { pixelWidth > resolution.width && pixelHeight > resolution.height }
    var frequency: String { refreshRate > 0 ? String(format:"%.5g Гц",refreshRate) : "Авто" }
    var title: String {
        resolution.title + (retina ? "   HiDPI" : "") + (refreshRate > 0 ? "   " + frequency : "")
    }
    init(_ mode:CGDisplayMode) {
        resolution = Resolution(width:mode.width,height:mode.height)
        pixelWidth = mode.pixelWidth
        pixelHeight = mode.pixelHeight
        refreshRate = mode.refreshRate
        ioFlags = mode.ioFlags
        native = mode
        index = nil
    }
    // Private CGS description layout. Reject unknown layouts and non-desktop modes.
    init?(description d:[UInt32],index:Int32) {
        let required = UInt32(kDisplayModeValidFlag | kDisplayModeSafeFlag)
        guard d.count >= 53, index >= 0, d[0] == UInt32(index), d[46] == 212,
              d[48] & required == required,
              d[2] > 0, d[3] > 0, d[2] <= 16384, d[3] <= 16384,
              Float(bitPattern:d[52]) == 2, d[50] == d[2]*2, d[51] == d[3]*2 else { return nil }
        resolution = Resolution(width:Int(d[2]),height:Int(d[3]))
        pixelWidth = Int(d[50])
        pixelHeight = Int(d[51])
        refreshRate = Double(d[47])/65536
        ioFlags = d[48]
        native = nil
        self.index = index
    }
    func matches(_ other:MonitorMode) -> Bool {
        resolution == other.resolution && pixelWidth == other.pixelWidth && pixelHeight == other.pixelHeight
            && abs(refreshRate-other.refreshRate) < 0.001
    }
    static func current(_ id:CGDirectDisplayID) -> MonitorMode? {
        CGDisplayCopyDisplayMode(id).map(MonitorMode.init)
    }
}

// Some external monitors expose scaled framebuffers only through WindowServer.
// Look up the optional functions at runtime and never persist a display-mode index.
private enum ScaledModes {
    typealias Count = @convention(c) (UInt32,UnsafeMutablePointer<Int32>) -> Int32
    typealias Detail = @convention(c) (UInt32,Int32,UnsafeMutableRawPointer,Int32) -> Int32
    typealias Configure = @convention(c) (CGDisplayConfigRef,UInt32,Int32) -> Int32
    private static let library = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",RTLD_LAZY)
    private static let count = library.flatMap { dlsym($0,"CGSGetNumberOfDisplayModes") }.map { unsafeBitCast($0,to:Count.self) }
    private static let detail = library.flatMap { dlsym($0,"CGSGetDisplayModeDescriptionOfLength") }.map { unsafeBitCast($0,to:Detail.self) }
    private static let configure = library.flatMap { dlsym($0,"CGSConfigureDisplayMode") }.map { unsafeBitCast($0,to:Configure.self) }

    static func extras(_ id:CGDirectDisplayID, for standard:Set<Resolution>) -> [MonitorMode] {
        guard !standard.isEmpty, let count, let detail, configure != nil else { return [] }
        var n:Int32=0
        guard count(id,&n)==0, (1...4096).contains(n) else { return [] }
        var result=[MonitorMode]()
        for index in 0..<n {
            var words=[UInt32](repeating:0,count:256)
            let status=words.withUnsafeMutableBytes { detail(id,index,$0.baseAddress!,Int32($0.count)) }
            if status==0, let mode=MonitorMode(description:words,index:index), standard.contains(mode.resolution) {
                result.append(mode)
            }
        }
        return result
    }

    static func apply(_ index:Int32, to id:CGDirectDisplayID) -> Bool {
        guard let configure else { return false }
        var transaction:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { return false }
        guard configure(transaction,id,index)==0 else {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        return CGCompleteDisplayConfiguration(transaction,.forSession) == .success
    }
}

func modes(_ id:CGDirectDisplayID) -> [MonitorMode] {
    let opts = [kCGDisplayShowDuplicateLowResolutionModes as String:true] as CFDictionary
    let raw = CGDisplayCopyAllDisplayModes(id,opts) as? [CGDisplayMode] ?? []
    var list = raw.filter { $0.isUsableForDesktopGUI() }.map(MonitorMode.init)
    if CGDisplayIsBuiltin(id)==0 && CGDisplayIsInMirrorSet(id)==0 {
        let standard = Resolution.primary(list.filter { !$0.retina }.map(\.resolution),active:nil)
        let extras = ScaledModes.extras(id,for:Set(standard))
        list += extras.filter { candidate in !list.contains { candidate.matches($0) } }
    }
    var seen = Set<String>()
    return list.filter { seen.insert($0.title).inserted }
        .sorted { $0.resolution.width == $1.resolution.width ? $0.refreshRate > $1.refreshRate : $0.resolution.width > $1.resolution.width }
}

func setMode(_ requested:MonitorMode, on id:CGDirectDisplayID) -> Bool {
    guard CGDisplayIsOnline(id) != 0, CGDisplayIsBuiltin(id)==0, CGDisplayIsInMirrorSet(id)==0,
          let selected=modes(id).first(where:{ requested.matches($0) }) else { return false }
    if let mode=selected.native { return CGDisplaySetDisplayMode(id,mode,nil) == .success }
    guard let index=selected.index else { return false }
    return ScaledModes.apply(index,to:id)
}

struct DisplayModes {
    let standard: [MonitorMode]
    let defaultMode: MonitorMode?
    let primary: [MonitorMode]
    let additional: [MonitorMode]
    let rates: [MonitorMode]
    let matchingHiDPI: MonitorMode?

    init(_ choices: [MonitorMode], current: MonitorMode?) {
        defaultMode = choices.first { $0.ioFlags & UInt32(kDisplayModeDefaultFlag) != 0 }
        func grouped(_ retina:Bool) -> [Resolution:MonitorMode] {
            Dictionary(grouping:choices.filter { $0.retina == retina },by:\.resolution)
                .compactMapValues { matches in
                    matches.first { $0.refreshRate == current?.refreshRate }
                        ?? matches.max { $0.refreshRate < $1.refreshRate }
                }
        }
        let normal = grouped(false)
        let high = grouped(true)
        let normalSizes = Resolution.primary(Array(normal.keys),active:current?.retina == false ? current?.resolution : nil)
        standard = normalSizes.compactMap { normal[$0] }
        let sizes = Resolution.primary(Array(high.keys),active:current?.retina == true ? current?.resolution : nil)
        primary = sizes.compactMap { high[$0] }
        additional = high.keys.filter { !sizes.contains($0) }.sorted {
            $0.width == $1.width ? $0.height > $1.height : $0.width > $1.width
        }.compactMap { high[$0] }
        matchingHiDPI = current.flatMap { active in
            choices.first { $0.retina && $0.resolution == active.resolution && abs($0.refreshRate-active.refreshRate) < 0.001 }
        }
        rates = choices.filter { $0.retina == current?.retina && $0.resolution == current?.resolution }
    }
}
