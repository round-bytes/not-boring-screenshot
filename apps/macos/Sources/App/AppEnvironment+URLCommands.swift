import AppKit

/// The URL scheme's commands, carried out as the menu would.
extension AppEnvironment {
    func run(urlCommand url: URL) {
        guard settings.urlAPIEnabled else {
            notices.show(Notice(title: String(localized: .urlOffTitle), detail: String(localized: .urlOffDetail), role: .failure, seconds: 8, lines: 3))
            return
        }
        guard let command = URLCommand(url) else {
            notices.show(Notice(title: String(localized: .urlUnknownTitle), detail: String(localized: .urlUnknownDetail), role: .failure, seconds: 8, lines: 3))
            return
        }
        perform(command)
    }

    private func perform(_ command: URLCommand) {
        switch command {
        case .allInOne(let place):
            Task { await coordinator.startAllInOne(from: area(place)?.rect) }
        case .captureArea(let place, let action):
            if let area = area(place) {
                Task { await coordinator.startArea(area, disposition: disposition(action)) }
            } else {
                Task { await coordinator.start(.area, disposition: disposition(action)) }
            }
        case .capturePreviousArea(let action):
            Task { await coordinator.startPreviousArea(disposition: disposition(action)) }
        case .captureFullscreen(let place, let action):
            let display = place.display.flatMap(screen)
            Task { await coordinator.start(.fullscreen, disposition: disposition(action), on: display) }
        case .captureWindow(let action):
            Task { await coordinator.start(.window, disposition: disposition(action)) }
        case .selfTimer(let place, let action):
            Task { await coordinator.startSelfTimer(area: area(place), disposition: disposition(action)) }
        case .scrollingCapture(let place):
            Task { await coordinator.startScrolling(from: area(place)) }
        case .recordScreen(let place):
            if let area = area(place) { Task { await coordinator.startRecording(from: area) } } else { recordScreen() }
        case .captureText(let path, let place, let lineBreaks):
            if let path {
                guard let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    return showError(String(localized: .errorImageUnreadable(name: URL(fileURLWithPath: path).lastPathComponent)))
                }
                recognizeText(image, lineBreaks: lineBreaks)
            } else if let area = area(place) {
                Task { await coordinator.startText(lineBreaks: lineBreaks, area: area) }
            } else {
                captureText(lineBreaks: lineBreaks)
            }
        case .pin(let path):
            if let path { bringIn(path) { pin($0) } } else { pinImageFromFile() }
        case .openAnnotate(let path):
            if let path { bringIn(path) { annotate($0) } } else { openImage() }
        case .openFromClipboard: annotateFromClipboard()
        case .addOverlay(let path): bringIn(path) { present($0) }
        case .toggleDesktopIcons: toggleDesktopIcons()
        case .hideDesktopIcons: if !desktopIconsHidden { toggleDesktopIcons() }
        case .showDesktopIcons: if desktopIconsHidden { toggleDesktopIcons() }
        case .openHistory: showCaptureHistory()
        case .restoreRecentlyClosed: restoreRecentlyClosed()
        case .openSettings(let tab): showSettings(tab: tab)
        }
    }

    private func disposition(_ action: URLCommand.Action?) -> CaptureDisposition {
        switch action {
        case nil: .settings
        case .copy: .only(.copy)
        case .save: .only(.save)
        case .annotate: .only(.annotate)
        case .pin: .only(.pin)
        }
    }

    /// Display 1 is the main one, the first the system lists.
    private func screen(_ number: Int) -> (id: CGDirectDisplayID, frame: CGRect)? {
        let screens = NSScreen.screens
        guard screens.indices.contains(number - 1), let id = screens[number - 1].displayID else { return nil }
        return (id, screens[number - 1].frame)
    }

    /// The rectangle of `place` on its display, cut to it; nil with none, or
    /// with one that is wholly off the display.
    private func area(_ place: URLCommand.Place) -> ChosenArea? {
        guard let rect = place.rect else { return nil }
        let pointed = Self.displayUnderPointer()
        let display = place.display.flatMap(screen) ?? pointed
        let global = rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY).intersection(display.frame)
        guard global.width >= 1, global.height >= 1 else { return nil }
        return (global, display.id, display.frame)
    }
}
