//
//  FeatureSwitchesView.swift
//  boringNotch
//
//  Every larger feature in one list, each with its own switch, and the order
//  the closed notch gives to things that arrive at the same time.
//

import Defaults
import SwiftUI

struct FeatureSwitchesView: View {
    @Default(.featureFlagOverrides) private var overrides
    @Default(.activityPriority) private var priority
    @State private var confirmingReset = false

    private var changed: Int { overrides.count }

    var body: some View {
        Form {
            Section {
                ForEach(FeatureFlag.allCases) { flag in
                    Toggle(isOn: binding(for: flag)) {
                        HStack(spacing: 10) {
                            Image(systemName: flag.symbol)
                                .foregroundStyle(Color.effectiveAccent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(flag.title)
                                    if !flag.recommended { customBadge(text: "Opt-in") }
                                }
                                Text(flag.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Features")
            } footer: {
                HelpText("A fresh install turns on a short recommended set. The rest are opt-in, so nothing runs that you didn't ask for.")
            }

            Section {
                ForEach(priority) { kind in
                    HStack {
                        Image(systemName: kind.symbol).frame(width: 22)
                        Text(kind.title)
                        Spacer()
                        Button { move(kind, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(priority.first == kind)
                        Button { move(kind, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(priority.last == kind)
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("When things happen together")
            } footer: {
                HelpText("The top one is shown first in the closed notch. Swipe sideways on the notch to reach the others.")
            }

            Section {
                Button("Back to recommended…", role: .destructive) { confirmingReset = true }
                    .disabled(changed == 0 && priority == ActivityKind.defaultOrder)
            }
        }
        .navigationTitle("Feature switches")
        .confirmationDialog("Go back to the recommended set?", isPresented: $confirmingReset) {
            Button("Reset", role: .destructive) {
                overrides = [:]
                priority = ActivityKind.defaultOrder
            }
        } message: {
            Text("\(changed) feature switches and the activity order go back to their defaults. Your data isn't touched.")
        }
    }

    private func binding(for flag: FeatureFlag) -> Binding<Bool> {
        Binding(
            get: { flag.isEnabled(overrides: overrides) },
            set: { overrides = FeatureFlag.set(flag, enabled: $0, in: overrides) }
        )
    }

    private func move(_ kind: ActivityKind, by delta: Int) {
        var order = ActivityPriority.normalized(priority)
        guard let index = order.firstIndex(of: kind), order.indices.contains(index + delta) else { return }
        order.swapAt(index, index + delta)
        withAnimation(NotchAccessibility.animation(.smooth)) { priority = order }
    }
}
