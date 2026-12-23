import SwiftUI

/// Shown only while an upload backend exists (`isCloudAvailable`); the
/// Google Drive account controls arrive with that backend.
struct CloudPane: View {
    var body: some View {
        Pane {
            PaneRow("Google Drive:") {
                Text("Not connected")
            }
        }
    }
}
