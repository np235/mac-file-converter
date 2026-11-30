import ConverterEngine
import PDFKit
import SwiftUI

/// One question before a button can run: which pages, or how small.
struct AskView: View {
    @EnvironmentObject private var model: AppModel
    let batch: Batch
    let goal: Goal

    @State private var pages = ""
    @State private var megabytes = "10"
    @State private var password = ""

    private var lockedPDF: Bool {
        batch.kind == .pdf && batch.urls.contains { PDFDocument(url: $0)?.isLocked == true }
    }

    private var targetBytes: Int? {
        guard let value = Double(megabytes.replacingOccurrences(of: ",", with: ".")),
              value > 0, value < 100_000 else { return nil }
        return Int(value * 1_000_000)
    }

    private var ready: Bool {
        goal.interaction == .pageRange ? !pages.isEmpty : targetBytes != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(title: goal.title) { model.screen = .choose(batch) }

            if goal.interaction == .pageRange {
                Text("Which pages do you want? For example 1-3, 5").appFont(.large)
                if let count = PDFDocument(url: batch.urls[0])?.pageCount, !lockedPDF {
                    Text("This file has \(count) pages.").foregroundStyle(.secondary)
                }
                TextField("Pages", text: $pages)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .onSubmit(go)
            } else {
                Text("How big can each file be?").appFont(.large)
                let current = batch.urls.map { OutputFile.size(of: $0) }.max() ?? 0
                Text("\(batch.urls.count > 1 ? "The biggest" : "It") is \(formatBytes(current)) now.")
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Size", text: $megabytes)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                        .onSubmit(go)
                    Text("MB")
                    ForEach(["2", "5", "10", "25"], id: \.self) { value in
                        Button("\(value) MB") { megabytes = value }
                    }
                }
            }
            if lockedPDF {
                SecureField("Password for the PDF", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                    .onSubmit(go)
            }
            Button("Carry on", action: go)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
            Spacer()
        }
        .controlSize(.large)
    }

    private func go() {
        guard ready else { return }
        model.run(goal, on: batch, options: RunOptions(
            password: password.isEmpty ? nil : password, pageRange: pages, targetBytes: targetBytes))
    }
}
