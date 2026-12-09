import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

let nudge = ProcessInfo.processInfo.environment["OPENSHOOT_NUDGE"] == "1"
let textRoles: Set<String> = ["AXTextField", "AXTextArea"]
let terminalApps: Set<String> = [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "com.mitchellh.ghostty",
    "com.github.wez.wezterm",
    "org.alacritty",
    "net.kovidgoyal.kitty",
]
let modifierFlags: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]

func emit(_ payload: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: payload), let line = String(data: data, encoding: .utf8) else {
        return
    }
    print(line)
    fflush(stdout)
}

func finish(skipped reason: String) -> Never {
    emit(["nudge": "skipped", "reason": reason])
    exit(0)
}

func isButtonDown() -> Bool {
    return CGEventSource.buttonState(.hidSystemState, button: .left)
}

func waitForClick(timeout: TimeInterval) -> CGPoint? {
    let deadline = Date().addingTimeInterval(timeout)
    var released = !isButtonDown()
    while Date() < deadline {
        if !isButtonDown() {
            released = true
        } else if released {
            return CGEvent(source: nil)?.location
        }
        usleep(5000)
    }
    return nil
}

func waitForRelease(timeout: TimeInterval) {
    let deadline = Date().addingTimeInterval(timeout)
    while isButtonDown() && Date() < deadline {
        usleep(10000)
    }
}

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    if result != .success {
        return nil
    }
    return value
}

func focusedElement(_ systemWide: AXUIElement) -> AXUIElement? {
    guard let value = attribute(systemWide, kAXFocusedUIElementAttribute) else {
        return nil
    }
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else {
        return nil
    }
    return (value as! AXUIElement)
}

func elementAt(_ systemWide: AXUIElement, _ point: CGPoint) -> AXUIElement? {
    var element: AXUIElement?
    let result = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &element)
    if result != .success {
        return nil
    }
    return element
}

func isWritableText(_ element: AXUIElement) -> Bool {
    let role = attribute(element, kAXRoleAttribute) as? String ?? ""
    let subrole = attribute(element, kAXSubroleAttribute) as? String ?? ""
    let enabled = attribute(element, kAXEnabledAttribute) as? Bool ?? true
    let isSecure = subrole == kAXSecureTextFieldSubrole
    if !enabled || isSecure || !textRoles.contains(role) {
        return false
    }
    var settable = DarwinBoolean(false)
    let result = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable)
    if result == .success && settable.boolValue {
        return true
    }
    return role == "AXTextArea" && isTerminalApp(element)
}

func isTerminalApp(_ element: AXUIElement) -> Bool {
    var pid: pid_t = 0
    if AXUIElementGetPid(element, &pid) != .success {
        return false
    }
    guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else {
        return false
    }
    return terminalApps.contains(bundle)
}

func stillFocused(_ systemWide: AXUIElement, _ target: AXUIElement) -> Bool {
    let flags = CGEventSource.flagsState(.hidSystemState)
    if !flags.intersection(modifierFlags).isEmpty {
        return false
    }
    guard let current = focusedElement(systemWide) else {
        return false
    }
    return CFEqual(current, target)
}

func post(keyCode: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) {
    let source = CGEventSource(stateID: .hidSystemState)
    for isDown in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else {
            continue
        }
        event.flags = flags
        if let text = text {
            let units = Array(text.utf16)
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
        }
        event.post(tap: .cgSessionEventTap)
        usleep(15000)
    }
}

if nudge {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    if !AXIsProcessTrustedWithOptions(options) {
        emit(["error": "Nudge needs Accessibility permission. Allow OpenShoot in System Settings > Privacy & Security > Accessibility, then try again."])
        exit(1)
    }
}

emit(["ready": true])

guard let point = waitForClick(timeout: 12) else {
    exit(0)
}

emit(["shot": true, "x": Double(point.x), "y": Double(point.y)])

if !nudge {
    exit(0)
}

waitForRelease(timeout: 2)
usleep(250000)

let systemWide = AXUIElementCreateSystemWide()
guard let target = focusedElement(systemWide), let clicked = elementAt(systemWide, point) else {
    finish(skipped: "Nothing focused could be checked.")
}
if !CFEqual(target, clicked) {
    finish(skipped: "The clicked spot did not take focus.")
}
if !isWritableText(target) {
    finish(skipped: "Not a text field or terminal.")
}
if !stillFocused(systemWide, target) {
    finish(skipped: "Focus changed before sending.")
}
post(keyCode: 0x08, flags: .maskControl)
usleep(80000)
for character in "FASTER" {
    if !stillFocused(systemWide, target) {
        finish(skipped: "Focus changed while typing.")
    }
    post(keyCode: 0, text: String(character))
}
if !stillFocused(systemWide, target) {
    finish(skipped: "Focus changed before Return.")
}
post(keyCode: 0x24)
emit(["nudge": "sent"])
exit(0)
