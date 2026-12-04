import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Settings → Bank alerts: the switch and how to set up the Shortcuts automation.
struct BankAlertsSetupView: View {
    @AppStorage(Prefs.bankAlertsKey) private var enabled = false
    @State private var sample = ""

    var body: some View {
        List {
            Section {
                Toggle("Log payments from bank alerts", isOn: $enabled)
            } footer: {
                Text("Pocket Folio keeps only the amount, the store and the time. The alert text is thrown away. If Apple Pay logs the same purchase, it’s only counted once.")
            }

            Section("Set it up once") {
                step(1, "Open the Shortcuts app, go to Automation and tap +.")
                step(2, "Choose Notification, pick the Emirates NBD app and choose Run Immediately. (Notification needs iOS 27. If your alerts come by text message instead, choose Message and pick the bank as the sender.)")
                step(3, "Tap New Blank Automation, then Add Action, search for Pocket Folio and choose Log Bank Alert.")
                step(4, "Tap Alert text, choose Shortcut Input, then pick the notification’s body (or the message’s content).")
                step(5, "Tap Done. Payments in your bank alerts now show up in Pocket Folio.")
            }

            Section {
                TextField("Paste an alert to test it", text: $sample, axis: .vertical)
                    .lineLimit(2...6)
                if !sample.isEmpty {
                    if let salary = BankAlertParser.salary(in: sample) {
                        LabeledContent("Salary", value: Money.aed(salary))
                        Text("This would tick the matching income as received.")
                            .foregroundStyle(.secondary)
                    } else if let payment = BankAlertParser.parse(sample) {
                        LabeledContent("Amount", value: Money.aed(payment.amount))
                        LabeledContent("Store", value: payment.merchant.isEmpty ? "Not found" : payment.merchant)
                        if !payment.note.isEmpty {
                            Text(payment.note).font(.footnote).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("This doesn’t look like a payment that went through (a normal text, declined, a code, money coming in, or a currency other than AED or USD), so it would be skipped.")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Test")
            } footer: {
                Text("Nothing here is saved. It only shows what Pocket Folio would read.")
            }
        }
        .navigationTitle("Bank alerts")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.pfAccent)
                .frame(width: 20)
            Text(text)
        }
    }
}

/// Settings → Import a statement: pick a CSV, check what was found, add it.
struct StatementImportView: View {
    @Environment(\.modelContext) private var context
    @State private var picking = false
    @State private var rows: [StatementImporter.Row] = []
    @State private var skippedNote = ""
    @State private var fileName = ""
    @State private var message: String?
    @State private var imported: Int?

    private var chosen: Int { rows.filter(\.include).count }

    var body: some View {
        List {
            Section {
                Button {
                    picking = true
                } label: {
                    Label(rows.isEmpty ? "Choose a statement file" : "Choose another file", systemImage: "doc.badge.plus")
                }
            } footer: {
                Text("Download your statement, save it as CSV (in Numbers: File › Export To › CSV; in Google Sheets: File › Download › CSV) and pick it here. It’s read on this iPhone and not uploaded anywhere.")
            }

            if let message {
                Section {
                    Text(message).foregroundStyle(.secondary)
                }
            }

            if let imported {
                Section {
                    Label(imported == 1 ? "Added 1 payment. Sort it on the Month tab." : "Added \(imported) payments. Sort them on the Month tab.",
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.pfGood)
                }
            }

            if !rows.isEmpty {
                Section {
                    Button {
                        imported = StatementImporter.importRows(rows, context: context)
                        rows = []
                    } label: {
                        Text(chosen == 1 ? "Add 1 payment" : "Add \(chosen) payments")
                            .font(.headline)
                    }
                    .disabled(chosen == 0)
                } header: {
                    Text(fileName)
                } footer: {
                    Text(skippedNote)
                }

                Section {
                    ForEach($rows) { $row in
                        Button {
                            row.include.toggle()
                        } label: {
                            StatementRowView(row: row)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Found in the file")
                } footer: {
                    Text("Tap a payment to leave it out or put it back. Ones that look like they’re already in the app start left out.")
                }
            }
        }
        .navigationTitle("Import a statement")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text]) { result in
            load(result)
        }
    }

    private func load(_ result: Result<URL, Error>) {
        imported = nil
        message = nil
        rows = []
        skippedNote = ""
        guard case let .success(url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        fileName = url.lastPathComponent
        guard let data = try? Data(contentsOf: url) else {
            message = "Couldn’t open that file."
            return
        }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? ""
        do {
            let parsed = try StatementImporter.parse(text)
            rows = StatementImporter.markDuplicates(parsed.rows, context: context)
            var notes: [String] = []
            if parsed.skippedCredits > 0 { notes.append("\(parsed.skippedCredits) money in") }
            if parsed.skippedFailed > 0 { notes.append("\(parsed.skippedFailed) failed") }
            if parsed.skippedCardBills > 0 { notes.append("\(parsed.skippedCardBills) credit card bill payments, since the card’s purchases are counted on their own") }
            if parsed.skippedForeign > 0 { notes.append("\(parsed.skippedForeign) in other currencies") }
            skippedNote = notes.isEmpty ? "" : "Left out: " + notes.joined(separator: ", ") + "."
        } catch StatementImporter.Failure.noHeader {
            message = "Couldn’t find the date and amount columns in this file. Send me the header row and I’ll teach the app this layout."
        } catch {
            message = "No payments found in this file."
        }
    }
}

struct StatementRowView: View {
    let row: StatementImporter.Row

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.include ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(row.include ? Color.pfAccent : Color(.tertiaryLabel))
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.description.isEmpty ? "Payment" : row.description)
                    .lineLimit(1)
                Text(row.isDuplicate
                     ? "\(row.date.formatted(date: .abbreviated, time: .omitted)) · looks already in the app"
                     : row.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(Money.aed(row.amount)).monospacedDigit()
        }
        .contentShape(Rectangle())
        .opacity(row.include ? 1 : 0.55)
        .accessibilityAddTraits(row.include ? .isSelected : [])
    }
}
