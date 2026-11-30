import ConverterEngine
import SwiftUI

/// Draw boxes over a page: to hide private parts, or to crop.
struct EditorView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch
    let goal: Goal

    @State private var page = 0
    @State private var pageCount = 1
    @State private var picture: CGImage?
    @State private var areas: [HiddenArea] = []
    @State private var style = HiddenArea.Style.blackOut
    @State private var drawing: CGRect?
    @State private var busy = false
    @State private var message: String?
    @State private var password = ""
    @State private var needsPassword = false

    private var cropping: Bool { goal.interaction == .crop }
    private var url: URL { batch.urls[0] }

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: goal.title) { model.screen = .choose(batch) }
            Text(cropping ? "Drag over the part you want to keep."
                          : "Drag over anything private. Click a box to remove it. Hidden details are always removed.")
                .appFont(.large)

            if needsPassword {
                HStack {
                    SecureField("Password for the PDF", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                        .onSubmit { Task { await load() } }
                    Button("Open") { Task { await load() } }
                }
            }
            if let message {
                Text(message).foregroundStyle(.secondary)
            }

            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if pageCount > 1 {
                HStack {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .disabled(page == 0)
                        .accessibilityLabel("Previous page")
                    Text("Page \(page + 1) of \(pageCount)").monospacedDigit()
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .disabled(page >= pageCount - 1)
                        .accessibilityLabel("Next page")
                }
            }

            HStack(spacing: 12) {
                if !cropping {
                    Picker("Hide by", selection: $style) {
                        Text("Black out").tag(HiddenArea.Style.blackOut)
                        Text("Blur").tag(HiddenArea.Style.blur)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .help("Black out is the safest choice")
                    Button("Find private details", action: find)
                        .disabled(picture == nil || busy)
                        .help("Looks for emails, phone numbers, addresses and long numbers. Always check the result.")
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(saveTitle, action: save)
                    .mainButton()
                    .disabled(busy || (cropping && areas.isEmpty))
            }
        }
        .controlSize(.large)
        .task(id: page) { await load() }
    }

    private var canvas: some View {
        GeometryReader { space in
            if let picture {
                let scale = min(space.size.width / CGFloat(picture.width),
                                space.size.height / CGFloat(picture.height))
                let size = CGSize(width: CGFloat(picture.width) * scale,
                                  height: CGFloat(picture.height) * scale)
                ZStack(alignment: .topLeading) {
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                    ForEach(areas.filter { $0.page == page }) { area in
                        box(area.rect, in: size, style: area.style)
                            .onTapGesture { areas.removeAll { $0.id == area.id } }
                            .accessibilityLabel(cropping ? "Crop area" : "Hidden area. Activate to remove.")
                            .accessibilityAddTraits(.isButton)
                    }
                    if let drawing {
                        box(drawing, in: size, style: style)
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { drag in drawing = rect(drag.startLocation, drag.location, size) }
                        .onEnded { drag in
                            let area = rect(drag.startLocation, drag.location, size)
                            drawing = nil
                            guard area.width > 0.005, area.height > 0.005 else { return }
                            if cropping { areas = [] }
                            areas.append(HiddenArea(page: page, rect: area, style: style))
                        }
                )
                .position(x: space.size.width / 2, y: space.size.height / 2)
            } else if !needsPassword && message == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func box(_ area: CGRect, in size: CGSize, style: HiddenArea.Style) -> some View {
        let frame = CGSize(width: area.width * size.width, height: area.height * size.height)
        Group {
            if cropping {
                Rectangle()
                    .fill(Color.brand.opacity(0.15))
                    .overlay(Rectangle().strokeBorder(Color.brand, lineWidth: 2))
            } else if style == .blur {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Rectangle().strokeBorder(Color.brand, lineWidth: 1))
            } else {
                Rectangle()
                    .fill(Color.black.opacity(0.85))
                    .overlay(Rectangle().strokeBorder(Color.brand, lineWidth: 1))
            }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: area.minX * size.width, y: area.minY * size.height)
    }

    /// The dragged box as fractions of the picture, kept inside it.
    private func rect(_ a: CGPoint, _ b: CGPoint, _ size: CGSize) -> CGRect {
        CGRect(x: min(a.x, b.x) / size.width, y: min(a.y, b.y) / size.height,
               width: abs(a.x - b.x) / size.width, height: abs(a.y - b.y) / size.height)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private var saveTitle: String {
        if cropping { return "Save cropped copy" }
        return areas.isEmpty ? "Just remove hidden details" : "Save safe copy"
    }

    private var secret: String? { password.isEmpty ? nil : password }

    private func load() async {
        let (url, kind, page, secret) = (url, batch.kind, page, secret)
        picture = nil
        message = nil
        do {
            let (image, count) = try await Task.detached {
                (try Redactor.preview(of: url, kind: kind, page: page, password: secret),
                 try Redactor.pageCount(of: url, kind: kind, password: secret))
            }.value
            picture = image
            pageCount = count
            needsPassword = false
        } catch let error as ConversionError {
            switch error {
            case .passwordNeeded: needsPassword = true
            case .wrongPassword:
                needsPassword = true
                message = error.localizedDescription
            default: message = error.localizedDescription
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Searches every page.
    private func find() {
        busy = true
        message = nil
        let (url, kind, count, secret, style) = (url, batch.kind, pageCount, secret, style)
        Task {
            let found = await Task.detached { () -> [HiddenArea] in
                (0..<count).flatMap { index -> [HiddenArea] in
                    guard let image = try? Redactor.preview(of: url, kind: kind, page: index, password: secret),
                          let areas = try? Redactor.suggestAreas(in: image, page: index) else { return [] }
                    return areas.map { area in var styled = area; styled.style = style; return styled }
                }
            }.value
            // Pressing the button twice doesn't stack boxes.
            let fresh = found.filter { new in
                !areas.contains { $0.page == new.page && $0.rect == new.rect }
            }
            areas += fresh
            busy = false
            message = found.isEmpty
                ? "I didn't find any. Please check the page yourself."
                : "Marked \(found.count) item(s). Check nothing was missed, like names."
        }
    }

    private func save() {
        // Nothing to black out: only the hidden details need removing.
        if !cropping && areas.isEmpty,
           let clean = Engine.goal(id: batch.kind == .pdf ? "pdf-safe" : "safe", for: batch) {
            model.run(clean, on: batch, options: RunOptions(password: secret))
            return
        }
        busy = true
        Task {
            let result = cropping
                ? await Redactor.crop(url, to: areas[0].rect)
                : await Redactor.save(url, kind: batch.kind, areas: areas, password: secret)
            busy = false
            model.finishEditing(result, batch: batch, goal: goal)
        }
    }
}
