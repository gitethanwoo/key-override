import Foundation
import AppKit
import Quartz

private enum Mode: String {
    case monitor = "monitor"
    case remapF2 = "remap-f2"
    case menu = "menu"

    static func fromArgument(_ value: String?) -> Mode? {
        guard let value else {
            return nil
        }
        return Mode(rawValue: value)
    }

    static func printUsage() {
        print(
            """
            Usage:
              key-override monitor
              key-override remap-f2 [--verbose]
              key-override menu [--verbose]

            Modes:
              monitor   Logs key signal details from a global event tap.
              remap-f2  Suppresses F2 and emits mouse button 8 globally.
              menu      Runs remap in a menu bar app with Restart and Quit.

            Options:
              --verbose  Print event-by-event logs while remapping.
            """
        )
    }
}

private enum Constants {
    static let standardF2KeyCode: CGKeyCode = 120
    static let mediaF2KeyCode: CGKeyCode = 144
    static let remappedMouseButtonNumber: Int64 = 8
    static let syntheticRemapTag: Int64 = 0x6B65794F76657272 // "keyOverr"
}

private struct CLIOptions {
    let mode: Mode
    let verboseEvents: Bool

    static func parse(arguments: [String]) -> CLIOptions? {
        guard let mode = Mode.fromArgument(arguments.first) else {
            return nil
        }

        var verboseEvents = false
        for option in arguments.dropFirst() {
            switch option {
            case "--verbose":
                verboseEvents = true
            default:
                return nil
            }
        }

        if mode == .monitor {
            verboseEvents = true
        }

        return CLIOptions(mode: mode, verboseEvents: verboseEvents)
    }
}

private final class KeyEventTap {
    private let mode: Mode
    private let verboseEvents: Bool
    private var tapPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    init(mode: Mode, verboseEvents: Bool) {
        self.mode = mode
        self.verboseEvents = verboseEvents
    }

    func start() -> Bool {
        if tapPort != nil {
            return true
        }

        let keyDownMask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let keyUpMask = CGEventMask(1 << CGEventType.keyUp.rawValue)
        let flagsChangedMask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let otherMouseDownMask = CGEventMask(1 << CGEventType.otherMouseDown.rawValue)
        let otherMouseUpMask = CGEventMask(1 << CGEventType.otherMouseUp.rawValue)
        let eventMask = mode == .monitor
            ? (keyDownMask | keyUpMask | flagsChangedMask | otherMouseDownMask | otherMouseUpMask)
            : (keyDownMask | keyUpMask | otherMouseDownMask | otherMouseUpMask)
        let tapOptions: CGEventTapOptions = mode == .monitor ? .listenOnly : .defaultTap

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: tapOptions,
            eventsOfInterest: eventMask,
            callback: eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            fputs("Failed to create event tap. Check Input Monitoring/Accessibility permissions.\n", stderr)
            return false
        }

        guard let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            fputs("Failed to create run loop source.\n", stderr)
            return false
        }

        tapPort = tap
        self.runLoopSource = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tapPort {
            CGEvent.tapEnable(tap: tapPort, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        if let tapPort {
            CFMachPortInvalidate(tapPort)
        }
        runLoopSource = nil
        tapPort = nil
    }

    func run() -> Never {
        guard start() else {
            exit(EXIT_FAILURE)
        }

        print("Started mode: \(mode.rawValue)")
        print("Press Control+C to stop.")
        CFRunLoopRun()
        fatalError("Run loop unexpectedly exited.")
    }

    deinit {
        stop()
    }

    func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            print("[tap] Disabled (\(eventTypeName(type))). Re-enabling.")
            if let tapPort {
                CGEvent.tapEnable(tap: tapPort, enable: true)
            }
            return nil
        }

        guard type == .keyDown || type == .keyUp || type == .flagsChanged || type == .otherMouseDown || type == .otherMouseUp else {
            return Unmanaged.passUnretained(event)
        }

        let mouseButtonNumber = event.getIntegerValueField(.mouseEventButtonNumber)
        let keyCode = CGKeyCode(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let sourceTag = event.getIntegerValueField(.eventSourceUserData)
        let keyName = (type == .otherMouseDown || type == .otherMouseUp) ? "N/A" : (keyNameByCode[keyCode] ?? "Unknown")
        let mouseInfo: String

        if type == .otherMouseDown || type == .otherMouseUp {
            mouseInfo = "button=\(mouseButtonNumber) "
        } else {
            mouseInfo = ""
        }

        if verboseEvents {
            print(
                "[\(mode.rawValue)] type=\(eventTypeName(type)) \(mouseInfo)keyCode=\(keyCode) key=\(keyName) " +
                    "flags=\(readableFlags(flags)) rawFlags=\(flagsHex(flags)) sourceTag=\(sourceTag)"
            )
        }

        let isRemapTriggerKey = keyCode == Constants.standardF2KeyCode || keyCode == Constants.mediaF2KeyCode

        if mode == .remapF2, (type == .keyDown || type == .keyUp), isRemapTriggerKey, sourceTag != Constants.syntheticRemapTag {
            let isKeyDown = type == .keyDown
            let syntheticType: CGEventType = isKeyDown ? .otherMouseDown : .otherMouseUp
            guard let synthetic = CGEvent(
                mouseEventSource: nil,
                mouseType: syntheticType,
                mouseCursorPosition: event.location,
                mouseButton: .center
            ) else {
                fputs("Failed to create synthetic mouse button 8 event.\n", stderr)
                return Unmanaged.passUnretained(event)
            }

            synthetic.setIntegerValueField(.mouseEventButtonNumber, value: Constants.remappedMouseButtonNumber)
            synthetic.setIntegerValueField(.eventSourceUserData, value: Constants.syntheticRemapTag)
            synthetic.post(tap: .cghidEventTap)

            if verboseEvents {
                print("[remap-f2] posted synthetic mouse button 8 (\(isKeyDown ? "down" : "up")).")
            }
            return nil
        }

        return Unmanaged.passUnretained(event)
    }
}

@MainActor
private final class MenuBarController: NSObject, NSApplicationDelegate {
    private let tap: KeyEventTap
    private var statusItem: NSStatusItem?

    init(verboseEvents: Bool) {
        self.tap = KeyEventTap(mode: .remapF2, verboseEvents: verboseEvents)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        guard tap.start() else {
            NSApp.terminate(nil)
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "F2"

        let menu = NSMenu()
        let restartItem = NSMenuItem(title: "Restart", action: #selector(restartRemap), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        tap.stop()
    }

    @objc private func restartRemap() {
        tap.stop()
        _ = tap.start()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@MainActor
private func runMenuBarApp(verboseEvents: Bool) -> Never {
    let app = NSApplication.shared
    let delegate = MenuBarController(verboseEvents: verboseEvents)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) {
        app.run()
    }
    fatalError("Menu app unexpectedly exited.")
}

private func eventTapCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    _ = proxy
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let tap = Unmanaged<KeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    return tap.handleEvent(type: type, event: event)
}

private func eventTypeName(_ type: CGEventType) -> String {
    switch type {
    case .keyDown:
        return "keyDown"
    case .keyUp:
        return "keyUp"
    case .flagsChanged:
        return "flagsChanged"
    case .otherMouseDown:
        return "otherMouseDown"
    case .otherMouseUp:
        return "otherMouseUp"
    case .tapDisabledByTimeout:
        return "tapDisabledByTimeout"
    case .tapDisabledByUserInput:
        return "tapDisabledByUserInput"
    default:
        return "other(\(type.rawValue))"
    }
}

private func readableFlags(_ flags: CGEventFlags) -> String {
    var names: [String] = []

    if flags.contains(.maskCommand) {
        names.append("command")
    }
    if flags.contains(.maskShift) {
        names.append("shift")
    }
    if flags.contains(.maskControl) {
        names.append("control")
    }
    if flags.contains(.maskAlternate) {
        names.append("option")
    }
    if flags.contains(.maskAlphaShift) {
        names.append("capsLock")
    }
    if flags.contains(.maskSecondaryFn) {
        names.append("fn")
    }

    return names.isEmpty ? "none" : names.joined(separator: "+")
}

private func flagsHex(_ flags: CGEventFlags) -> String {
    String(format: "0x%016llx", flags.rawValue)
}

private let keyNameByCode: [CGKeyCode: String] = [
    0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
    11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3",
    21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]",
    31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return", 37: "L", 38: "J", 39: "'", 40: "K",
    41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space",
    50: "`", 51: "Delete", 53: "Escape", 55: "Command", 56: "Shift", 57: "CapsLock",
    58: "Option", 59: "Control", 60: "Right Shift", 61: "Right Option", 62: "Right Control",
    63: "Function", 64: "F17", 65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 71: "Clear",
    72: "Volume Up", 73: "Volume Down", 74: "Mute", 75: "Keypad /", 76: "Keypad Enter",
    78: "Keypad -", 79: "F18", 80: "F19", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1",
    84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7",
    91: "Keypad 8", 92: "Keypad 9", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
    101: "F9", 103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12",
    113: "F15", 114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 118: "F4",
    119: "End", 120: "F2", 121: "Page Down", 122: "F1", 123: "Left Arrow", 124: "Right Arrow",
    125: "Down Arrow", 126: "Up Arrow", 144: "F2 (media)"
]

@main
struct KeyOverrideCLI {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let options = CLIOptions.parse(arguments: arguments) else {
            Mode.printUsage()
            exit(EXIT_FAILURE)
        }

        if options.mode == .menu {
            runMenuBarApp(verboseEvents: options.verboseEvents)
        }

        let tap = KeyEventTap(mode: options.mode, verboseEvents: options.verboseEvents)
        tap.run()
    }
}
