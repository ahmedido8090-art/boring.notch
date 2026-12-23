//
//  DeviceBannerContent.swift
//  boringNotch
//
//  The pill content for a device connecting or disconnecting: its glyph,
//  name, a one-line status, and (when the device reports it) battery rings —
//  left / right / case for earbuds, a single ring for everything else.
//

import SwiftUI

struct DeviceBannerContent: View {
    let device: DeviceBanner

    /// Everything but a disconnect is about a device that is here.
    private var isConnected: Bool { device.event != .disconnected }

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(.white.opacity(0.12))
                Image(systemName: device.symbol)
                    .font(.system(size: 19))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .opacity(isConnected ? 1 : 0.55)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(NotchAccessibility.secondaryOpacity(0.7)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .layoutPriority(1)

            Spacer(minLength: 0)

            if isConnected, !device.battery.isEmpty {
                batteryCluster
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .padding(.horizontal, 20)
        .animation(NotchAccessibility.animation(.spring(response: 0.4, dampingFraction: 0.8)), value: device.battery)
    }

    private var subtitle: String {
        switch device.event {
        case .lowBattery:
            let level = DeviceBatteryTracker.primaryLevel(device.levels).map { " · \($0)%" } ?? ""
            let left = device.minutesLeft.map { " · " + DeviceBatteryTracker.describe(minutes: $0) } ?? ""
            return String(localized: "Battery low") + level + left
        case .charged:
            return device.chargedParts.isEmpty ? String(localized: "Fully charged") : DeviceBatteryTracker.describeCharged(parts: device.chargedParts)
        case .connected:
            let works = device.minutesLeft.map { " · " + DeviceBatteryTracker.describeWorks(minutes: $0) } ?? ""
            return String(localized: "Connected") + works
        case .disconnected:
            break
        }
        if let output = device.fallbackOutput {
            return String(localized: "Sound moved to \(output)")
        }
        return String(localized: "Disconnected")
    }

    @ViewBuilder
    private var batteryCluster: some View {
        HStack(spacing: 7) {
            if let main = device.battery.main {
                BatteryRing(level: main, label: nil)
            }
            if let left = device.battery.left {
                BatteryRing(level: left, label: "L")
            }
            if let right = device.battery.right {
                BatteryRing(level: right, label: "R")
            }
            if let caseLevel = device.battery.caseLevel {
                BatteryRing(level: caseLevel, label: nil, symbol: "earbuds.case")
            }
        }
    }
}

private struct BatteryRing: View {
    let level: Int
    let label: String?
    var symbol: String?

    private var color: Color {
        switch level {
        case ..<21: .red
        case ..<41: .orange
        default: .green
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().stroke(.white.opacity(NotchAccessibility.increaseContrast ? 0.35 : 0.15), lineWidth: NotchAccessibility.increaseContrast ? 3.5 : 2.5)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(level, 0), 100)) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(level)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .frame(width: 25, height: 25)

            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 8))
                } else if let label {
                    Text(label).font(.system(size: 8, weight: .medium))
                } else {
                    Image(systemName: "battery.100").font(.system(size: 8))
                }
            }
            .foregroundStyle(.white.opacity(0.55))
        }
    }
}
