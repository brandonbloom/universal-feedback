import CoreGraphics
import Foundation
let src = CGEventSource(stateID: .hidSystemState)
func post(_ e: CGEvent?, _ f: CGEventFlags) { e?.flags = f; e?.post(tap: .cghidEventTap); usleep(60000) }
func key(_ c: CGKeyCode, _ f: CGEventFlags = []) { post(CGEvent(keyboardEventSource: src, virtualKey: c, keyDown: true), f); post(CGEvent(keyboardEventSource: src, virtualKey: c, keyDown: false), f) }
func mouse(_ t: CGEventType, _ x: Double, _ y: Double, _ b: CGMouseButton = .left, _ f: CGEventFlags = []) { post(CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: b), f) }
func shot(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "out/\(n).png"]; try? p.run(); p.waitUntilExit() }
let a = CommandLine.arguments, n = a.dropFirst(2).compactMap(Double.init)
switch a[1] {
case "hotkey": key(3, [.maskCommand, .maskAlternate, .maskShift])
case "esc": key(53)
case "send": key(36, .maskCommand)
case "key": key(CGKeyCode(n[0]), .maskCommand)
case "type": for u in a[2].utf16 { var c = u; for d in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: d); e?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c); post(e, []) } }
case "click": mouse(.mouseMoved, n[0], n[1]); mouse(.leftMouseDown, n[0], n[1]); mouse(.leftMouseUp, n[0], n[1])
case "right": mouse(.mouseMoved, n[0], n[1]); mouse(.rightMouseDown, n[0], n[1], .right); mouse(.rightMouseUp, n[0], n[1], .right)
case "move": mouse(.mouseMoved, n[0], n[1])
case "optclick":
    let o = CGEvent(keyboardEventSource: src, virtualKey: 58, keyDown: true); o?.type = .flagsChanged; post(o, .maskAlternate); usleep(400000)
    mouse(.mouseMoved, n[0], n[1], .left, .maskAlternate); shot("option")
    mouse(.leftMouseDown, n[0], n[1], .left, .maskAlternate); mouse(.leftMouseUp, n[0], n[1], .left, .maskAlternate)
    let r = CGEvent(keyboardEventSource: src, virtualKey: 58, keyDown: false); r?.type = .flagsChanged; post(r, [])
case "drag":
    mouse(.mouseMoved, n[0], n[1]); mouse(.leftMouseDown, n[0], n[1])
    for i in 1...8 { mouse(.leftMouseDragged, n[0] + (n[2]-n[0]) * Double(i)/8, n[1] + (n[3]-n[1]) * Double(i)/8) }
    shot("drag"); mouse(.leftMouseUp, n[2], n[3])
default: fatalError()
}
