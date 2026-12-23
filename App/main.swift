import UIKit
final class Pad: UIView {
    var live: [UITouch: (CGPoint, TimeInterval)] = [:], most = 0, zero = 0.0, done: [String] = []
    let text = UILabel()
    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; backgroundColor = .systemTeal
        text.accessibilityIdentifier = "log"; text.numberOfLines = 0; text.font = .systemFont(ofSize: 11); text.text = "none"; addSubview(text) }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { text.frame = CGRect(x: 200, y: 10, width: bounds.width - 400, height: 120) }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { for x in t { live[x] = (x.location(in: self), x.timestamp); if zero == 0 { zero = x.timestamp } }; most = max(most, live.count); backgroundColor = .systemRed }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
        for x in t { guard let (p, s) = live.removeValue(forKey: x) else { continue }; let q = x.location(in: self)
            done.append(String(format: "%d,%d>%d,%d from %.2f to %.2f", Int(p.x), Int(p.y), Int(q.x), Int(q.y), s - zero, x.timestamp - zero)) }
        if live.isEmpty { backgroundColor = .systemTeal }
        text.text = "size \(Int(bounds.width))x\(Int(bounds.height)) most \(most): " + done.joined(separator: " | ") }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { for x in t { live[x] = nil }; done.append("cancelled"); text.text = done.joined(separator: " | ") }
}
final class VC: UIViewController { override func loadView() { view = Pad() }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape } }
final class Scene: UIResponder, UIWindowSceneDelegate { var window: UIWindow?
    func scene(_ s: UIScene, willConnectTo: UISceneSession, options: UIScene.ConnectionOptions) { let w = UIWindow(windowScene: s as! UIWindowScene); w.rootViewController = VC(); w.makeKeyAndVisible(); window = w } }
final class Delegate: UIResponder, UIApplicationDelegate {
    func application(_ a: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: s.role); c.delegateClass = Scene.self; return c } }
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Delegate.self))
