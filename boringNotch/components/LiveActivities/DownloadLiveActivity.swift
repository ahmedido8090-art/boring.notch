//
//  DownloadLiveActivity.swift
//  boringNotch
//
//  Closed-notch pill for a running download / copy / AirDrop: the kind of
//  transfer on the left ear, a progress ring (or percentage) on the right.
//

import SwiftUI

struct DownloadLiveActivity: View {
    @EnvironmentObject private var vm: BoringViewModel
    let activity: DownloadActivity

    private var itemSize: CGFloat { max(0, vm.effectiveClosedNotchHeight - 12) }

    var body: some View {
        HStack {
            Image(systemName: activity.finished ? "checkmark.circle.fill" : activity.kind.symbol)
                .font(.system(size: itemSize * 0.72))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(activity.finished ? Color.green : Color.effectiveAccent)
                .frame(width: itemSize, height: itemSize)
                .contentTransition(.symbolEffect(.replace))

            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - cornerRadiusInsets.closed.top)

            ring
                .frame(width: itemSize, height: itemSize)
        }
        .frame(height: vm.effectiveClosedNotchHeight)
        .animation(.smooth(duration: 0.25), value: activity.finished)
    }

    @ViewBuilder
    private var ring: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: 2.2)
            if let f = activity.fraction {
                Circle()
                    .trim(from: 0, to: f)
                    .stroke(activity.finished ? Color.green : Color.effectiveAccent,
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.3), value: f)
                if !activity.finished {
                    if activity.count > 1 {
                        Text("\(activity.count)")
                            .font(.system(size: itemSize * 0.42, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: itemSize * 0.4, weight: .bold))
                        .foregroundStyle(.green)
                }
            } else {
                IndeterminateArc()
            }
        }
    }
}

private struct IndeterminateArc: View {
    @State private var spin = false
    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(Color.effectiveAccent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
            }
    }
}
