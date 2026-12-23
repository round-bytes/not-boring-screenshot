import CoreGraphics

/// A window as the system lists it: only what deciding about it takes.
struct ListedWindow: Equatable {
    let id: CGWindowID
    /// The owning app's bundle identifier.
    let owner: String?
    let layer: Int
}

/// What a capture of a display leaves out: whole apps, except some of their
/// windows (the form ScreenCaptureKit's filter takes).
///
/// Always this app, except the windows `CaptureVisibility` keeps. And, when
/// desktop icons are to be hidden, Finder, except every window of its that
/// is not the desktop.
///
/// The desktop icons: Finder has one window per display, as large as the
/// display, exactly at the desktop icon level (seen on macOS 26). The
/// wallpaper is the Dock's, below that level, and desktop widgets belong to
/// another app, above it, so both stay. When Finder has no such window
/// nothing is left out for it and the capture is an ordinary one.
struct CaptureExclusions: Equatable {
    private(set) var apps: Set<String>
    private(set) var except: Set<CGWindowID>

    private static let finder = "com.apple.finder"

    init(windows: [ListedWindow], ownApp: String, keptOwn: Set<CGWindowID>, hidesDesktopIcons: Bool) {
        apps = [ownApp]
        except = keptOwn
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let finders = windows.filter { $0.owner == Self.finder }
        guard hidesDesktopIcons, finders.contains(where: { $0.layer == iconLevel }) else { return }
        apps.insert(Self.finder)
        except.formUnion(finders.filter { $0.layer != iconLevel }.map(\.id))
    }

    /// For a recording, which goes on while windows open and close. Finder is
    /// not left out as a whole, or a window it opens meanwhile would be
    /// missing; its desktop icon windows are named instead. (An exception to
    /// the filter is shown when its app is left out, and left out when its
    /// app is shown.)
    init(recording windows: [ListedWindow], ownApp: String, keptOwn: Set<CGWindowID>, hidesDesktopIcons: Bool) {
        apps = [ownApp]
        except = keptOwn
        guard hidesDesktopIcons else { return }
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        except.formUnion(windows.filter { $0.owner == Self.finder && $0.layer == iconLevel }.map(\.id))
    }

    /// The windows a capture keeps.
    func remaining(of windows: [ListedWindow]) -> [ListedWindow] {
        windows.filter { except.contains($0.id) == ($0.owner.map(apps.contains) ?? false) }
    }
}
