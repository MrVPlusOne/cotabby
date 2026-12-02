import Combine
import SwiftUI

/// File overview:
/// The model-status mark beside a field (`ModelStatusIndicatorController`): Cotabby's dark rounded
/// chip with an ellipsis while the model is thinking, and a dimmed chip with a dash when it
/// finished with nothing to suggest. Both are static: the mark changes only when the state does.
@MainActor
final class ModelStatusIndicatorModel: ObservableObject {
    @Published var status: GenerationStatus = .thinking
}

struct ModelStatusIndicatorView: View {
    @ObservedObject var model: ModelStatusIndicatorModel
    // Sized at 0.7 of the original chip so the mark sits discreetly beside the input.
    private let side: CGFloat = 14
    private let cornerRadius: CGFloat = 3.5

    var body: some View {
        let thinking = model.status == .thinking
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(red: 0.18, green: 0.19, blue: 0.21))
            Image(systemName: thinking ? "ellipsis" : "minus")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: side, height: side)
        .opacity(thinking ? 1 : 0.45)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .fixedSize()
    }
}
