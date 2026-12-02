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
                                IconBadge(symbol: batch.kind.symbol, size: 48)
                                Text(batch.kind.title(count: batch.urls.count).capitalizedFirst)
                                    .appFont(.title)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(18)
                            .glassCard(24, interactive: true)
                            .contentShape(Rectangle())
                        }
                        .soundButtonStyle(.plain)
                    }
                }
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
