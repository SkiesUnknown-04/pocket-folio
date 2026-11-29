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
                    if let payment = BankAlertParser.parse(sample) {
                        LabeledContent("Amount", value: Money.aed(payment.amount))
                        LabeledContent("Store", value: payment.merchant.isEmpty ? "Not found" : payment.merchant)
                    } else {
                        Text("This doesn’t look like a payment, so it would be skipped.")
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
    @State private var fileName = ""
    @State private var message: String?
    @State private var imported: Int?

    private var newRows: [StatementImporter.Row] { rows.filter { !$0.isDuplicate } }

    var body: some View {
        List {
            Section {
                Button {
                    picking = true
                } label: {
                    Label(rows.isEmpty ? "Choose a statement file" : "Choose another file", systemImage: "doc.badge.plus")
                }
            } footer: {
                Text("Download your statement as CSV (or Excel saved as CSV) and pick it here. It’s read on this iPhone and not uploaded anywhere. Payments come in as “to sort” unless a merchant rule matches, and ones already in the app are skipped.")
            }

            if let message {
                Section {
                    Text(message).foregroundStyle(.secondary)
                }
            }

            if let imported {
                Section {
                    Label(imported == 1 ? "Added 1 payment." : "Added \(imported) payments.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.pfGood)
                }
            }

            if !rows.isEmpty {
                Section {
                    Button {
                        imported = StatementImporter.importRows(rows, context: context)
                        rows = []
                    } label: {
                        Text(newRows.count == 1 ? "Add 1 payment" : "Add \(newRows.count) payments")
                            .font(.headline)
                    }
                    .disabled(newRows.isEmpty)
                } header: {
                    Text(fileName)
                } footer: {
                    let skipped = rows.count - newRows.count
                    Text(skipped == 0 ? "None of these are in the app yet." : "\(skipped) already in the app will be skipped.")
                }

                Section("Found in the file") {
                    ForEach(rows) { row in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.description.isEmpty ? "Payment" : row.description)
                                    .lineLimit(1)
                                Text(row.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Money.aed(row.amount)).monospacedDigit()
                                if row.isDuplicate {
                                    Text("Already in").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .opacity(row.isDuplicate ? 0.5 : 1)
                    }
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
            rows = StatementImporter.markDuplicates(try StatementImporter.parse(text), context: context)
        } catch StatementImporter.Failure.noHeader {
            message = "Couldn’t find the date and amount columns in this file. Send me the header row and I’ll teach the app your bank’s layout."
        } catch {
            message = "No payments found in this file."
        }
    }
}
