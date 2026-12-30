import Foundation

/// The name each capture of this session has, without "@2x" and extension.
/// It is settled once, so that every save and drag of a capture agrees and
/// the counter goes up by one per capture.
final class CaptureNames {
    private let settings: AppSettings
    private var names: [UUID: String] = [:]
    /// Asks for names. A capture about to be exported under its name takes
    /// what is typed so far.
    weak var prompt: NamePrompting?
    /// Hears a name chosen for a capture.
    var onRename: ((UUID, String) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// The capture's name, made from the template the first time.
    func name(for capture: Capture) -> String {
        settle(capture.id)
        if let name = names[capture.id] { return name }
        let counter = settings.nameCounter
        let name = NameTemplate(pattern: settings.nameTemplate).name(date: capture.createdAt, kind: capture.kind, counter: counter,
                                                                    timeZone: settings.nameTimeZone, source: capture.source,
                                                                    removesIllegal: settings.removesIllegalCharacters)
        settings.nameCounter = min(counter, Int.max - 1) + 1
        names[capture.id] = name
        return name
    }

    func rename(_ id: UUID, to name: String) {
        guard names[id] != name else { return }
        names[id] = name
        onRename?(id, name)
    }

    /// A capture from an earlier session keeps the name it had.
    func adopt(_ name: String, for id: UUID) {
        if names[id] == nil { names[id] = name }
    }

    /// Ends the question about this capture, if it is still open, with what
    /// is typed. `isSaving`: the caller goes on to save the capture.
    func settle(_ id: UUID, isSaving: Bool = false) {
        MainActor.assumeIsolated { prompt?.finish(id, isSaving: isSaving) }
    }

    /// Drops the question: the capture is being deleted.
    func dropQuestion(for id: UUID) {
        MainActor.assumeIsolated { prompt?.cancel(id) }
    }

    func isAsking(for id: UUID) -> Bool {
        MainActor.assumeIsolated { prompt?.isAsking(for: id) ?? false }
    }
}
