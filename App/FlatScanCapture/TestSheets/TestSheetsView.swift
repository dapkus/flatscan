// The "Test sheets" screen: print four sheets, measure them, scan them in a set
// of shapes. It hands the camera a label and notes for the next scan and nothing
// else; see TestSheets.swift for the rule it keeps.

import SwiftUI

struct TestSheetsView: View {
    /// Called with the label and notes for the next capture when the tester taps
    /// "Scan this". The caller sets them on the capture screen and closes this one.
    var onScan: (_ label: String, _ notes: String) -> Void

    @Environment(\.dismiss) private var dismiss

    @AppStorage(TestSheets.Key.paper) private var paperName = TestSheets.Paper.usual.rawValue
    @AppStorage(TestSheets.Key.barAcross) private var barAcross = ""
    @AppStorage(TestSheets.Key.barDown) private var barDown = ""
    @AppStorage(TestSheets.Key.tester) private var tester = ""
    @AppStorage(TestSheets.Key.shareScans) private var shareScans = false

    @State private var done: Set<String> = []
    @State private var printFailed = false

    private var paper: TestSheets.Paper { TestSheets.Paper(rawValue: paperName) ?? .usual }

    var body: some View {
        NavigationStack {
            Form {
                aboutSection
                printSection
                measureSection
                sharingSection
                ForEach(TestSheets.sheets, id: \.self) { sheet in
                    checklistSection(sheet)
                }
                Section {
                    Button("Clear the ticks", role: .destructive) {
                        TestSheets.forgetDone()
                        done = TestSheets.doneLabels()
                    }
                } footer: {
                    Text("Ticks only keep count for you. Clearing them deletes no scans.")
                }
            }
            .navigationTitle("Test sheets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { done = TestSheets.doneLabels() }
            .alert("Cannot print from here", isPresented: $printFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("No printer can be reached from this phone. Use Share to send the PDF to a computer and print it there at 100%.")
            }
        }
    }

    // MARK: Sections

    private var aboutSection: some View {
        Section("What this is") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Four printed sheets help us measure how well FlatScan flattens and reads a page.")
                Text("Print them, then scan each one flat, folded, curled and crumpled.")
                Text("Print at 100% (Actual size). Do not use Fit to page.")
                Text("Black and white is fine. A laser printer is best; let inkjet pages dry flat.")
                Text("Any scan helps. You can stop whenever you like.")
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var printSection: some View {
        Section {
            Picker("Paper", selection: $paperName) {
                ForEach(TestSheets.Paper.allCases) { paper in
                    Text(paper.rawValue).tag(paper.rawValue)
                }
            }
            .pickerStyle(.segmented)

            Button {
                if !TestSheetPrinter.shared.print(paper) { printFailed = true }
            } label: {
                Label("Print the four sheets", systemImage: "printer")
            }

            if let url = paper.pdfURL {
                ShareLink(item: url) {
                    Label("Share or save the PDF", systemImage: "square.and.arrow.up")
                }
            } else {
                Text("The PDF is missing from this build.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("1. Print")
        } footer: {
            Text("The phone cannot force 100%: if the print dialog or your printer offers a scale, choose 100% or Actual size. Printing from a computer gives more control. Either way, the ruler check below tells us what came out. Print two or three copies if you can; crumpling uses one up.")
        }
    }

    private var measureSection: some View {
        Section {
            readingField("Bar across the foot (150 mm)", text: $barAcross, placeholder: "150.0")
            readingField("Bar down the side (200 mm)", text: $barDown, placeholder: "200.0")
            TextField("Your name or initials (optional)", text: $tester)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
        } header: {
            Text("2. Measure")
        } footer: {
            Text("Each sheet has two bars with tick marks. Measure both on one sheet with a ruler, in millimetres, and type what you read, even if it is not 150 and 200. This goes into the notes of every test scan.")
        }
    }

    private func readingField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
            if text.wrappedValue.isEmpty {
                EmptyView()
            } else if TestSheets.reading(text.wrappedValue) != nil {
                Image(systemName: "checkmark").foregroundStyle(.green)
                    .accessibilityLabel("Looks right")
            } else {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    .accessibilityLabel("Not a length in millimetres")
            }
        }
    }

    private var sharingSection: some View {
        Section {
            Toggle("Share my scans for testing", isOn: $shareScans)
        } header: {
            Text("3. Sharing")
        } footer: {
            Text("With this on, each scan (photos, depth readings and the flattened page) is uploaded to the developer's private test storage. Scan only these sheets, or papers you are happy to share. With it off, scans stay on this phone.")
        }
    }

    private func checklistSection(_ sheet: String) -> some View {
        let steps = TestSheets.steps(for: sheet)
        let made = steps.filter { done.contains($0.label) }.count
        return Section {
            ForEach(steps) { step in
                stepRow(step)
            }
        } header: {
            Text("\(TestSheets.sheetTitle(sheet)): \(made) of \(steps.count)")
        }
    }

    private func stepRow(_ step: TestSheets.Step) -> some View {
        let isDone = done.contains(step.label)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isDone ? Color.green : Color.secondary)
                .accessibilityLabel(isDone ? "Scanned" : "Not scanned yet")
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title)
                Text(step.hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(isDone ? "Again" : "Scan this") {
                onScan(step.label, TestSheets.notes(for: step))
                dismiss()
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Scan sheet \(step.sheet), \(step.title)")
        }
    }
}
