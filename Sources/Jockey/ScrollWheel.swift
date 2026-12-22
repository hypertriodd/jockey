import AppKit
import SwiftTerm

/// Mouse wheel and trackpad for full-screen programs. SwiftTerm only scrolls its own
/// scrollback, and vi, less or top run on the alternate screen, which has none, so
/// scrolling did nothing there. Its scrollWheel cannot be overridden from outside the
/// module, so one app-wide monitor handles those events before they reach the view.
extension SessionTerminal {
    enum WheelTarget { case scrollback, arrowKeys, mouseReports }

    /// Programs that asked for the mouse get wheel events (vim with mouse=a, tmux, htop),
    /// other full-screen programs get arrow keys, and a shell keeps Jockey's scrollback.
    var wheelTarget: WheelTarget {
        let terminal = getTerminal()
        if allowMouseReporting, terminal.mouseMode != .off, terminal.mouseMode != .x10 { return .mouseReports }
        // Public and false only for the alternate screen, the one buffer without scrollback.
        return terminal.buffer.isReflowEnabled ? .scrollback : .arrowKeys
    }

    /// Positive `lines` move up, as the wheel does.
    static func arrowKeys(lines: Int, applicationCursor: Bool) -> [UInt8] {
        let key = "\u{1b}" + (applicationCursor ? "O" : "[") + (lines > 0 ? "A" : "B")
        return Array(String(repeating:key,count:abs(lines)).utf8)
    }

    /// Whole steps in `travel` (in lines), keeping the rest for the next trackpad event.
    static func wheelSteps(_ travel: CGFloat, per lines: CGFloat, carry: inout CGFloat) -> Int {
        if carry * travel < 0 { carry = 0 }
        carry += travel / lines
        let steps = carry.rounded(.towardZero)
        carry -= steps
        return Int(steps)
    }

    static let wheelMonitor: Any? = NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { event in
        guard let content = event.window?.contentView else { return event }
        let point = content.superview?.convert(event.locationInWindow,from:nil) ?? event.locationInWindow
        var hit = content.hitTest(point)
        while let view = hit, !(view is SessionTerminal) { hit = view.superview }
        guard let terminal = hit as? SessionTerminal else { return event }
        return terminal.handleWheel(event) ? nil : event
    }

    /// Returns false when the event should scroll Jockey's scrollback as usual.
    func handleWheel(_ event: NSEvent) -> Bool {
        let target = wheelTarget
        guard target != .scrollback else { wheelCarry = 0; return false }
        let terminal = getTerminal()
        let optimal = getOptimalFrameSize()
        let cellHeight = max(1,optimal.height / CGFloat(max(1,terminal.rows)))
        if event.phase == .began { wheelCarry = 0 }

        // Programs move about three lines for one wheel report.
        let linesPerReport: CGFloat = 3
        var steps: Int
        if event.hasPreciseScrollingDeltas {
            steps = Self.wheelSteps(event.scrollingDeltaY / cellHeight,per:target == .mouseReports ? linesPerReport : 1,
                                    carry:&wheelCarry)
        } else {
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return true }
            let notches = Int(min(5,max(1,abs(delta).rounded()))) * (delta > 0 ? 1 : -1)
            steps = target == .mouseReports ? notches : notches * Int(linesPerReport)
        }
        steps = min(terminal.rows,max(-terminal.rows,steps))
        guard steps != 0 else { return true }

        if target == .arrowKeys {
            send(source:self,data:Self.arrowKeys(lines:steps,applicationCursor:terminal.applicationCursor)[...])
            return true
        }
        let scroller = subviews.first { $0 is NSScroller }?.frame.width ?? 0
        let cellWidth = max(1,(optimal.width - scroller) / CGFloat(max(1,terminal.cols)))
        let point = convert(event.locationInWindow,from:nil)
        let x = max(0,point.x), y = max(0,bounds.height - point.y)
        let flags = terminal.encodeButton(button:steps > 0 ? 4 : 5,release:false,
                                          shift:event.modifierFlags.contains(.shift),
                                          meta:event.modifierFlags.contains(.option),
                                          control:event.modifierFlags.contains(.control))
        for _ in 0..<abs(steps) {
            terminal.sendEvent(buttonFlags:flags,x:min(terminal.cols - 1,Int(x / cellWidth)),
                               y:min(terminal.rows - 1,Int(y / cellHeight)),pixelX:Int(x),pixelY:Int(y))
        }
        return true
    }
}
