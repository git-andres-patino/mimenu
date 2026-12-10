#!/bin/bash
# End-to-end UI tests: drives the REAL running MiMenu through Accessibility (System Events).
# Needs the host terminal to have Accessibility. Prints PASS/FAIL/SKIP per check, exit 1 if any FAIL.
#
# The app is launched straight from this shell (MIMENU_OPEN=1 uses `open` instead) so it inherits the terminal's
# Accessibility permission: the ad-hoc signature changes on every rebuild, which invalidates the app's own grant.
# Leaves the machine as found: toggles, brightness, clipboard text + history file, windows, keyboard cleaning off.
cd "$(dirname "$0")"
export LC_ALL=en_US.UTF-8   # pbcopy/pbpaste read the locale: without it non-ASCII text turns into MacRoman mojibake
APP="$PWD/MiMenu.app"
T=$(mktemp -d); chmod 700 "$T"
HIST="$HOME/Library/Application Support/MiMenu/clipboard.json"
IMGDIR="$HOME/Library/Application Support/MiMenu/images"
NAMES=("Monitoreo" "Gestor de ventanas" "Alt-Tab" "Historial portapapeles" "Limpiar teclado" "No dormir")
FAILS=0; ORIG=(); FINDER_WINS=(); OPTION_DOWN=0; HAD_CLIP=0; HAD_HIST=0; DONE=0; MOUSE0=""; PASTE_PID=""

pass() { echo "PASS $1"; }
fail() { echo "FAIL $1 - $2"; FAILS=$((FAILS + 1)); }
skip() { echo "SKIP $1 - $2"; }
ok()   { if [ "$1" = 0 ]; then pass "$2"; else fail "$2" "$3"; fi; }   # ok <exit status> name msg

# ---------- AppleScript prelude: panel + control lookup by AXIdentifier ----------
PRE='
on panelWin()
  tell application "System Events" to tell process "MiMenu"
    repeat with w in windows
      try
        if subrole of w is "AXSystemDialog" then return w
      end try
    end repeat
  end tell
  return missing value
end panelWin
on openPanel()
  repeat 8 times
    if my panelWin() is not missing value then return
    tell application "System Events" to tell process "MiMenu" to click menu bar item 1 of menu bar 2
    delay 0.8
  end repeat
  error "panel did not open"
end openPanel
on ctl(ident)
  my openPanel()
  tell application "System Events" to tell process "MiMenu"
    repeat with e in (UI elements of group 1 of my panelWin())
      try
        if (value of attribute "AXIdentifier" of e) is ident then return e
      end try
      try
        if (description of e) is ident then return e
      end try
    end repeat
  end tell
  error "no control " & ident
end ctl
on tog(ident, want)
  set e to my ctl(ident)
  tell application "System Events"
    if (value of e) is not want then click e
    delay 0.7
  end tell
  set e to my ctl(ident)
  tell application "System Events" to return value of e
end tog
on joined(l)
  set AppleScript'"'"'s text item delimiters to "|"
  set s to l as text
  set AppleScript'"'"'s text item delimiters to ""
  return s
end joined
on panelTexts()
  my openPanel()
  tell application "System Events" to tell process "MiMenu" to return my joined(value of (every static text of group 1 of my panelWin()))
end panelTexts
-- static texts of every window that is not the menu panel, "|"-joined
on otherTexts()
  set out to {}
  tell application "System Events" to tell process "MiMenu"
    repeat with i from 1 to count of windows
      try
        if subrole of window i is not "AXSystemDialog" then
          set c to entire contents of window i
          repeat with e in c
            try
              set v to (get value of e)
              if v is not missing value then set end of out to (v as text)
            end try
          end repeat
        end if
      end try
    end repeat
  end tell
  return my joined(out)
end otherTexts
-- first element of window w with this AXIdentifier (missing value if none)
on elIn(w, ident)
  tell application "System Events" to tell process "MiMenu"
    set c to entire contents of w
    repeat with e in c
      try
        if (value of attribute "AXIdentifier" of e) is ident then return e
      end try
    end repeat
  end tell
  return missing value
end elIn
on editorWin()
  tell application "System Events" to tell process "MiMenu" to return window "Editar imagen"
end editorWin
on histWin()
  tell application "System Events" to tell process "MiMenu" to return window "Portapapeles"
end histWin
on pressEd(ident)
  set e to my elIn(my editorWin(), ident)
  if e is missing value then error "no editor control " & ident
  tell application "System Events" to perform action "AXPress" of e
end pressEd
on panelHas(ident)
  my openPanel()
  return (my elIn(my panelWin(), ident)) is not missing value
end panelHas
on pressPanel(ident)
  my openPanel()
  set e to my elIn(my panelWin(), ident)
  if e is missing value then error "no panel control " & ident
  tell application "System Events" to perform action "AXPress" of e
end pressPanel
-- "cx cy height" of the first button of window w whose value is Imagen (an image row), "" if none
on imageRow(w)
  tell application "System Events" to tell process "MiMenu"
    set c to entire contents of w
    repeat with e in c
      try
        if role of e is "AXButton" and (value of e) is "Imagen" then
          set {x, y} to position of e
          set {sw, sh} to size of e
          if sh > 20 then return "" & (x + sw div 2) & " " & (y + sh div 2) & " " & sh
        end if
      end try
    end repeat
  end tell
  return ""
end imageRow
on valueRow(w, v)
  tell application "System Events" to tell process "MiMenu"
    set c to entire contents of w
    repeat with e in c
      try
        if role of e is "AXButton" and (value of e) is v then
          set {x, y} to position of e
          set {sw, sh} to size of e
          return "" & (x + sw div 2) & " " & (y + sh div 2) & " " & sh
        end if
      end try
    end repeat
  end tell
  return ""
end valueRow
on panelValueRow(v)
  my openPanel()
  return my valueRow(my panelWin(), v)
end panelValueRow
on panelImageRow()
  my openPanel()
  return my imageRow(my panelWin())
end panelImageRow
on canvasRect()
  set e to my elIn(my editorWin(), "Lienzo")
  tell application "System Events"
    set {x, y} to position of e
    set {sw, sh} to size of e
    return "" & x & " " & y & " " & sw & " " & sh
  end tell
end canvasRect
-- first text field (the search box) of the Portapapeles window
on histField()
  tell application "System Events" to tell process "MiMenu"
    set c to entire contents of window "Portapapeles"
    repeat with e in c
      try
        if role of e is "AXTextField" then return e
      end try
    end repeat
  end tell
  return missing value
end histField
-- AXPress the first row button of the Portapapeles window whose value is txt ("none" if there is none)
on pressHistRow(txt)
  tell application "System Events" to tell process "MiMenu"
    set c to entire contents of window "Portapapeles"
    repeat with e in c
      try
        if role of e is "AXButton" and (value of e) is txt then
          perform action "AXPress" of e
          return "pressed"
        end if
      end try
    end repeat
  end tell
  return "none"
end pressHistRow
on allWinCount()
  tell application "System Events" to tell process "MiMenu" to return count of windows
end allWinCount
on otherWinCount()
  tell application "System Events" to tell process "MiMenu"
    set n to 0
    repeat with i from 1 to count of windows
      try
        if subrole of window i is not "AXSystemDialog" then set n to n + 1
      end try
    end repeat
    return n
  end tell
end otherWinCount
'
ax() { local r i; for i in 1 2 3; do r=$(osascript -e "$PRE" -e "$1" 2>&1) && { printf '%s' "$r"; return 0; }; sleep 0.7; done; printf '%s' "$r"; return 1; }
tog() { ax "tog(\"$1\", $2)"; }                        # tog <label> <0|1> -> final value
val() { ax "tell application \"System Events\" to return value of my ctl(\"$1\")"; }
wait_for() { local n=$(($2 * 2)); while [ "$n" -gt 0 ]; do eval "$1" >/dev/null 2>&1 && return 0; sleep 0.5; n=$((n - 1)); done; return 1; }  # wait_for <cmd> <secs>
pressed() { ax "tell application \"System Events\" to click my ctl(\"$1\")" >/dev/null; }
has_text() { ax 'otherTexts()' | grep -qF "$1"; }
# Closes any non-panel MiMenu window (Escape-free: close button only)
close_others() { osascript -e 'tell application "System Events" to tell process "MiMenu"
  repeat with i from (count of windows) to 1 by -1
    try
      if subrole of window i is "AXStandardWindow" or subrole of window i is "AXFloatingWindow" or subrole of window i is "AXDialog" then click (first button of window i whose subrole is "AXCloseButton")
    end try
  end repeat
end tell' >/dev/null 2>&1; }
close_finder_wins() { local n; for n in "${FINDER_WINS[@]}"; do osascript -e "tell application \"System Events\" to tell process \"Finder\" to click (first button of window \"$n\" whose subrole is \"AXCloseButton\")" >/dev/null 2>&1; done; FINDER_WINS=(); }
bright() { ax 'tell application "System Events" to return get value of my ctl("Brillo monitor externo")' | tr , .; }
nudge() { ax "repeat $2 times
  tell application \"System Events\" to perform action \"$1\" of my ctl(\"Brillo monitor externo\")
  delay 0.3
end repeat" >/dev/null; }
restore_bright() { local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do awk -v v="$(bright)" -v o="$ORIG_BRIGHT" 'BEGIN { exit !(v >= o - 0.01) }' && return; nudge AXIncrement 1; done; }
running() { pgrep -x MiMenu >/dev/null; }
launch() { if [ -n "$MIMENU_OPEN" ]; then open "$APP"; else (nohup "$APP/Contents/MacOS/MiMenu" >/dev/null 2>&1 &); fi; wait_for running 10; sleep 3; }

# Deletes the image files the tests added (everything not listed in $T/imgs.before); removes the folder if it did not exist.
restore_images() {
    local f
    for f in "$IMGDIR"/*.png; do [ -e "$f" ] && ! grep -qxF "$(basename "$f")" "$T/imgs.before" && rm -f "$f"; done
    [ "$HAD_IMGDIR" = 1 ] || rmdir "$IMGDIR" 2>/dev/null
}

# ---------- cleanup: always runs, never leaves keyboard cleaning / option key / test windows behind ----------
cleanup() {
    [ "$DONE" = 1 ] && return; DONE=1; set +e
    trap - EXIT INT TERM
    kill "$WATCHDOG" 2>/dev/null
    if running; then
        [ "$(val 'Limpiar teclado' 2>/dev/null)" = 1 ] && pressed 'Limpiar teclado' 2>/dev/null   # mouse-click it off first
    fi
    [ "$OPTION_DOWN" = 1 ] && osascript -e 'tell application "System Events" to key up option' 2>/dev/null
    [ -n "$PASTE_PID" ] && pkill -x uitest-paste 2>/dev/null
    close_finder_wins
    close_others
    if running; then
        for i in 0 1 2 3 4 5; do [ -n "${ORIG[$i]}" ] && [ "$(val "${NAMES[$i]}" 2>/dev/null)" != "${ORIG[$i]}" ] && tog "${NAMES[$i]}" "${ORIG[$i]}" >/dev/null 2>&1; done
        [ -n "$ORIG_BRIGHT" ] && restore_bright >/dev/null 2>&1
        osascript -e 'tell application "System Events" to tell process "MiMenu" to if (count of windows) > 0 then key code 53' 2>/dev/null
    fi
    if [ "$HAD_IMG" = 1 ]; then "$H" setclip "$T/clip.png" >/dev/null; elif [ "$HAD_CLIP" = 1 ] && [ "$CLIP_DONE" != 1 ]; then pbcopy < "$T/clip.txt"; fi
    if [ "$HAD_HIST" = 1 ] && ! cmp -s "$T/hist.json" "$HIST"; then   # history file picked up the test strings: restore it with the app stopped
        pkill -x MiMenu; sleep 1; cp "$T/hist.json" "$HIST"; launch
    fi
    restore_images
    [ -n "$MOUSE0" ] && "$H" warp $MOUSE0
    rm -rf "$T"
}
trap cleanup EXIT INT TERM

# ---------- 0. fresh launch ----------
pbpaste > "$T/clip.txt" 2>/dev/null && HAD_CLIP=1
[ -f "$HIST" ] && cp "$HIST" "$T/hist.json" && HAD_HIST=1
HAD_IMGDIR=0; : > "$T/imgs.before"
[ -d "$IMGDIR" ] && HAD_IMGDIR=1 && ls "$IMGDIR" > "$T/imgs.before"
cat > "$T/h.swift" <<'SWIFT'
import AppKit
import CoreGraphics
let a = CommandLine.arguments
let primaryH = NSScreen.screens[0].frame.height
func axRect(_ s: NSScreen) -> String {
    let v = s.visibleFrame
    return "\(Int(v.minX)) \(Int(primaryH - v.maxY)) \(Int(v.width)) \(Int(v.height))"
}
func bitmap(_ path: String) -> NSBitmapImageRep? { NSImage(contentsOfFile: path).flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }.map { NSBitmapImageRep(cgImage: $0) } }
func external() -> CGDirectDisplayID? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
    CGGetOnlineDisplayList(16, &ids, &n)
    return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) == 0 }
}
switch a.count > 1 ? a[1] : "" {
case "vis": // vis X Y -> visible frame (AX coords) of the screen holding that window position, same lookup as the app
    let p = CGPoint(x: Double(a[2])! + 1, y: primaryH - Double(a[3])! - 1)
    print(axRect(NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main!))
case "ext": if let d = external() { print(d) }
case "gamma": // gamma ID -> max of the red/green/blue transfer formula
    var rm: Float = 0, gm: Float = 0, bm: Float = 0, u1: Float = 0, u2: Float = 0, u3: Float = 0, u4: Float = 0, u5: Float = 0, u6: Float = 0
    CGGetDisplayTransferByFormula(CGDirectDisplayID(a[2])!, &u1, &rm, &u2, &u3, &gm, &u4, &u5, &bm, &u6)
    print(rm, gm, bm)
case "kbd": // posts F19 and prints how many key-downs reach the end of the session tap chain (NOTAP if it can't listen)
    var seen = 0
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                      eventsOfInterest: mask, callback: { _, _, ev, ctx in
        if ev.getIntegerValueField(.eventSourceUserData) == 0x7E57 { ctx!.assumingMemoryBound(to: Int.self).pointee += 1 }
        return Unmanaged.passUnretained(ev)
    }, userInfo: &seen) else { print("NOTAP"); exit(0) }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 80, keyDown: down)!
        e.setIntegerValueField(.eventSourceUserData, value: 0x7E57)
        e.post(tap: .cghidEventTap)
    }
    CFRunLoopRunInMode(.defaultMode, 1, false)
    print(seen)
case "png": // png PATH W H R G B -> solid-colour PNG
    let w = Int(a[3])!, h = Int(a[4])!
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(deviceRed: Double(a[5])! / 255, green: Double(a[6])! / 255, blue: Double(a[7])! / 255, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
case "setclip": // setclip PATH: PNG file -> clipboard image
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(try! Data(contentsOf: URL(fileURLWithPath: a[2])), forType: .png)
case "getclip": // getclip PATH: clipboard image -> PNG file, prints WxH (NONE if there is no image)
    let pb = NSPasteboard.general
    let d = pb.data(forType: .png) ?? pb.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    if let d, let r = NSBitmapImageRep(data: d) { try! d.write(to: URL(fileURLWithPath: a[2])); print("\(r.pixelsWide)x\(r.pixelsHigh)") } else { print("NONE") }
case "diff": // diff A B [X0 Y0 X1 Y1]: number of visibly different pixels, optionally inside a region (-1 if the sizes differ)
    guard let p = bitmap(a[2]), let q = bitmap(a[3]), p.pixelsWide == q.pixelsWide, p.pixelsHigh == q.pixelsHigh else { print(-1); exit(0) }
    let r = a.count > 7 ? (Int(a[4])!, Int(a[5])!, Int(a[6])!, Int(a[7])!) : (0, 0, p.pixelsWide, p.pixelsHigh)
    var n = 0
    for y in r.1..<r.3 { for x in r.0..<r.2 {
        let c = p.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!, d = q.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
        if abs(c.redComponent - d.redComponent) + abs(c.greenComponent - d.greenComponent) + abs(c.blueComponent - d.blueComponent) > 0.1 { n += 1 }
    } }
    print(n)
case "px": // px PATH X Y -> "r g b" (0-255), y from the top
    guard let p = bitmap(a[2]), let c = p.colorAt(x: Int(a[3])!, y: Int(a[4])!)?.usingColorSpace(.deviceRGB) else { print("none"); exit(0) }
    print(Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
case "drag": // drag X1 Y1 X2 Y2 (screen points, top-left origin): real mouse down/drag/up; the cursor goes back afterwards
    let home = CGEvent(source: nil)!.location
    let p0 = CGPoint(x: Double(a[2])!, y: Double(a[3])!), p1 = CGPoint(x: Double(a[4])!, y: Double(a[5])!)
    func post(_ t: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(20000) }
    post(.mouseMoved, p0); post(.leftMouseDown, p0)
    for i in 1...12 { let t = Double(i) / 12; post(.leftMouseDragged, CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)) }
    post(.leftMouseUp, p1)
    CGWarpMouseCursorPosition(home)
case "pos": let p = CGEvent(source: nil)!.location; print(Int(p.x), Int(p.y))
case "warp": CGWarpMouseCursorPosition(CGPoint(x: Double(a[2])!, y: Double(a[3])!))
case "move": // move X Y: hover there (a few small steps so tracking areas notice the entry)
    let x = Double(a[2])!, y = Double(a[3])!
    for p in [CGPoint(x: x + 6, y: y + 4), CGPoint(x: x + 3, y: y + 2), CGPoint(x: x, y: y)] {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(30000)
    }
default: exit(2)
}
SWIFT
swiftc -O -o "$T/h" "$T/h.swift" 2>"$T/swiftc.log" || { cat "$T/swiftc.log"; echo "FAIL helper.compile"; exit 1; }
H="$T/h"
[ ! -s "$T/clip.txt" ] && [ "$("$H" getclip "$T/clip.png")" != NONE ] && HAD_IMG=1   # the user had an image copied, not text
# The paste target for clipboard.pick_pastes: our own window with a text view, so no user document is ever involved.
cat > "$T/p.swift" <<'SWIFT'
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let main = NSMenu(), edit = NSMenu(title: "Edit")   // ⌘V only pastes through a menu item
let top = NSMenuItem(); top.submenu = edit; main.addItem(top)
edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
app.mainMenu = main
let w = NSWindow(contentRect: NSRect(x: 60, y: 120, width: 360, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
w.title = "uitest-paste"
let tv = NSTextView(frame: w.contentView!.bounds)
tv.autoresizingMask = [.width, .height]
w.contentView!.addSubview(tv)
w.makeKeyAndOrderFront(nil)
w.makeFirstResponder(tv)
app.activate(ignoringOtherApps: true)
app.run()
SWIFT
swiftc -O -o "$T/uitest-paste" "$T/p.swift" 2>"$T/swiftc2.log" || { cat "$T/swiftc2.log"; echo "FAIL helper.compile"; exit 1; }
# a real (ad-hoc signed) bundle: `open` can then bring it to the front, which a bare binary cannot get from a background shell
PASTE_APP="$T/uitest-paste.app"; mkdir -p "$PASTE_APP/Contents/MacOS"; mv "$T/uitest-paste" "$PASTE_APP/Contents/MacOS/"
cat > "$PASTE_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>uitest-paste</string>
<key>CFBundleIdentifier</key><string>local.mimenu.uitest-paste</string>
<key>CFBundleName</key><string>uitest-paste</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --sign - "$PASTE_APP" >/dev/null 2>&1
MOUSE0=$("$H" pos)

pkill -x MiMenu; sleep 1
launch
running || { echo "FAIL launch - MiMenu did not start"; exit 1; }
for i in 0 1 2 3 4 5; do ORIG[$i]=$(val "${NAMES[$i]}"); done
ORIG_BRIGHT=$(ax 'tell application "System Events" to return value of my ctl("Brillo monitor externo")' | tr , .)
echo "# original: toggles=${ORIG[*]} brightness=$ORIG_BRIGHT"

# ---------- 1. panel ----------
TEXTS=$(ax 'panelTexts()')
MISSING=""
for t in CPU Memoria Disco "${NAMES[@]}"; do case "|$TEXTS|" in *"|$t|"*) ;; *) MISSING="$MISSING [$t]" ;; esac; done
IDS=$(ax 'tell application "System Events" to tell process "MiMenu"
  set l to {}
  repeat with e in (UI elements of group 1 of my panelWin())
    try
      if role of e is "AXButton" or role of e is "AXLink" then set end of l to (value of attribute "AXIdentifier" of e)
    end try
  end repeat
  return my joined(l)
end tell')
for t in "Liberar memoria" "Limpiar disco" "Preferencias"; do case "|$IDS|" in *"|$t|"*) ;; *) MISSING="$MISSING [button $t]" ;; esac; done
[ -z "$MISSING" ]; ok $? panel.opens "missing:$MISSING"

# every element inside the panel window bounds, and the panel itself inside some display
for i in 1 2 3; do   # right after opening, SwiftUI may not have laid out every row yet
    BAD=$(ax 'my openPanel()
tell application "System Events" to tell process "MiMenu"
  set w to my panelWin()
  set {wx, wy} to (get position of w)
  set {ww, wh} to (get size of w)
  set bad to {}
  set seen to 0
  set c to entire contents of w
  repeat with e in c
    try
      set {x, y} to (get position of e)
      set {sw, sh} to (get size of e)
      set seen to seen + 1
      if x < wx - 1 or y < wy - 1 or x + sw > wx + ww + 1 or y + sh > wy + wh + 1 then set end of bad to ((role of e) & "@" & x & "," & y & " " & sw & "x" & sh)
    end try
  end repeat
  if seen < 25 then set end of bad to ("only " & seen & " elements measured")
  return (my joined(bad)) & "#" & wx & " " & wy & " " & ww & " " & wh
end tell')
    [[ "$BAD" == *"elements measured"* ]] || break; sleep 1
done
GEO=${BAD#*#}; BAD=${BAD%%#*}
read -r wx wy ww wh <<< "$GEO"
SCREENS_OK=$(osascript -l JavaScript -e "ObjC.import('AppKit');var ok=false,h=\$.NSScreen.screens.objectAtIndex(0).frame.size.height;for(var i=0;i<\$.NSScreen.screens.count;i++){var f=\$.NSScreen.screens.objectAtIndex(i).frame;var y=h-f.origin.y-f.size.height;if($wx>=f.origin.x-1&&$wy>=y-1&&$wx+$ww<=f.origin.x+f.size.width+1&&$wy+$wh<=y+f.size.height+1)ok=true}ok")
[ -z "$BAD" ] && [ "$SCREENS_OK" = true ]; ok $? panel.layout "outside window: $BAD; panel on a display: $SCREENS_OK ($GEO)"

# ---------- 2. monitoring ----------
RING='^[0-9]+%$'
rings() { ax 'panelTexts()' | cut -d'|' -f1-3 | tr '|' '\n'; }
rings_all() { local r; r=$(rings); [ "$(echo "$r" | grep -Ec "$1")" = 3 ]; }
tog Monitoreo 1 >/dev/null
wait_for "rings_all '$RING'" 8; ok $? monitoring.live "rings: $(rings | tr '\n' ' ')"
tog Monitoreo 0 >/dev/null
wait_for "rings_all '^–$'" 8; ok $? monitoring.off "rings: $(rings | tr '\n' ' ')"
tog Monitoreo 1 >/dev/null
wait_for "rings_all '$RING'" 8; ok $? monitoring.on_again "rings: $(rings | tr '\n' ' ')"
tog Monitoreo "${ORIG[0]}" >/dev/null

# ---------- 3. no dormir ----------
asserted() { pmset -g assertions | grep -qF "MiMenu: No dormir"; }
tog 'No dormir' 1 >/dev/null; wait_for asserted 5; ok $? nosleep.on "no assertion in pmset"
tog 'No dormir' 0 >/dev/null; wait_for '! asserted' 5; ok $? nosleep.off "assertion still present"
tog 'No dormir' "${ORIG[5]}" >/dev/null

# ---------- 4. limpiar teclado (watchdog kills the app, and with it the key tap, if this script dies) ----------
( sleep 60; pkill -x MiMenu ) & WATCHDOG=$!
BEFORE=$("$H" kbd)
if [ "$BEFORE" = NOTAP ]; then
    skip keyboard.swallow "the test helper cannot create an event tap (Accessibility missing for the terminal)"
else
    [ "$BEFORE" = 1 ]; ok $? keyboard.control "probe key not seen with cleaner off (saw $BEFORE)"
    V=$(tog 'Limpiar teclado' 1)
    if [ "$V" != 1 ]; then
        skip keyboard.swallow "switch reverted to off: MiMenu has no Accessibility permission (it asks for it when you turn this on)"
    else
        DURING=$("$H" kbd)
        pressed 'Limpiar teclado'                                  # mouse click, never the keyboard
        wait_for '[ "$(val "Limpiar teclado")" = 0 ]' 5; ok $? keyboard.off_by_click "switch still on"
        AFTER=$("$H" kbd)
        [ "$DURING" = 0 ]; ok $? keyboard.swallow "probe key reached apps while cleaner on (saw $DURING)"
        [ "$AFTER" = 1 ]; ok $? keyboard.typing_restored "probe key not seen after turning off (saw $AFTER)"
    fi
fi
[ "$(val 'Limpiar teclado')" = 1 ] && pressed 'Limpiar teclado'
kill "$WATCHDOG" 2>/dev/null; WATCHDOG=""
tog 'Limpiar teclado' "${ORIG[4]}" >/dev/null

# ---------- 5. portapapeles ----------
UNIQ="uitest-clip-$$-$RANDOM"
printf '%s' "$UNIQ" | pbcopy
sleep 1.5
tog 'Historial portapapeles' 1 >/dev/null
wait_for "ax 'tell application \"System Events\" to tell process \"MiMenu\" to return my joined(value of (every button of group 1 of my panelWin()))' | grep -qF '$UNIQ'" 8
ok $? clipboard.recent_in_panel "string not listed under Portapapeles reciente"
osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'
wait_for "ax 'tell application \"System Events\" to tell process \"MiMenu\" to return name of every window' | grep -qF Portapapeles" 6
ok $? clipboard.window_opens "no window titled Portapapeles"
has_text "$UNIQ"; ok $? clipboard.window_lists "string not listed in the Portapapeles window"
close_others
wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4; ok $? clipboard.window_closes "Portapapeles window still open"
pbcopy < "$T/clip.txt"; CLIP_DONE=1

# ---------- 5b. imágenes en el historial + editor de anotaciones ----------
CLIP_DONE=0
R=$((150 + RANDOM % 80)); G=$((150 + RANDOM % 80)); B=$((150 + RANDOM % 80))   # unique colour: a repeated hash would dedupe against old runs
"$H" png "$T/a.png" 240 160 $R $G $B
SHA_A=$(shasum -a 256 "$T/a.png" | cut -d' ' -f1)
top_images() { grep -o '"image":"[0-9a-f]*' "$HIST" | sed 's/"image":"//' | head -n "$1" | tr '\n' ' '; }   # first N image names in the history file
panel_has() { [ "$(ax "panelHas(\"$1\")")" = true ]; }
image_row() { ax "panelImageRow()"; }
hover_row() { # cursor off the panel and back onto the first image row, so the row sees a real hover
    local c; c=$(image_row); [[ "$c" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || return 1
    "$H" move 300 300 >/dev/null; sleep 0.4
    read -r x y _ <<< "$c"; "$H" move "$x" "$y" >/dev/null; sleep 0.8
}
edwin_exists() { ax 'tell application "System Events" to tell process "MiMenu" to return (name of every window) as text' | grep -qF "Editar imagen"; }
edp() { ax "pressEd(\"$1\")" >/dev/null; }
open_editor() {
    hover_row && wait_for 'panel_has "Editar imagen"' 4 && ax 'pressPanel("Editar imagen")' >/dev/null && wait_for edwin_exists 6 || return 1
    ax "tell application \"System Events\" to tell process \"MiMenu\"
  set {ew, eh} to size of window \"Editar imagen\"
  set position of window \"Editar imagen\" to {$wx - ew - 20, $wy + 40}
end tell" >/dev/null   # park it left of the menu panel so nothing covers the canvas
    ax 'tell application "System Events" to set frontmost of process "MiMenu" to true' >/dev/null; sleep 0.5
    read -r cx cy cw ch <<< "$(ax 'canvasRect()')"
}
clip_differs() { "$H" getclip "$T/out.png" >/dev/null; [ "$("$H" diff "$T/a.png" "$T/out.png")" -gt "$1" ]; }

# save as file: hovering a text row shows txt/md; each writes the whole text to /tmp/mimenu and copies the path
FTEXT="uitest-file-$$-$RANDOM"
printf '%s\nsegunda línea ñ\n' "$FTEXT" | pbcopy
wait_for "[ -n \"\$(ax 'panelValueRow(\"$FTEXT\nsegunda línea ñ\n\")')\" ]" 8
hover_text() {
    local c; c=$(ax "panelValueRow(\"$FTEXT\nsegunda línea ñ\n\")"); [[ "$c" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || return 1
    "$H" move 300 300 >/dev/null; sleep 0.4
    read -r x y _ <<< "$c"; "$H" move "$x" "$y" >/dev/null; sleep 0.8
}
for ext in md txt; do
    hover_text && wait_for "panel_has 'Guardar como .$ext'" 5 && ax "pressPanel(\"Guardar como .$ext\")" >/dev/null
    wait_for "pbpaste | grep -qE '^/tmp/mimenu/texto-.*\\.$ext\$'" 4
    F=$(pbpaste)
    [[ "$F" == /tmp/mimenu/texto-*.$ext ]] && [ "$(cat "$F")" = "$(printf '%s\nsegunda línea ñ' "$FTEXT")" ]
    ok $? "clipboard.save_as_$ext" "clipboard='$F', file missing or text differs"
    [[ "$F" == /tmp/mimenu/texto-* ]] && rm -f "$F"
done

"$H" setclip "$T/a.png"
wait_for '[ -n "$(image_row)" ]' 8; ok $? image.row_in_panel "no button with value Imagen under Portapapeles reciente"
read -r _ _ RH <<< "$(image_row)"
[ "${RH:-0}" -ge 44 ] && [ "${RH:-0}" -le 60 ]; ok $? image.panel_thumbnail_height "row height ${RH:-none}, wanted ~44pt thumbnail + padding"
wait_for "[ \"\$(top_images 1)\" = '$SHA_A ' ]" 4; ok $? image.persisted "history top is not the image named after its SHA256 ($(top_images 1))"
[ -f "$IMGDIR/$SHA_A.png" ] && cmp -s "$IMGDIR/$SHA_A.png" "$T/a.png"; ok $? image.file_on_disk "images/$SHA_A.png missing or different from the copied PNG"

# hover: the pencil/copy buttons are only in the tree while the cursor is over an image row
"$H" move 300 300 >/dev/null; sleep 0.5
panel_has "Editar imagen"; [ $? != 0 ]; ok $? image.buttons_hidden_by_default "pencil present without hover"
hover_row; wait_for 'panel_has "Editar imagen" && panel_has "Copiar imagen"' 5; ok $? image.buttons_on_hover "pencil/copy buttons did not appear on hover"

# copy button: clipboard first holds other text, then the image
pbcopy < "$T/clip.txt"; sleep 1.5
hover_row; wait_for 'panel_has "Copiar imagen"' 5
ax 'pressPanel("Copiar imagen")' >/dev/null
wait_for '[ "$("$H" getclip "$T/out.png")" = 240x160 ]' 4 && [ "$("$H" diff "$T/a.png" "$T/out.png")" = 0 ]; ok $? image.copy_button "clipboard did not get the original image back"

# editor: pencil -> window with every control
open_editor; ok $? editor.opens "no window Editar imagen"
MISSING=""
for t in Lápiz Resaltador Rectángulo Flecha Texto Rojo Amarillo Verde Azul Negro Blanco Fino Medio Grueso Deshacer Cancelar Guardar Lienzo; do
    [ "$(ax "tell application \"System Events\" to return (my elIn(my editorWin(), \"$t\")) is not missing value")" = true ] || MISSING="$MISSING [$t]"
done
[ -z "$MISSING" ]; ok $? editor.controls "missing:$MISSING"
[ "$cw $ch" = "240 160" ]; ok $? editor.canvas_at_image_size "canvas is $cw x $ch points for a 240x160 image"
edp Rojo; edp Rectángulo; sleep 0.3
"$H" drag $((cx + 40)) $((cy + 30)) $((cx + 200)) $((cy + 120)); sleep 0.5
edp Guardar
wait_for '! edwin_exists' 5; ok $? editor.closes_on_save "editor still open after Guardar"
wait_for 'clip_differs 200' 6; ok $? editor.clipboard_edited "clipboard image missing or equal to the original"
[ "$("$H" getclip "$T/out.png")" = 240x160 ]; ok $? editor.output_size "saved image is not 240x160"
read -r pr pg pb_ <<< "$("$H" px "$T/out.png" 40 75)"; read -r qr qg qb <<< "$("$H" px "$T/out.png" 120 75)"
[ "${pr:-0}" -gt 200 ] && [ "${pg:-255}" -lt 80 ] && [ "${pb_:-255}" -lt 80 ]; ok $? editor.rect_pixels_exact "left border at image x=40,y=75 is $pr $pg $pb_, wanted red"
BASE=$("$H" px "$T/a.png" 120 75)   # read through the same pipeline, so a colour-space conversion in the helper cancels out
[ "$qr $qg $qb" = "$BASE" ]; ok $? editor.rect_hollow "centre is $qr $qg $qb, wanted the original $BASE"
NEW=$(top_images 2); read -r N1 N2 <<< "$NEW"
[ -n "$N1" ] && [ "$N1" != "$SHA_A" ] && [ "$N2" = "$SHA_A" ] && [ -f "$IMGDIR/$N1.png" ] && [ "$(shasum -a 256 "$IMGDIR/$N1.png" | cut -d' ' -f1)" = "$N1" ]
ok $? image.edited_on_top_original_stays "top two image items: $NEW (original $SHA_A)"
cp "$T/out.png" "$T/e1.png"

# second session on the edited image: undo with ⌘Z, text tool, save with ⌘S
open_editor; ok $? editor.reopens "editor did not open on the edited image"
edp Verde; edp Rectángulo; sleep 0.3
"$H" drag $((cx + 60)) $((cy + 40)) $((cx + 100)) $((cy + 60)); sleep 0.4
osascript -e 'tell application "System Events" to key code 6 using {command down}'; sleep 0.5       # ⌘Z
edp Azul
"$H" drag $((cx + 120)) $((cy + 60)) $((cx + 180)) $((cy + 100)); sleep 0.4
edp Negro; edp Texto; sleep 0.3
"$H" drag $((cx + 20)) $((cy + 130)) $((cx + 20)) $((cy + 130)); sleep 0.6
osascript -e 'tell application "System Events" to keystroke "Hi"'; sleep 0.3
osascript -e 'tell application "System Events" to key code 36'; sleep 0.4                          # Return commits the text
osascript -e 'tell application "System Events" to key code 1 using {command down}'                  # ⌘S
wait_for '! edwin_exists' 5; ok $? editor.cmd_s_saves "editor still open after ⌘S"
wait_for '"$H" getclip "$T/out.png" >/dev/null; [ "$("$H" diff "$T/e1.png" "$T/out.png")" -gt 100 ]' 6; ok $? editor.second_save "clipboard image did not change after the second edit"
read -r ar ag ab <<< "$("$H" px "$T/out.png" 60 50)"; read -r br bg bb <<< "$("$H" px "$T/out.png" 120 80)"
[ "$ar $ag $ab" = "$BASE" ]; ok $? editor.undo_cmd_z "undone green rectangle still drawn: pixel is $ar $ag $ab, wanted $BASE"
[ "${bb:-0}" -gt 200 ] && [ "${br:-255}" -lt 80 ]; ok $? editor.blue_rect "blue rectangle border pixel is $br $bg $bb"
[ "$("$H" diff "$T/e1.png" "$T/out.png" 15 125 120 160)" -gt 10 ]; ok $? editor.text_tool "no text pixels where the text was placed"

# cancel leaves the history alone
BEFORE_TOP=$(top_images 3)
open_editor && edp Cancelar
wait_for '! edwin_exists' 5; ok $? editor.cancel_closes "editor still open after Cancelar"
sleep 1; [ "$(top_images 3)" = "$BEFORE_TOP" ]; ok $? editor.cancel_keeps_history "history changed: $BEFORE_TOP -> $(top_images 3)"

# history window: bigger thumbnails and the same hover buttons
osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'
wait_for "ax 'tell application \"System Events\" to tell process \"MiMenu\" to return name of every window' | grep -qF Portapapeles" 6
HX=$((wx - 1000)); [ "$HX" -lt 20 ] && HX=20   # park the window away from anything that could cover it
ax "tell application \"System Events\" to tell process \"MiMenu\" to set position of window \"Portapapeles\" to {$HX, $wy}" >/dev/null; sleep 0.5
hist_row() { ax "imageRow(my histWin())"; }
wait_for '[[ "$(hist_row)" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]]' 5; ok $? history.image_row "got: $(hist_row)"
read -r hx hy hh <<< "$(hist_row)"
[ "${hh:-0}" -ge 85 ]; ok $? history.thumbnail_height "row height ${hh:-none}, wanted ~90pt thumbnail"
"$H" move 300 300 >/dev/null; sleep 0.4; "$H" move "${hx:-300}" "${hy:-300}" >/dev/null; sleep 0.8
hist_has_copy() { [ "$(ax 'return (my elIn(my histWin(), "Copiar imagen")) is not missing value')" = true ]; }
wait_for hist_has_copy 4; ok $? history.buttons_on_hover "pencil/copy did not appear on hover in the window"
pbcopy < "$T/clip.txt"; sleep 1.2
"$H" move 300 300 >/dev/null; sleep 0.3; "$H" move "${hx:-300}" "${hy:-300}" >/dev/null; sleep 0.8
ax 'tell application "System Events" to perform action "AXPress" of (my elIn(my histWin(), "Copiar imagen"))' >/dev/null
wait_for '[ "$("$H" getclip "$T/out.png")" != NONE ]' 4; ok $? history.copy_button "clipboard has no image after Copiar imagen in the window"
close_others
wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4
"$H" warp $MOUSE0
pbcopy < "$T/clip.txt"; CLIP_DONE=1

# ---------- 5c. editor tools: Lápiz, Resaltador, Flecha, colours (real mouse drags, read back from the saved PNG) ----------
CLIP_DONE=0
R=$((150 + RANDOM % 80)); G=$((150 + RANDOM % 80)); B=$((150 + RANDOM % 80))
"$H" png "$T/b.png" 240 160 $R $G $B
SHA_B=$(shasum -a 256 "$T/b.png" | cut -d' ' -f1)
"$H" setclip "$T/b.png"
wait_for "[ \"\$(top_images 1)\" = '$SHA_B ' ]" 6
if wait_for '[ -n "$(image_row)" ]' 6 && open_editor && [ "$cw $ch" = "240 160" ]; then
    edp Lápiz; edp Rojo; sleep 0.3
    "$H" drag $((cx + 20)) $((cy + 20)) $((cx + 100)) $((cy + 60)); sleep 0.4        # diagonal: the whole path is drawn, not just the ends
    edp Verde
    "$H" drag $((cx + 130)) $((cy + 20)) $((cx + 220)) $((cy + 60)); sleep 0.4
    edp Resaltador; edp Amarillo; sleep 0.3
    "$H" drag $((cx + 20)) $((cy + 100)) $((cx + 220)) $((cy + 100)); sleep 0.4
    edp Azul; edp Flecha; sleep 0.3
    "$H" drag $((cx + 30)) $((cy + 140)) $((cx + 200)) $((cy + 140)); sleep 0.4
    edp Guardar
    wait_for '! edwin_exists' 5
    wait_for '"$H" getclip "$T/out.png" >/dev/null; [ "$("$H" diff "$T/b.png" "$T/out.png")" -gt 200 ]' 6
    "$H" getclip "$T/out.png" >/dev/null
    read -r r1 g1 b1 <<< "$("$H" px "$T/out.png" 60 40)"          # pen, midpoint of the diagonal
    [ "${r1:-0}" -gt 200 ] && [ "${g1:-255}" -lt 80 ] && [ "${b1:-255}" -lt 80 ]; ok $? editor.pen "diagonal pen stroke at image 60,40 is $r1 $g1 $b1, wanted red"
    read -r r2 g2 b2 <<< "$("$H" px "$T/out.png" 175 40)"         # second pen stroke, Verde
    [ "${g2:-0}" -gt 140 ] && [ "${r2:-255}" -lt 80 ] && [ "${b2:-255}" -lt 110 ] && [ "${r1:-0}" -gt 200 ]; ok $? editor.colors "Verde stroke at 175,40 is $r2 $g2 $b2 (wanted green), earlier red stroke now $r1 $g1 $b1 (must stay red)"
    read -r hr hg hb <<< "$("$H" px "$T/out.png" 120 100)"        # highlighter over the solid base: base*0.65 + ink*0.35
    read -r br_ bg_ bb_ <<< "$("$H" px "$T/b.png" 120 100)"
    [ "$("$H" px "$T/out.png" 120 125)" = "$("$H" px "$T/b.png" 120 125)" ] && echo "${hr:-0} ${hg:-0} ${hb:-0} $br_ $bg_ $bb_" | awk '{
        er = $4 * .65 + 255 * .35; eg = $5 * .65 + 230 * .35; eb = $6 * .65
        exit !(($1 - er < 14 && er - $1 < 14) && ($2 - eg < 14 && eg - $2 < 14) && ($3 - eb < 14 && eb - $3 < 14) && $3 > 20 && $3 < $6 - 30) }'
    ok $? editor.highlighter "highlighter pixel at 120,100 is $hr $hg $hb over base $br_ $bg_ $bb_ (wanted a ~35% yellow blend, not opaque; pixel below the stroke must be untouched)"
    read -r sr sg sb <<< "$("$H" px "$T/out.png" 100 140)"        # arrow shaft
    read -r wr wg wb <<< "$("$H" px "$T/out.png" 193 136)"        # upper wing of the arrow head (off the shaft)
    read -r vr vg vb <<< "$("$H" px "$T/out.png" 193 143)"        # lower wing
    [ "${sb:-0}" -gt 200 ] && [ "${sr:-255}" -lt 80 ] && [ "${wb:-0}" -gt 200 ] && [ "${wr:-255}" -lt 80 ] && [ "${vb:-0}" -gt 200 ] && [ "${vr:-255}" -lt 80 ]
    ok $? editor.arrow "blue arrow: shaft 100,140 is $sr $sg $sb, head wings 193,136 / 193,143 are $wr $wg $wb / $vr $vg $vb"
else
    close_others
    for t in editor.pen editor.colors editor.highlighter editor.arrow; do fail $t "editor did not open on the 240x160 test image"; done
fi
pbcopy < "$T/clip.txt"; CLIP_DONE=1

# ---------- 5d. portapapeles: buscar, elegir una fila pega en la app anterior, y el interruptor lo apaga de verdad ----------
CLIP_DONE=0
tog 'Historial portapapeles' 1 >/dev/null
SN="$$-$RANDOM"; CA="uitest-srch-A-$SN"; CB="uitest-srch-B-$SN"
printf '%s' "$CA" | pbcopy; sleep 1.5
printf '%s' "$CB" | pbcopy; sleep 1.5                    # CB is the current clipboard, CA is only in the history
wait_for 'grep -qF "$CA" "$HIST" && grep -qF "$CB" "$HIST"' 6
hist_open() { wait_for "ax 'tell application \"System Events\" to tell process \"MiMenu\" to return name of every window' | grep -qF Portapapeles" 6; }
front_proc() { osascript -e 'tell application "System Events" to return name of first process whose frontmost is true'; }
osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'
hist_open && wait_for "has_text '$CA' && has_text '$CB'" 6; ok $? clipboard.search_baseline "both test rows should be listed before searching"
# The search box is focused and filled through its AXValue (no keyboard events: MiMenu cannot be activated from a background
# shell, so keystrokes would go to some other app).
search() { ax "set f to my histField()
tell application \"System Events\" to tell process \"MiMenu\"
  set focused of f to true
  set value of f to \"$1\"
end tell" >/dev/null; }
search "srch-A-$SN"
wait_for "has_text '$CA'" 5 && wait_for '! has_text "$CB"' 5; ok $? clipboard.search "searching srch-A-$SN should list only the row containing it (A shown, B hidden)"
search ""
wait_for "has_text '$CA' && has_text '$CB'" 6; ok $? clipboard.search_cleared "clearing the search should list both rows again"
close_others
wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4

# pick: our own window with a text view is frontmost, ⌘⇧V, press the row of CA -> CA (not the clipboard's CB) is pasted there
paste_text() { osascript -e 'tell application "System Events" to tell process "uitest-paste" to return value of first UI element of window 1 whose role is "AXTextArea"'; }
front_paste() { open "$PASTE_APP"; sleep 1.2; }
open -n "$PASTE_APP"; PASTE_PID=1; sleep 2
front_paste
if [ "$(front_proc)" = uitest-paste ]; then
    osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'
    hist_open; ok $? clipboard.pick_window "Portapapeles did not open over the paste target"
    P=$(ax "pressHistRow(\"$CA\")")
    wait_for '[ "$(paste_text)" = "$CA" ]' 6; ok $? clipboard.pick_pastes "row press=$P; paste target holds: '$(paste_text)', wanted '$CA'"
    wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4; ok $? clipboard.pick_closes_window "Portapapeles still open after picking a row"
else
    fail clipboard.pick_pastes "paste target is not frontmost ($(front_proc))"
fi

# toggle off: no new history entries, no ⌘⇧V window; and what was copied while off must not appear after turning it back on
OFFS="uitest-off-$SN"; ONS="uitest-on-$SN"
tog 'Historial portapapeles' 0 >/dev/null
front_paste
printf '%s' "$OFFS" | pbcopy; sleep 2.5
! grep -qF "$OFFS" "$HIST"; ok $? toggles.clipboard_off "string copied with the history off was recorded"
if [ "$(front_proc)" = uitest-paste ]; then
    osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'; sleep 1.5
    [ "$(ax "otherWinCount()")" = 0 ]; ok $? toggles.clipboard_hotkey_off "⌘⇧V opened a window with the history off"
    close_others
else
    skip toggles.clipboard_hotkey_off "paste target not frontmost, not sending ⌘⇧V"
fi
tog 'Historial portapapeles' 1 >/dev/null; sleep 2.5
! grep -qF "$OFFS" "$HIST"; ok $? toggles.clipboard_off_not_recorded_later "string copied while off showed up in the history after turning it back on"
printf '%s' "$ONS" | pbcopy
wait_for 'grep -qF "$ONS" "$HIST"' 6; ok $? toggles.clipboard_back_on "string copied after turning it back on was not recorded"
front_paste
if [ "$(front_proc)" = uitest-paste ]; then
    osascript -e 'tell application "System Events" to key code 9 using {command down, shift down}'
    hist_open; ok $? toggles.clipboard_hotkey_back_on "⌘⇧V does not open the window after turning the history back on"
    close_others
    wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4
fi
pkill -x uitest-paste; PASTE_PID=""
pbcopy < "$T/clip.txt"; CLIP_DONE=1

# ---------- 6/7. ventanas + alt-tab (two Finder windows of ours, opened/read/closed through AX only) ----------
mkdir "$T/uitest-a" "$T/uitest-b" "$T/uitest-c"
fwin_exists() { osascript -e "tell application \"System Events\" to tell process \"Finder\" to return name of window \"$1\"" >/dev/null 2>&1; }
newwin() { open "$T/$1"; wait_for "fwin_exists $1" 8; FINDER_WINS+=("$1"); sleep 0.5; }
bounds() { osascript -e "tell application \"System Events\" to tell process \"Finder\" to set {p, s} to {position, size} of window \"$1\"
return \"\" & (item 1 of p) & \" \" & (item 2 of p) & \" \" & (item 1 of s) & \" \" & (item 2 of s)"; }
newwin uitest-c; newwin uitest-a; newwin uitest-b
sleep 1
tog 'Gestor de ventanas' 1 >/dev/null
osascript -e 'tell application "System Events" to set frontmost of process "Finder" to true'; sleep 1
read -r L T0 _ _ <<< "$(bounds uitest-b)"
read -r vx vy vw vh <<< "$("$H" vis "$L" "$T0")"
snap() { osascript -e "tell application \"System Events\" to key code $1 using {control down, option down}"; sleep 1.2; }
near() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; exit !(d <= 20 && d >= -20) }'; }   # |a-b| <= 20pt
check_snap() { # name keycode x w h [y, default: top of the visible frame]
    snap "$2"; read -r l t w h <<< "$(bounds uitest-b)"
    near "$l" "$3" && near "$w" "$4" && near "$h" "$5" && near "$t" "${6:-$vy}"; ok $? "$1" "got x=$l y=$t w=$w h=$h, wanted x=$3 y=${6:-$vy} w=$4 h=$5"
}
check_snap windows.left 123 "$vx" $((vw / 2)) "$vh"
check_snap windows.right 124 $((vx + vw / 2)) $((vw / 2)) "$vh"
check_snap windows.maximize 126 "$vx" "$vw" "$vh"
# center = the visible frame inset by 20% horizontally and 15% vertically (WindowManager.layouts, ⌃⌥↓)
check_snap windows.center 125 $((vx + vw / 5)) $((vw * 3 / 5)) $((vh * 7 / 10)) $((vy + vh * 15 / 100))

# with the window manager off the shortcut must do nothing; back on it works again
BEFORE_B=$(bounds uitest-b)
tog 'Gestor de ventanas' 0 >/dev/null
osascript -e 'tell application "System Events" to set frontmost of process "Finder" to true'; sleep 1
snap 123
[ "$(bounds uitest-b)" = "$BEFORE_B" ]; ok $? toggles.windows_off "⌃⌥← moved the window with the manager off: $BEFORE_B -> $(bounds uitest-b)"
tog 'Gestor de ventanas' 1 >/dev/null
osascript -e 'tell application "System Events" to set frontmost of process "Finder" to true'; sleep 1
check_snap toggles.windows_back_on 123 "$vx" $((vw / 2)) "$vh"

# alt-tab (off by default on this machine: turn it on for the test, restore after)
tog 'Alt-Tab' 1 >/dev/null
who() { osascript -e 'tell application "System Events"
  set p to first process whose frontmost is true
  try
    return (name of p) & ":" & (value of attribute "AXTitle" of (value of attribute "AXFocusedWindow" of p))
  on error
    return name of p
  end try
end tell'; }
close_others
osascript -e 'tell application "System Events" to set frontmost of process "Finder" to true'; sleep 1.5
W0=$(ax "allWinCount()"); F0=$(who)
OPTION_DOWN=1
osascript -e 'tell application "System Events"
  key down option
  key code 48
end tell'
wait_for '[ "$(ax "allWinCount()")" -gt "'"$W0"'" ]' 4; ok $? alttab.panel_shows "no new MiMenu window while Option held (Accessibility missing for MiMenu?)"
osascript -e 'tell application "System Events" to key up option'; OPTION_DOWN=0
wait_for '[ "$(ax "allWinCount()")" = "'"$W0"'" ]' 4; ok $? alttab.panel_hides "panel still there after releasing Option"
sleep 1; F1=$(who)
[ "$F0" != "$F1" ]; ok $? alttab.switches "front window unchanged ($F0 -> $F1)"

# ⌥⇧Tab goes the other way. Three Finder windows of ours, stacked c (front), a, b; Option stays held through each trial:
# ⌥Tab -> 2nd window, ⌥Tab ⌥Tab -> 3rd, ⌥Tab ⌥Tab ⌥⇧Tab -> back on the 2nd.
order_wins() { osascript -e 'tell application "System Events" to tell process "Finder"
  perform action "AXRaise" of window "uitest-b"
  perform action "AXRaise" of window "uitest-a"
  perform action "AXRaise" of window "uitest-c"
  set frontmost to true
end tell'; sleep 1.5; }
alttab_run() { # alttab_run tab|back ...: presses in order with Option held, then releases it and lets the commit land
    local s script='tell application "System Events"
key down option
delay 0.4'
    for s in "$@"; do
        case $s in
            tab) script+=$'\nkey code 48\ndelay 0.5' ;;
            back) script+=$'\nkey down shift\nkey code 48\nkey up shift\ndelay 0.5' ;;
        esac
    done
    OPTION_DOWN=1; osascript -e "$script
end tell"
    osascript -e 'tell application "System Events" to key up option'; OPTION_DOWN=0; sleep 1.5
}
order_wins; FC=$(who); alttab_run tab; X1=$(who)
order_wins; alttab_run tab tab; X2=$(who)
order_wins; alttab_run tab tab back; X3=$(who)
[ "$FC" != "$X1" ] && [ "$X1" != "$X2" ] && [ "$X3" = "$X1" ] && [ "$X3" != "$X2" ]
ok $? alttab.backwards "front=$FC; ⌥Tab -> $X1; ⌥Tab⌥Tab -> $X2; ⌥Tab⌥Tab⌥⇧Tab -> $X3 (wanted the 2nd window again, not the 3rd)"

# Alt-Tab off: ⌥Tab shows nothing and the front window stays; back on it shows the panel again
tog 'Alt-Tab' 0 >/dev/null
order_wins; W0=$(ax "allWinCount()"); F0=$(who)
OPTION_DOWN=1
osascript -e 'tell application "System Events"
  key down option
  key code 48
end tell'
sleep 1.5; W1=$(ax "allWinCount()")
osascript -e 'tell application "System Events" to key up option'; OPTION_DOWN=0; sleep 1.5
F1=$(who)
[ "$W1" = "$W0" ] && [ "$F0" = "$F1" ]; ok $? toggles.alttab_off "with Alt-Tab off, windows $W0 -> $W1 while Option held, front $F0 -> $F1"
tog 'Alt-Tab' 1 >/dev/null
order_wins; W0=$(ax "allWinCount()")
OPTION_DOWN=1
osascript -e 'tell application "System Events"
  key down option
  key code 48
end tell'
wait_for '[ "$(ax "allWinCount()")" -gt "'"$W0"'" ]' 4; ok $? toggles.alttab_back_on "no switcher panel with Alt-Tab turned back on"
osascript -e 'tell application "System Events" to key up option'; OPTION_DOWN=0
wait_for '[ "$(ax "allWinCount()")" = "'"$W0"'" ]' 4; sleep 1
tog 'Alt-Tab' "${ORIG[2]}" >/dev/null
tog 'Gestor de ventanas' "${ORIG[1]}" >/dev/null
close_finder_wins

# ---------- 8. limpiar disco (only ever clicks Cancelar) ----------
pressed 'Limpiar disco'
wait_for "has_text 'Se borrarán'" 90; ok $? disk.alert_shown "no alert with 'Se borrarán' within 90s"
CANCEL=$(ax 'tell application "System Events" to tell process "MiMenu"
  repeat with i from 1 to count of windows
    try
      if subrole of window i is not "AXSystemDialog" then
        click (first button of window i whose name is "Cancelar")
        return "clicked"
      end if
    end try
  end repeat
  return "none"
end tell')
if [ "$CANCEL" != clicked ]; then pkill -x MiMenu; sleep 1; launch; fail disk.cancel "Cancelar not found; killed MiMenu so nothing gets deleted"
else wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 5; ok $? disk.cancel "alert still open after Cancelar"; fi

# ---------- 9. liberar memoria (cancel the admin dialog, never type a password) ----------
pressed 'Liberar memoria'
secwins() { osascript -e 'tell application "System Events" to if exists process "SecurityAgent" then
 return count of windows of process "SecurityAgent"
 else
 return 0
 end if' 2>/dev/null; }
sec_text() { osascript -e 'tell application "System Events" to tell process "SecurityAgent" to return value of every static text of window 1' 2>/dev/null; }
if wait_for '[ "$(secwins)" -gt 0 ]' 15 && sec_text | grep -q osascript; then
    pass memory.auth_dialog
    osascript -e 'tell application "System Events" to tell process "SecurityAgent"
      repeat with i from (count of windows) to 1 by -1
        try
          click (first button of window i whose name is "Cancelar" or name is "Cancel")
        end try
        delay 0.3
      end repeat
    end tell' >/dev/null 2>&1
    wait_for '[ "$(secwins)" = 0 ]' 8 || osascript -e 'tell application "System Events" to key code 53' 2>/dev/null   # Escape cancels the dialog
    wait_for '[ "$(secwins)" = 0 ]' 8; ok $? memory.auth_cancelled "auth dialog still open"
    sleep 2
    [ "$(ax "otherWinCount()")" = 0 ]; ok $? memory.no_alert_after_cancel "MiMenu shows a window/alert after cancel"
    EN=$(ax 'tell application "System Events" to return enabled of my ctl("Liberar memoria")')
    [ "$EN" = true ]; ok $? memory.button_reenabled "Liberar memoria enabled=$EN (stuck on Liberando…?) purge procs=$(pgrep -f 'do shell script' | wc -l) sec windows=$(secwins)"
else
    skip memory.auth_dialog "no SecurityAgent dialog about osascript appeared within 15s (Touch ID sheet or AX can't see it)"
    close_others
fi

# ---------- 10. brillo ----------
EXT=$("$H" ext)
if [ -z "$EXT" ]; then skip brightness "no external display"; else
    nudge AXDecrement 5; sleep 1
    BV=$(bright); G=$("$H" gamma "$EXT"); echo "# slider=$BV gamma max r g b=$G"
    echo "$G $BV" | awk '{ exit !($4 > 0.4 && $4 < 0.65 && $1 - $4 < 0.03 && $4 - $1 < 0.03 && $2 - $4 < 0.03 && $4 - $2 < 0.03 && $3 - $4 < 0.03 && $4 - $3 < 0.03) }'; ok $? brightness.set "slider=$BV gamma max=$G, wanted both ~0.5-0.6 and equal"
    restore_bright; sleep 1; G=$("$H" gamma "$EXT")
    echo "$G" | awk -v o="$ORIG_BRIGHT" '{ d = $1 - o; exit !(d < 0.05 && d > -0.05) }'; ok $? brightness.restored "gamma max=$G, wanted $ORIG_BRIGHT"
fi

# ---------- 11. preferencias ----------
pressed Preferencias
wait_for "ax 'tell application \"System Events\" to tell process \"MiMenu\" to return name of every window' | grep -qF Preferencias" 6
PT=$(ax 'otherTexts()')
PH=$(ax 'tell application "System Events" to tell process "MiMenu"
  set n to 0
  set c to entire contents of window "Preferencias"
  repeat with e in c
    try
      if role of e is "AXHeading" then set n to n + 1
    end try
  end repeat
  return n
end tell')
MISSING=""
for t in "Abrir al iniciar sesión" "Mitad izquierda / derecha" "Maximizar" "Centrar" "Cambiar ventana" "Historial portapapeles"; do case "|$PT|" in *"|$t|"*) ;; *) MISSING="$MISSING [$t]" ;; esac; done
[ -z "$MISSING" ]; ok $? prefs.contents "missing:$MISSING"
[ "$PH" = 2 ]; ok $? prefs.sections "expected 2 section headings (Permisos, Atajos), got $PH"
close_others
wait_for '[ "$(ax "otherWinCount()")" = 0 ]' 4; ok $? prefs.closes "Preferencias window still open"

# ---------- 12. salir (power button), then relaunch ----------
pressed Salir
wait_for '! running' 6; ok $? quit.exits "MiMenu still running after the power button"
running && pkill -x MiMenu
sleep 1
[ "$HAD_HIST" = 1 ] && cp "$T/hist.json" "$HIST"      # drop the test strings from the clipboard history
restore_images
launch
running; ok $? quit.relaunch "MiMenu did not start again"
DONE=0; cleanup

echo "# $([ $FAILS = 0 ] && echo "all green" || echo "$FAILS failed")"
[ "$FAILS" = 0 ]
