import Foundation
import ObjectiveC

/// Keeps the suite away from the app's preferences. The test bundle's
/// principal class, so it is in place before the first test.
///
/// Whatever is written to `UserDefaults.standard` stays in this process (in
/// the argument domain, which every read looks at first), and what the app
/// has stored is not seen. Other suites (`UserDefaults(suiteName:)`) are not
/// affected.
@objc(PreferencesGuard)
final class PreferencesGuard: NSObject {
    private static let lock = NSRecursiveLock()
    private static let standard = UserDefaults.standard
    nonisolated(unsafe) private(set) static var isInstalled = false
    nonisolated(unsafe) private static var kept: [String: Any] = [:]
    nonisolated(unsafe) private static var written: Set<String> = []
    /// The keys the app had stored when the suite began.
    nonisolated(unsafe) private static var hidden: Set<String> = []

    /// Every key the suite wrote or removed, kept in memory.
    static var writtenKeys: Set<String> { lock.withLock { written } }

    override init() {
        super.init()
        Self.install()
    }

    private static func install() {
        lock.lock()
        defer { lock.unlock() }
        guard !isInstalled else { return }
        isInstalled = true
        hidden = Set((Bundle.main.bundleIdentifier.flatMap(standard.persistentDomain(forName:)) ?? [:]).keys)

        replace(#selector(UserDefaults.object(forKey:))) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, NSString) -> Any?
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, NSString) -> Any? = { defaults, key in
                if defaults === standard, hides(key as String) { return nil }
                return call(defaults, #selector(UserDefaults.object(forKey:)), key)
            }
            return block
        }
        replace(#selector(UserDefaults.removeObject(forKey:))) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, NSString) -> Void = { defaults, key in
                guard defaults === standard else { return call(defaults, #selector(UserDefaults.removeObject(forKey:)), key) }
                keep(nil, key as String)
            }
            return block
        }
        replaceSetter(NSSelectorFromString("setObject:forKey:"), of: Optional<AnyObject>.self) { $0 }
        replaceSetter(NSSelectorFromString("setURL:forKey:"), of: Optional<NSURL>.self) { $0?.absoluteString }
        replaceSetter(NSSelectorFromString("setBool:forKey:"), of: Bool.self) { $0 }
        replaceSetter(NSSelectorFromString("setInteger:forKey:"), of: Int.self) { $0 }
        replaceSetter(NSSelectorFromString("setFloat:forKey:"), of: Float.self) { $0 }
        replaceSetter(NSSelectorFromString("setDouble:forKey:"), of: Double.self) { $0 }
    }

    private static func hides(_ key: String) -> Bool {
        lock.withLock { hidden.contains(key) && kept[key] == nil }
    }

    private static func keep(_ value: Any?, _ key: String) {
        lock.withLock {
            kept[key] = value
            written.insert(key)
            var domain = standard.volatileDomain(forName: UserDefaults.argumentDomain)
            domain[key] = value
            standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
        }
    }

    private static func replace(_ selector: Selector, with make: (IMP) -> Any) {
        guard let method = class_getInstanceMethod(UserDefaults.self, selector) else { return assertionFailure("\(selector)") }
        method_setImplementation(method, imp_implementationWithBlock(make(method_getImplementation(method))))
    }

    private static func replaceSetter(_ selector: Selector, of: Optional<AnyObject>.Type, value: @escaping (AnyObject?) -> Any?) {
        replace(selector) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, AnyObject?, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, AnyObject?, NSString) -> Void = { defaults, new, key in
                guard defaults === standard else { return call(defaults, selector, new, key) }
                keep(value(new), key as String)
            }
            return block
        }
    }

    private static func replaceSetter(_ selector: Selector, of: Optional<NSURL>.Type, value: @escaping (NSURL?) -> Any?) {
        replaceSetter(selector, of: Optional<AnyObject>.self) { value($0 as? NSURL) }
    }

    private static func replaceSetter(_ selector: Selector, of: Bool.Type, value: @escaping (Bool) -> Any?) {
        replace(selector) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, Bool, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, Bool, NSString) -> Void = { defaults, new, key in
                guard defaults === standard else { return call(defaults, selector, new, key) }
                keep(value(new), key as String)
            }
            return block
        }
    }

    private static func replaceSetter(_ selector: Selector, of: Int.Type, value: @escaping (Int) -> Any?) {
        replace(selector) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, Int, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, Int, NSString) -> Void = { defaults, new, key in
                guard defaults === standard else { return call(defaults, selector, new, key) }
                keep(value(new), key as String)
            }
            return block
        }
    }

    private static func replaceSetter(_ selector: Selector, of: Float.Type, value: @escaping (Float) -> Any?) {
        replace(selector) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, Float, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, Float, NSString) -> Void = { defaults, new, key in
                guard defaults === standard else { return call(defaults, selector, new, key) }
                keep(value(new), key as String)
            }
            return block
        }
    }

    private static func replaceSetter(_ selector: Selector, of: Double.Type, value: @escaping (Double) -> Any?) {
        replace(selector) { original in
            typealias Function = @convention(c) (UserDefaults, Selector, Double, NSString) -> Void
            let call = unsafeBitCast(original, to: Function.self)
            let block: @convention(block) (UserDefaults, Double, NSString) -> Void = { defaults, new, key in
                guard defaults === standard else { return call(defaults, selector, new, key) }
                keep(value(new), key as String)
            }
            return block
        }
    }
}
