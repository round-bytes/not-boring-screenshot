import AppKit
import SwiftUI

/// How a scrolling capture is done. Shown by itself before the first one, and
/// from the question mark beside the area.
@MainActor
protocol ScrollingGuiding: AnyObject {
    /// Whether it was shown before.
    var wasShown: Bool { get }
    func show()
    func close()
}

@MainActor
final class ScrollingGuide: NSWindowController, ScrollingGuiding {
    static let shownKey = "scrollingGuideWasShown"

    private let defaults: UserDefaults
    let model = ScrollingGuideModel()
    /// Its last button: begins a scrolling capture.
    var onStart: (() -> Void)?

    var wasShown: Bool { defaults.bool(forKey: Self.shownKey) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let window = GuideWindow(contentRect: CGRect(origin: .zero, size: ScrollingGuideView.size),
                                 styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: true)
        window.title = String(localized: .scrollingGuideWindow)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.onCancel = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: ScrollingGuideView(model: model) { [weak self] in
            self?.close()
            self?.onStart?()
        })
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.setContentSize(ScrollingGuideView.size)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show() {
        defaults.set(true, forKey: Self.shownKey)
        model.page = .area
        if window?.isVisible == false { window?.center() }
        ScreenPresence.show(self)
        ScreenPresence.activateApp()
    }
}

@MainActor
final class ScrollingGuideModel: ObservableObject {
    enum Page: Int, CaseIterable {
        case area, direction, speed, trouble
    }

    @Published var page = Page.area

    /// False on the last page, where there is nothing to go on to.
    func advance() -> Bool {
        guard let next = Page(rawValue: page.rawValue + 1) else { return false }
        page = next
        return true
    }
}

/// One page at a time in a window of one size, with what moves on at the foot.
struct ScrollingGuideView: View {
    static let size = CGSize(width: 600, height: 450)

    @ObservedObject var model: ScrollingGuideModel
    let start: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch model.page {
            case .area:
                page(String(localized: .scrollingGuideAreaTitle), String(localized: .scrollingGuideArea),
                     [(.content, true), (.beside, false), (.window, false)])
            case .direction:
                page(String(localized: .scrollingGuideDirectionTitle), String(localized: .scrollingGuideDirection),
                     [(.down, true), (.across, true), (.both, false)])
            case .speed:
                page(String(localized: .scrollingGuideSpeedTitle), String(localized: .scrollingGuideSpeed), [(.slow, true), (.fast, false)])
            case .trouble: trouble
            }
            Spacer(minLength: 0)
            Button(model.page == .trouble ? String(localized: .scrollingGuideStart) : String(localized: .onboardingNext)) {
                if !model.advance() { start() }
            }
            .buttonStyle(GuideButtonStyle(isPrimary: true, minimumWidth: 73))
            .keyboardShortcut(.defaultAction)
            .padding(.bottom, 22)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private func page(_ title: String, _ message: String, _ pictures: [(ScrollingGuidePicture.Scene, Bool)]) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 26, weight: .bold)).padding(.top, 63)
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 440, height: 42, alignment: .top)
                .padding(.top, 13)
            HStack(spacing: 20) {
                ForEach(pictures, id: \.0) { scene, isRight in
                    VStack(spacing: 15) {
                        ScrollingGuidePicture(scene: scene)
                        IconImage(isRight ? "checkmark.circle" : "xmark.circle", weight: .medium)
                            .font(.system(size: 20))
                            .foregroundStyle(isRight ? Color.green : Color.red)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(isRight ? String(localized: .scrollingGuideRight(what: scene.meaning)) : String(localized: .scrollingGuideWrong(what: scene.meaning)))
                }
            }
            .padding(.top, 40)
        }
    }

    private var trouble: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: .scrollingGuideTroubleTitle)).font(.system(size: 26, weight: .bold)).padding(.top, 85)
            Text(String(localized: .scrollingGuideTrouble))
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            VStack(alignment: .leading, spacing: 6) {
                ForEach([String(localized: .scrollingGuideMoving), String(localized: .scrollingGuideDiagonal),
                         String(localized: .scrollingGuideFast), String(localized: .scrollingGuideEmpty)], id: \.self) { line in
                    Label { Text(line).fixedSize(horizontal: false, vertical: true) } icon: { Circle().frame(width: 4, height: 4) }
                }
            }
            .font(.system(size: 15))
            .padding(.top, 36)
        }
        .frame(width: 420, alignment: .leading)
    }
}

/// A small window on a desktop, and what is selected of it.
struct ScrollingGuidePicture: View {
    enum Scene {
        case content, beside, window, down, across, both, slow, fast

        /// What VoiceOver says the picture shows.
        var meaning: String {
            switch self {
            case .content: String(localized: .scrollingGuidePictureContent)
            case .beside: String(localized: .scrollingGuidePictureBeside)
            case .window: String(localized: .scrollingGuidePictureWindow)
            case .down: String(localized: .scrollingGuidePictureDown)
            case .across: String(localized: .scrollingGuidePictureAcross)
            case .both: String(localized: .scrollingGuidePictureBoth)
            case .slow: String(localized: .scrollingGuidePictureSlow)
            case .fast: String(localized: .scrollingGuidePictureFast)
            }
        }

        fileprivate var arrows: String? {
            switch self {
            case .down: "arrow.down"
            case .across: "arrow.right"
            case .both: "arrow.up.and.down.and.arrow.left.and.right"
            default: nil
            }
        }

        /// The area, in the picture's own points.
        fileprivate var selection: CGRect {
            switch self {
            case .beside: CGRect(x: 27, y: 38, width: 109, height: 64)
            case .window: CGRect(x: 14, y: 11, width: 122, height: 93)
            default: CGRect(x: 26, y: 36, width: 98, height: 57)
            }
        }

        fileprivate var showsOutline: Bool { self == .content || self == .beside || self == .window }
    }

    let scene: Scene
    static let size = CGSize(width: 150, height: 115)
    private static let window = CGRect(x: 21, y: 17, width: 108, height: 82)

    var body: some View {
        let selection = Path(scene.selection)
        ZStack {
            desktop
            desktop
                .overlay(Color.black.opacity(0.5))
                .mask {
                    Rectangle().overlay(selection.fill(.black).blendMode(.destinationOut)).compositingGroup()
                }
            if scene.showsOutline { selection.stroke(Color.accentColor, lineWidth: 2) }
            if let arrows = scene.arrows {
                IconImage(arrows, weight: .heavy)
                    .font(.system(size: 22))
                    .foregroundStyle(.black)
                    .shadow(color: .white, radius: 1)
                    .position(x: scene.selection.midX, y: scene.selection.midY)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private var desktop: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.42, green: 0.45, blue: 0.62), Color(red: 0.62, green: 0.48, blue: 0.55), Color(red: 0.2, green: 0.22, blue: 0.34)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 5, height: 5) }
                    Spacer()
                }
                .padding(.horizontal, 5)
                .frame(height: 13)
                .background(Color(white: 0.8))
                lines.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(white: 0.95))
            }
            .frame(width: Self.window.width, height: Self.window.height)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .offset(x: Self.window.minX, y: Self.window.minY)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array([[22], [22, 16, 18], [62], [12, 32], [24, 22, 5]].enumerated()), id: \.offset) { _, widths in
                HStack(spacing: 5) {
                    ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                        Capsule().fill(Color(white: 0.68)).frame(width: CGFloat(width), height: 5)
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding(.top, 14)
        .blur(radius: scene == .fast ? 2 : 0)
    }
}
