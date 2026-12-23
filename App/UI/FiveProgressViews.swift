import SwiftUI
import ReadCore

/// One segment per article, as on the website.
struct FiveSteps: View {
    let progress: FiveProgress
    var tint: Color = .accentColor
    var track: Color = Color.secondary.opacity(0.25)

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<progress.total, id: \.self) { step in
                Capsule().fill(step < progress.done ? tint : track)
            }
        }
        .frame(maxWidth: CGFloat(progress.total) * 26, maxHeight: 4)
        .accessibilityElement()
        .accessibilityLabel("Deine 5")
        .accessibilityValue("\(progress.done) von \(progress.total)")
    }
}

/// Above the list while something is left.
struct FiveHeader: View {
    let progress: FiveProgress

    var body: some View {
        HStack(spacing: 12) {
            FiveSteps(progress: progress).frame(height: 4)
            Text("\(progress.minutesLeft) min left").monospacedDigit()
            Spacer(minLength: 0)
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}

/// The quiet end of the day's choice.
struct FiveFinished: View {
    let read: Int
    let nextChoice: Date?
    let canContinue: Bool
    let more: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                .accessibilityHidden(true)
            Text("Done for today").font(.system(.title2, design: .serif, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 3) {
                Text("\(read) read")
                if let nextChoice, nextChoice > .now {
                    Text("New choice from \(nextChoice, format: .dateTime.weekday(.abbreviated).hour().minute())")
                }
            }.font(.subheadline).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, 30)
    }

    @ViewBuilder private var buttons: some View {
        Button("Enough for today", action: stop).buttonStyle(.bordered).tint(.primary)
        if canContinue { Button("Five more", action: more).buttonStyle(.borderedProminent) }
    }
}

/// Replaces the large cover on the home screen once everything is decided.
struct FiveDoneRow: View {
    let nextChoice: Date?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Done for today").font(.body.weight(.medium))
                if let nextChoice, nextChoice > .now {
                    Text("New choice from \(nextChoice, format: .dateTime.weekday(.abbreviated).hour().minute())")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 56)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
        .contentShape(Rectangle())
    }
}
