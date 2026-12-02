import Combine
import SwiftUI

/// File overview:
/// The model-status mark beside a field (`ModelStatusIndicatorController`): a small native spinner
/// while the model is thinking, and a dim "nothing" glyph when it finished with nothing to suggest.
/// Neither sits on a chip or button shape, so neither reads as something to click.
@MainActor
final class ModelStatusIndicatorModel: ObservableObject {
    // Deinit runs off the main actor: see `OverlayController` on the macOS 15 back-deploy abort.
    nonisolated deinit {}

    @Published var status: GenerationStatus = .thinking
}

struct ModelStatusIndicatorView: View {
    @ObservedObject var model: ModelStatusIndicatorModel
    private let side: CGFloat = 14

    var body: some View {
        Group {
            switch model.status {
            case .thinking:
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.mini)
            case .noSuggestion:
                Image(systemName: "circle.slash")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(0.7)
            }
        }
        .frame(width: side, height: side)
        .fixedSize()
    }
}
