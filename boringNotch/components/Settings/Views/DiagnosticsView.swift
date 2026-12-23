//
//  DiagnosticsView.swift
//  boringNotch
//

import SwiftUI

struct DiagnosticsView: View {
    @State private var items: [DiagnosticItem] = []
    @State private var running = false
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                if items.isEmpty && running {
                    HStack { ProgressView().controlSize(.small); Text("Checking…") }
                }
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.status.symbol)
                            .foregroundStyle(color(item.status))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            Text(item.usedBy).font(.caption).foregroundStyle(.secondary)
                            if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(.orange) }
                        }
                        Spacer()
                        if item.status == .needsAction, let fix = item.fix {
                            Button("Open Settings") { NSWorkspace.shared.open(fix) }
                        }
                    }
                }
            } header: {
                Text("Permissions and helpers")
            } footer: {
                HelpText("A feature that is switched off doesn't need its permission, so those show as OK.")
            }
            Section {
                HStack {
                    Button("Check again") { Task { await refresh() } }.disabled(running)
                    Button(copied ? "Copied" : "Copy report") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Diagnostics.currentReport(items: items), forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    .disabled(items.isEmpty)
                }
            } footer: {
                HelpText("The report lists versions and which checks pass. It contains no names, files, clipboard contents or addresses, so it is safe to paste into a bug report.")
            }
        }
        .navigationTitle("Diagnostics")
        .task { await refresh() }
    }

    private func refresh() async {
        running = true
        items = await Diagnostics.run()
        running = false
    }

    private func color(_ status: DiagnosticItem.Status) -> Color {
        switch status {
        case .ok: .green
        case .needsAction: .orange
        case .unknown: .secondary
        }
    }
}
