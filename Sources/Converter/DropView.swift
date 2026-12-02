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
    @Environment(\.accessibilityReduceMotion) private var still
    /// The pointer is over the drop zone: it lights up and the arrow beckons.
    @State private var hovering = false
    @State private var bob = false

    var body: some View {
        VStack(spacing: 14) {
            Button(action: model.chooseFiles) {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.white)
                        // Nudges downward, in and out, while the pointer is over the zone.
                        .offset(y: bob ? 6 : 0)
                        .frame(width: 112, height: 112)
                        .background(Circle().fill(Color.brand.gradient))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        .shadow(color: .brand.opacity(hovering ? 0.7 : 0.5), radius: hovering ? 30 : 22, y: 8)
                        .scaleEffect(isTargeted ? 1.1 : hovering ? 1.06 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isTargeted)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
                        .accessibilityHidden(true)
                    Text("Drop a file here")
                        .appFont(.huge)
                    Text("or click to choose one")
                        .appFont(.large)
                        .foregroundStyle(hovering ? Color.brand : Color.secondary)
                    Text("\(routes) conversions, all on this Mac")
                        .appFont(.small)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassCard(36, active: isTargeted, lit: hovering, interactive: true)
                .overlay {
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(Color.brand.opacity(hovering && !isTargeted ? 0.55 : 0), lineWidth: 2)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.18), value: hovering)
            }
            // Sinks in when clicked, with the button sounds.
            .buttonStyle(PressStyle(depth: 0.975))
            .withoutFocusRing()
            .onHover { inside in
                hovering = inside
                guard !still else { return }
                if inside {
                    withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { bob = true }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { bob = false }
                }
            }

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
