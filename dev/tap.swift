// Taps the Touch Bar at x points from its left edge, for testing a build without a finger:
//   swiftc -O -o build/tap dev/tap.swift && build/tap 26
// It posts through the call the Touch Bar simulator uses, so the tap reaches whatever is on the bar, system
// buttons included. A press and a release alone are not taken as a tap: there has to be a drag between them.
// The process that runs it needs the Accessibility permission (a terminal that has it will do).
import AppKit

let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
guard let symbol = dlsym(dfr, "DFRFoundationPostEventWithMouseActivity") else {
    print("this macOS has no DFRFoundationPostEventWithMouseActivity")
    exit(1)
}
typealias Post = @convention(c) (UInt, CGPoint) -> Void
let post = unsafeBitCast(symbol, to: Post.self)
guard let x = CommandLine.arguments.dropFirst().first.flatMap(Double.init) else {
    print("usage: tap <x in points, 0…1004>")
    exit(1)
}
let point = CGPoint(x: x, y: 15)
post(NSEvent.EventType.leftMouseDown.rawValue, point)
usleep(120_000)
post(NSEvent.EventType.leftMouseDragged.rawValue, point)
usleep(60_000)
post(NSEvent.EventType.leftMouseUp.rawValue, point)
usleep(200_000)   // let the release leave before the process exits
