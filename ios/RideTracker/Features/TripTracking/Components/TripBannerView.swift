import RideTrackingCore
import SwiftUI

/// In-app version of the time-sensitive notification seen during a trip.
struct TripBannerView: View {
    let banner: TripTrackingViewModel.Banner
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Image(systemName: "car.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Theme.Palette.ink, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("TIME SENSITIVE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.Palette.secondaryInk)
                    Spacer()
                    Text("now")
                        .font(.caption2)
                        .foregroundStyle(Theme.Palette.secondaryInk)
                }
                Text(banner.title)
                    .font(.subheadline.weight(.semibold))
                Text(banner.message)
                    .font(.footnote)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(Theme.Palette.ink)
        .padding(Theme.Spacing.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(.horizontal, Theme.Spacing.s)
        .onTapGesture(perform: onDismiss)
        .gesture(DragGesture(minimumDistance: 10).onEnded { value in
            if value.translation.height < 0 { onDismiss() }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Dismiss")
    }
}

/// Shown while the live connection is being re-established.
struct ConnectionStatusPill: View {
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini).tint(.white)
            Text("Reconnecting…").font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.orange, in: Capsule())
        .accessibilityLabel("Live updates reconnecting")
    }
}
