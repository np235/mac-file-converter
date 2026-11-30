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
                        .font(.system(size: 64, weight: .light))
                        .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    Text("Drop a file here")
                        .appFont(.huge)
                    Text("or click to choose one")
                        .appFont(.large)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 20)
                        .fill(Color.accentColor.opacity(isTargeted ? 0.12 : 0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.5),
                                      style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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
                    Button("Save a web page as a PDF", action: revealAddressField)
                        .buttonStyle(.link)
                    Spacer()
                    Button(action: model.showHistory) {
                        Label("Recent", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.link)
                }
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
