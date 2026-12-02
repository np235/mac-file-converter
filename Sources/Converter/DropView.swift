import AppKit
import ConverterEngine
import SwiftUI

/// The first screen: one big drop zone.
struct DropView: View {
    @EnvironmentObject private var model: AppModel
    let isTargeted: Bool

    /// Worked out once: how many type-to-type changes this Mac can make.
    @State private var routes = Engine.conversionRoutes().count
    @State private var showAddressField = false
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            Button(action: model.chooseFiles) {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 112, height: 112)
                        .background(Circle().fill(Color.brand.gradient))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        .shadow(color: .brand.opacity(0.5), radius: 22, y: 8)
                        .scaleEffect(isTargeted ? 1.1 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isTargeted)
                        .accessibilityHidden(true)
                    Text("Drop a file here")
                        .appFont(.huge)
                    Text("or click to choose one")
                        .appFont(.large)
                        .foregroundStyle(.secondary)
                    Text("\(routes) conversions, all on this Mac")
                        .appFont(.small)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(36, active: isTargeted, interactive: true)
                .contentShape(Rectangle())
            }
            .soundButtonStyle(.plain)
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
                            .labelStyle(BlueIconLabelStyle())
                    }
                    Spacer()
                    Button(action: model.showHistory) {
                        Label("Recent", systemImage: "clock.arrow.circlepath")
                            .labelStyle(BlueIconLabelStyle())
                    }
                }
                .controlSize(.large)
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
