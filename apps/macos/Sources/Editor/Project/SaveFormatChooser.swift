import AppKit
import UniformTypeIdentifiers

/// The Format pop-up under the editor's Save As panel: an image in the
/// export format, or an editable project.
@MainActor
final class SaveFormatChooser: NSObject {
    let view = NSStackView()
    let popUp = NSPopUpButton()
    private let warning = NSTextField(wrappingLabelWithString: String(localized: .saveProjectKeepsOriginal))
    private weak var panel: NSSavePanel?
    private let types: [UTType]

    init(panel: NSSavePanel, image: UTType) {
        self.panel = panel
        types = [image, ProjectFile.type]
        super.init()
        popUp.addItems(withTitles: [image.preferredFilenameExtension?.uppercased() ?? image.identifier,
                                    String(localized: .saveEditableProject)])
        popUp.target = self
        popUp.action = #selector(choose(_:))
        let row = NSStackView(views: [NSTextField(labelWithString: String(localized: .saveFormat)), popUp])
        warning.textColor = .secondaryLabelColor
        warning.alignment = .center
        warning.preferredMaxLayoutWidth = 360
        warning.isHidden = true
        view.orientation = .vertical
        view.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        view.setViews([row, warning], in: .center)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 400).isActive = true
    }

    /// The panel gives the file name the chosen type's extension.
    @objc func choose(_ sender: Any?) {
        let index = max(popUp.indexOfSelectedItem, 0)
        panel?.allowedContentTypes = [types[index]]
        warning.isHidden = types[index] != ProjectFile.type
    }
}
