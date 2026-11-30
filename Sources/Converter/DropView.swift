import AppKit
import SwiftUI

/// The first screen: one big drop zone.
struct DropView: View {
    @EnvironmentObject private var model: AppModel
    let isTargeted: Bool

    @State private var showAddressField = false
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Button(action: model.chooseFiles) {
                VStack(spacing: 14) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(Color.brand)
                        .frame(width: 124, height: 124)
                        .glassCard(62, active: isTargeted)
                        .accessibilityHidden(true)
                    Text("Drop a file here")
                        .appFont(.huge)
                    Text("or click to choose one")
                        .appFont(.large)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(24, active: isTargeted, edge: false)
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.brand.opacity(isTargeted ? 1 : 0.5),
                                      style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .withoutFocusRing()

            if showAddressField {
                HStack {
                    TextField("Web address, like example.com", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .focused($addressFocused)
                        .onSubmit { model.openWebAddress(address) }
                        .onExitCommand { showAddressField = false }
                    Button("Continue") { model.openWebAddress(address) }
                        .disabled(address.isEmpty)
                }
                .controlSize(.large)
            } else {
                HStack {
                    Button(action: revealAddressField) {
                        Label("Save a web page as a PDF", systemImage: "globe")
                    }
                    Spacer()
                    Button(action: model.showHistory) {
                        Label("Recent", systemImage: "clock.arrow.circlepath")
                    }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func revealAddressField() {
        // Fill in a copied link so there is less to do.
        if let copied = NSPasteboard.general.string(forType: .string),
           copied.lowercased().hasPrefix("http") {
            address = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        showAddressField = true
        addressFocused = true
    }
}
