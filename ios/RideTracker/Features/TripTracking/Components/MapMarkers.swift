import SwiftUI

/// Rider's pickup: pulsing blue location dot with a "Pick-up spot" callout to its left.
struct PickupMarker: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.Palette.rider.opacity(0.22))
                .frame(width: 34, height: 34)
                .scaleEffect(pulse ? 1.15 : 0.75)
            Circle()
                .fill(Theme.Palette.rider)
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(.white, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.25), radius: 2)
        }
        .overlay(alignment: .trailing) {
            MapCallout(title: "Pick-up spot", icon: "figure.stand")
                .fixedSize()
                .offset(x: -30)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pick-up spot")
    }
}

/// Drop-off: square black pin with a "Destination" callout.
struct DestinationMarker: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Theme.Palette.ink)
            .frame(width: 14, height: 14)
            .overlay(RoundedRectangle(cornerRadius: 1).fill(.white).frame(width: 5, height: 5))
            .overlay(alignment: .bottom) {
                MapCallout(title: "Destination", icon: nil)
                    .fixedSize()
                    .offset(y: -22)
            }
            .accessibilityLabel("Destination")
    }
}

struct MapCallout: View {
    let title: String
    let icon: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.footnote.weight(.semibold))
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.Palette.ink)
                    .frame(width: 18, height: 18)
                    .background(.white, in: Circle())
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, icon == nil ? 10 : 4)
        .padding(.vertical, 5)
        .background(Theme.Palette.ink, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
    }
}

/// Top-down auto-rickshaw. Drawn pointing north; rotated to the travel heading
/// (already corrected for map rotation by the caller).
struct VehicleMarker: View {
    let heading: Double

    var body: some View {
        ZStack {
            // Body
            UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 4,
                                   bottomTrailingRadius: 4, topTrailingRadius: 9)
                .fill(Theme.Palette.vehicleBody)
                .frame(width: 18, height: 30)
            // Canopy
            RoundedRectangle(cornerRadius: 3)
                .fill(Theme.Palette.vehicleRoof)
                .frame(width: 14, height: 17)
                .offset(y: 4)
            // Windscreen
            Capsule()
                .fill(Color.white.opacity(0.75))
                .frame(width: 10, height: 3)
                .offset(y: -8)
        }
        .shadow(color: .black.opacity(0.35), radius: 2.5, y: 1.5)
        .rotationEffect(.degrees(heading))
        .accessibilityLabel("Your driver")
    }
}

#Preview {
    VStack(spacing: 40) {
        PickupMarker()
        DestinationMarker()
        VehicleMarker(heading: 45)
    }
    .padding(60)
    .background(Color(white: 0.92))
}
