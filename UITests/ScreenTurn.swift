// Added for YQcontrol (2026), see vendor/VENDORED.md.

import UIKit
import XCTest

/// How the app in front is turned. The system takes touches as points of the upright phone, however the
/// app is turned, so the points of a game that lies on its side are converted. Measured with an app that
/// writes down its touches (tools/TouchLab); the orientation that XCSynthesizedEventRecord can be given
/// made no difference there.
enum ScreenTurn {
    static var current = UIInterfaceOrientation.portrait
    /// The size of the screen as the app in front sees it.
    static var size = CGSize.zero

    /// Where a point of the app is on the upright phone.
    static func native(_ point: CGPoint) -> CGPoint {
        switch current {
        case .landscapeRight: CGPoint(x: size.height - point.y, y: point.x)
        case .landscapeLeft: CGPoint(x: point.y, y: size.width - point.x)
        default: point
        }
    }

    /// Down at `from` after `start` seconds, a push to `to` that starts and ends gently, and a rest there.
    static func finger(from: CGPoint, to: CGPoint, start: Double = 0, seconds: Double) -> XCPointerEventPath {
        let path = XCPointerEventPath(forTouchAt: native(from), offset: start)
        path.pressDown(atOffset: start)
        if from != to {
            let push = min(0.25, seconds * 0.6)
            for step in 1...10 {
                let t = Double(step) / 10, eased = t * t * t * (10 - 15 * t + 6 * t * t)
                path.move(to: native(CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased)), atOffset: start + push * t)
            }
        }
        // A finger that rests sends nothing by itself. A hair's breadth now and then keeps it alive for apps
        // that would otherwise take it for lifted.
        var t = 0.35, nudge = 0.3
        while t < seconds - 0.05 {
            path.move(to: native(CGPoint(x: to.x, y: to.y + nudge)), atOffset: start + t)
            nudge = -nudge
            t += 0.1
        }
        path.liftUp(atOffset: start + seconds)
        return path
    }

    /// Which way an app that lies on its side is turned.
    static func side(of app: XCUIApplication?) -> UIInterfaceOrientation {
        var turn: UIInterfaceOrientation?
        _ = ObjCException.catching {
            turn = (app?.value(forKey: "interfaceOrientation") as? NSNumber).flatMap { UIInterfaceOrientation(rawValue: $0.intValue) }
        }
        return turn?.isLandscape == true ? turn! : .landscapeRight
    }
}
