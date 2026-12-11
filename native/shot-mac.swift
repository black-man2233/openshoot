import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Darwin
import Dispatch
import Foundation

let modifierFlags: CGEventFlags = [
    .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskAlphaShift, .maskSecondaryFn,
]
let terminalApps: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.mitchellh.ghostty",
    "com.github.wez.wezterm",
    "org.alacritty",
    "net.kovidgoyal.kitty",
]

func emit(_ payload: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
        return
    }
    print(String(decoding: data, as: UTF8.self))
    if fflush(stdout) != 0 || ferror(stdout) != 0 {
        _exit(0)
    }
}

func skip(_ reason: String) {
    emit(["nudge": "skipped", "reason": reason])
}

func loadLines(_ raw: String?) -> [String] {
    guard let raw = raw, raw.utf8.count <= 8192,
          let values = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [Any],
          values.count <= 64 else {
        return []
    }
    var lines = Set<String>()
    for value in values {
        guard let line = value as? String, line.utf8.count <= 64 else {
            continue
        }
        let words = line.utf8.split(separator: 32, omittingEmptySubsequences: false)
        if !words.isEmpty && words.allSatisfy({ word in
            !word.isEmpty && word.allSatisfy { (97...122).contains($0) }
        }) {
            lines.insert(line)
        }
    }
    return Array(lines)
}

func focusedElement(_ systemWide: AXUIElement) -> AXUIElement? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &value) == .success,
          let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
        return nil
    }
    return (value as! AXUIElement)
}

func isWritableText(_ element: AXUIElement, pid: pid_t) -> Bool {
    var role: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
          let textRole = role as? String, textRole == "AXTextField" || textRole == "AXTextArea" else {
        return false
    }
    var subrole: CFTypeRef?
    let subroleResult = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
    switch subroleResult {
    case .success:
        guard let name = subrole as? String, name != kAXSecureTextFieldSubrole else {
            return false
        }
    case .noValue, .attributeUnsupported:
        break
    default:
        return false
    }
    var enabled: CFTypeRef?
    let enabledResult = AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled)
    switch enabledResult {
    case .success:
        guard (enabled as? Bool) == true else {
            return false
        }
    case .noValue, .attributeUnsupported:
        break
    default:
        return false
    }
    var settable = DarwinBoolean(false)
    let result = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
    if result == .success && settable.boolValue {
        return true
    }
    guard result == .success || result == .attributeUnsupported,
          textRole == "AXTextArea",
          let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else {
        return false
    }
    return terminalApps.contains(bundle)
}

func verifiedTarget(_ systemWide: AXUIElement, at point: CGPoint, matching expected: AXUIElement? = nil)
    -> (element: AXUIElement, pid: pid_t)? {
    guard let target = focusedElement(systemWide) else {
        return nil
    }
    if let expected = expected, !CFEqual(expected, target) {
        return nil
    }
    var pid: pid_t = 0
    var hit: AXUIElement?
    guard AXUIElementGetPid(target, &pid) == .success, pid > 0,
          isWritableText(target, pid: pid),
          AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
          let hit = hit, CFEqual(target, hit),
          let current = focusedElement(systemWide), CFEqual(target, current) else {
        return nil
    }
    return (target, pid)
}

func keyPair(_ code: CGKeyCode, character: UInt16? = nil) -> [CGEvent]? {
    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
        return nil
    }
    let keys = [down, up]
    for key in keys {
        key.flags = []
        if var unit = character {
            key.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        }
    }
    return keys
}

final class Session {
    var tap: CFMachPort?
    private let nudge: Bool
    private let lines: [String]
    private let systemWide: AXUIElement?
    private let worker = DispatchQueue(label: "openshoot.nudge", qos: .userInitiated)
    private var position: CGPoint?
    private var leftDown = CGEventSource.buttonState(.hidSystemState, button: .left)
    private var click: (point: CGPoint, token: Int, modified: Bool)?
    private var token = 0
    private var checking = false
    private var lastLine: String?

    init(environment: [String: String]) {
        let enabled = environment["OPENSHOOT_NUDGE"] == "1"
        let configuredLines = enabled ? loadLines(environment["OPENSHOOT_LINES"]) : []
        nudge = enabled
        lines = configuredLines
        if !configuredLines.isEmpty {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if AXIsProcessTrustedWithOptions(options) {
                let root = AXUIElementCreateSystemWide()
                if AXUIElementSetMessagingTimeout(root, 0.05) == .success {
                    systemWide = root
                    return
                }
            }
        }
        systemWide = nil
    }

    func move(to point: CGPoint) {
        if position != point {
            position = point
            emit(["move": true, "x": Double(point.x), "y": Double(point.y)])
        }
    }

    func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            token += 1
            if click != nil {
                skip("Mouse tracking was interrupted.")
                click = nil
            }
            leftDown = CGEventSource.buttonState(.hidSystemState, button: .left)
            if let tap = tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        let point = event.location
        move(to: point)
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else {
            return
        }
        switch type {
        case .leftMouseDown:
            guard !leftDown else {
                return
            }
            leftDown = true
            token += 1
            emit(["shot": true, "x": Double(point.x), "y": Double(point.y)])
            if nudge {
                click = (point, token, !event.flags.intersection(modifierFlags).isEmpty)
            }
        case .leftMouseUp:
            leftDown = false
            guard let released = click else {
                return
            }
            click = nil
            if released.modified || !event.flags.intersection(modifierFlags).isEmpty {
                skip("A modifier was held during the click.")
            } else if abs(released.point.x - point.x) > 4 || abs(released.point.y - point.y) > 4 {
                skip("The pointer was dragged.")
            } else {
                scheduleNudge(at: released.point, token: released.token)
            }
        case .rightMouseDown, .otherMouseDown:
            token += 1
        default:
            break
        }
    }

    private func canSend(_ clickToken: Int, to pid: pid_t? = nil) -> Bool {
        requireParent()
        if let pid = pid, NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            return false
        }
        guard token == clickToken, !leftDown,
              !CGEventSource.buttonState(.hidSystemState, button: .left),
              !IsSecureEventInputEnabled() else {
            return false
        }
        return CGEventSource.flagsState(.combinedSessionState).intersection(modifierFlags).isEmpty
    }

    private func scheduleNudge(at point: CGPoint, token clickToken: Int) {
        guard !lines.isEmpty else {
            skip("No valid OPENSHOOT_LINES were configured.")
            return
        }
        guard let systemWide = systemWide else {
            skip("Accessibility is unavailable. Check OpenShoot's Accessibility permission.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60)) {
            guard self.canSend(clickToken), !self.checking else {
                skip("Input changed or an earlier nudge is still being checked.")
                return
            }
            self.checking = true
            self.worker.async {
                guard let target = verifiedTarget(systemWide, at: point) else {
                    self.finishNudge(skipped: "The click did not focus a writable, nonsecure text field or known terminal pane.")
                    return
                }
                let textPosted = DispatchQueue.main.sync {
                    return self.sendLine(to: target.pid, token: clickToken)
                }
                guard textPosted else {
                    self.finishNudge(skipped: "Input changed or text events could not be created.")
                    return
                }
                self.worker.asyncAfter(deadline: .now() + .milliseconds(30)) {
                    let current = verifiedTarget(systemWide, at: point, matching: target.element)
                    DispatchQueue.main.async {
                        self.checking = false
                        guard current?.pid == target.pid, let keys = keyPair(0x24), self.canSend(clickToken, to: target.pid) else {
                            skip("Text was posted, but Return was withheld because the target or input was no longer safe.")
                            return
                        }
                        for key in keys {
                            key.postToPid(target.pid)
                        }
                        emit(["nudge": "sent"])
                    }
                }
            }
        }
    }

    private func sendLine(to pid: pid_t, token clickToken: Int) -> Bool {
        let choices = lines.count > 1 ? lines.filter { $0 != lastLine } : lines
        guard let line = choices.randomElement() else {
            return false
        }
        var keys: [CGEvent] = []
        for byte in line.utf8 {
            guard let pair = keyPair(0, character: UInt16(byte)) else {
                return false
            }
            keys.append(contentsOf: pair)
        }
        guard canSend(clickToken, to: pid) else {
            return false
        }
        for key in keys {
            key.postToPid(pid)
        }
        lastLine = line
        return true
    }

    private func finishNudge(skipped reason: String) {
        DispatchQueue.main.async {
            self.checking = false
            skip(reason)
        }
    }
}

let environment = ProcessInfo.processInfo.environment
let immediateParent = getppid()
let expectedParent = environment["OPENSHOOT_PARENT_PID"].map { pid_t($0) ?? 0 } ?? immediateParent

func requireParent() {
    guard getppid() == immediateParent, immediateParent > 1, expectedParent > 1,
          expectedParent != getpid(), kill(expectedParent, 0) == 0 || errno == EPERM else {
        _exit(0)
    }
}

requireParent()
let parentWatches = Set([immediateParent, expectedParent]).map { pid in
    let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
    watch.setEventHandler { _exit(0) }
    watch.resume()
    return watch
}
requireParent()

if #available(macOS 10.15, *), !CGPreflightListenEventAccess() {
    _ = CGRequestListenEventAccess()
}
let session = Session(environment: environment)
let mouseEvents: [CGEventType] = [
    .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown,
]
let mask = mouseEvents.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                  eventsOfInterest: mask, callback: { _, type, event, _ in
    session.handle(type, event)
    return Unmanaged.passUnretained(event)
}, userInfo: nil), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0),
      let initialPosition = CGEvent(source: nil)?.location else {
    emit(["error": "Could not monitor the mouse. Check System Settings > Privacy & Security > Input Monitoring."])
    exit(1)
}
session.tap = tap
CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
emit(["ready": true])
session.move(to: initialPosition)
CFRunLoopRun()
