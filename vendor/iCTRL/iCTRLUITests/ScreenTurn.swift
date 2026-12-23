// Added for YQcontrol (2026), see vendor/VENDORED.md.

import UIKit
import XCTest

/// How the app in front is turned. Touches are given in the app's own space, so in a game that lies on
/// its side the system has to be told; upright, everything stays as it was.
enum ScreenTurn {
    static var current = UIInterfaceOrientation.portrait

    static func record(name: String) -> XCSynthesizedEventRecord {
        current.isLandscape ? XCSynthesizedEventRecord(name: name, interfaceOrientation: current) : XCSynthesizedEventRecord(name: name)
    }

    /// Which way an app that lies on its side is turned. Asking it takes a moment.
    static func side(of bundleID: String?) -> UIInterfaceOrientation {
        var turn: UIInterfaceOrientation?
        _ = ObjCException.catching {
            guard let bundleID else { return }
            turn = (XCUIApplication(bundleIdentifier: bundleID).value(forKey: "interfaceOrientation") as? NSNumber)
                .flatMap { UIInterfaceOrientation(rawValue: $0.intValue) }
        }
        return turn?.isLandscape == true ? turn! : .landscapeRight
    }
}
