// Says whether this macOS has the private calls the app depends on (Sources/SystemBar.swift), without
// showing anything. To check a Mac or a macOS the app has not been tried on:
//   swiftc -O -o build/probe dev/probe.swift && build/probe
// It exits with 1 when a call the bar cannot do without is missing.
import AppKit

var missing = 0
func report(_ found: Bool, _ what: String, needed: Bool = true) {
    print(found ? "ok      " : needed ? "MISSING " : "absent  ", what)
    if !found && needed { missing += 1 }
}
func classMethod(_ c: AnyClass, _ selector: String) -> Bool { class_getClassMethod(c, NSSelectorFromString(selector)) != nil }

#if arch(x86_64)
let arch = "x86_64"
#else
let arch = "arm64"
#endif
var size = 0
sysctlbyname("hw.model", nil, &size, nil, 0)
var model = [CChar](repeating: 0, count: max(size, 1))
sysctlbyname("hw.model", &model, &size, nil, 0)
var translated: Int32 = 0
size = MemoryLayout<Int32>.size
sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(String(cString: model)), \(arch)\(translated == 1 ? " under Rosetta" : "")")

// The bar itself.
report(classMethod(NSTouchBar.self, "presentSystemModalTouchBar:placement:systemTrayItemIdentifier:"), "+[NSTouchBar presentSystemModalTouchBar:placement:systemTrayItemIdentifier:]")
report(classMethod(NSTouchBar.self, "dismissSystemModalTouchBar:"), "+[NSTouchBar dismissSystemModalTouchBar:]")
// The Orca button in the Control Strip.
report(classMethod(NSTouchBarItem.self, "addSystemTrayItem:"), "+[NSTouchBarItem addSystemTrayItem:]")
report(classMethod(NSTouchBarItem.self, "removeSystemTrayItem:"), "+[NSTouchBarItem removeSystemTrayItem:]")
let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW)
report(dfr != nil, "DFRFoundation.framework")
report(dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") != nil, "DFRElementSetControlStripPresenceForIdentifier")
// Keeping the bar lit while dictating: the app does without it.
dlopen("/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness", RTLD_NOW)
let client = (NSClassFromString("DFRBrightnessClient") as? NSObject.Type)?.init()
report(client?.responds(to: NSSelectorFromString("getDimmingStep")) == true, "-[DFRBrightnessClient getDimmingStep]", needed: false)
report(client?.responds(to: NSSelectorFromString("dimToStep:")) == true, "-[DFRBrightnessClient dimToStep:]", needed: false)
// dev/tap.swift.
report(dlsym(dfr, "DFRFoundationPostEventWithMouseActivity") != nil, "DFRFoundationPostEventWithMouseActivity (dev/tap.swift)", needed: false)
// The icons of the default layout.
for name in ["arrow.triangle.branch", "sparkles", "terminal", "magnifyingglass", "trash", "mic.fill", "chevron.left", "paperplane.fill", "eye", "xmark"] {
    report(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "symbol \(name)")
}
report(["plus.forwardslash.minus", "plus.slash.minus"].contains { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "symbol plus.forwardslash.minus, or its older name")
// A Mac without a Touch Bar has all of this too, and macOS reports the same strip size there: this cannot say
// whether the Mac has one.
print(missing == 0 ? "This macOS has everything the bar needs." : "\(missing) call(s) the bar needs are missing.")
exit(missing == 0 ? 0 : 1)
