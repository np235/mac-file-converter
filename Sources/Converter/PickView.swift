import ConverterEngine
import SwiftUI

/// Several kinds of file were dropped: choose which to work on.
struct PickView: View {
    @EnvironmentObject private var model: AppModel
    let batches: [Batch]

    var body: some View {
        VStack(spacing: 16) {
            ScreenHeader(title: "What would you like to work on?", back: "Cancel", action: model.startOver)
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(batches, id: \.kind) { batch in
                        Button {
                            model.screen = .choose(batch)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: batch.kind.symbol)
                                    .font(.system(size: 28))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 44)
                                    .accessibilityHidden(true)
                                Text(batch.kind.title(count: batch.urls.count).capitalizedFirst)
                                    .appFont(.title)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(18)
                            .background(Color.accentColor.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
