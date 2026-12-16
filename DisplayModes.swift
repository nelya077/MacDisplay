import Foundation
import CoreGraphics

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

extension CGDisplayMode {
    var resolution: Resolution { Resolution(width:width,height:height) }
    var frequency: String { refreshRate > 0 ? String(format:"%.5g Гц",refreshRate) : "Авто" }
}

struct HiDPIModes {
    let primary: [CGDisplayMode]
    let rates: [CGDisplayMode]
    let recommended: CGDisplayMode?

    init(_ choices: [CGDisplayMode], current: CGDisplayMode?) {
        let options = choices.filter(\.retina)
        let active = current.flatMap { $0.retina ? $0.resolution : nil }
        let sizes = Resolution.primary(options.map(\.resolution),active:active)
        primary = sizes.compactMap { size in
            let matches = options.filter { $0.resolution == size }
            return matches.first { $0.refreshRate == current?.refreshRate } ?? matches.first
        }
        recommended = primary.first { $0.resolution == current?.resolution } ?? primary.first
        rates = options.filter { $0.resolution == active }
    }
}
