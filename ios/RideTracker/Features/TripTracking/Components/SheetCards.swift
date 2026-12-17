import RideTrackingCore
import SwiftUI

/// Blue banner showing the 4-digit PIN the rider tells the driver.
struct SharePinCard: View {
    let pin: String

    var body: some View {
        ShareLink(item: "My ride PIN is \(pin)") {
            HStack {
                Text("Share PIN")
                    .font(.subheadline.weight(.medium))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                        Text(String(digit))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .frame(width: 22, height: 26)
                            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.Spacing.l)
            .frame(height: 56)
            .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
        }
        .accessibilityLabel("Share PIN \(pin.map(String.init).joined(separator: " "))")
    }
}

/// "Share location with …" row shown once the trip is under way.
struct ShareTripCard: View {
    let destination: String

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "person.wave.2")
                .font(.body)
            Text("Share trip status")
                .font(.subheadline)
            Spacer()
            ShareLink(item: "I'm on my way to \(destination).") {
                Text("Share")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.white, in: Capsule())
            }
        }
        .foregroundStyle(Theme.Palette.ink)
        .padding(.horizontal, Theme.Spacing.l)
        .frame(height: 52)
        .background(Theme.Palette.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }
}

struct TripDetailsCard: View {
    let detail: String
    let paymentMethod: String

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Trip details")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryInk)
                Text(detail)
                    .font(.headline)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Label(paymentMethod, systemImage: "banknote.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.Palette.cash)
                    .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: Theme.Spacing.m)
            CircleIconButton(systemName: "ellipsis", label: "More trip options") {}
        }
        .card()
    }
}

struct DriverCard: View {
    let driver: Driver
    let vehicle: Vehicle
    let onMessage: () -> Void
    let onCall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .top) {
                ZStack(alignment: .bottomLeading) {
                    HStack(spacing: -10) {
                        Image(systemName: "person.crop.circle.fill")
                            .resizable()
                            .foregroundStyle(Color(white: 0.75), Color(white: 0.9))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(.white))
                        VehicleBadge()
                    }
                    Label(String(format: "%.2f", driver.rating), systemImage: "star.fill")
                        .font(.caption2.weight(.semibold))
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.white, in: Capsule())
                        .offset(x: 2, y: 10)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(vehicle.plate)
                        .font(.title3.weight(.bold))
                    Text("\(vehicle.color) \(vehicle.makeModel)")
                        .font(.footnote)
                        .foregroundStyle(Theme.Palette.secondaryInk)
                }
            }
            HStack {
                Text(driver.name.uppercased())
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(driver.totalTrips.formatted()) trips")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryInk)
            }
            .padding(.top, 4)
            HStack(spacing: Theme.Spacing.s) {
                Button(action: onMessage) {
                    Label("Send a message", systemImage: "message")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Theme.Palette.fill, in: RoundedRectangle(cornerRadius: 10))
                }
                CircleIconButton(systemName: "phone", label: "Call driver", action: onCall)
                CircleIconButton(systemName: "ellipsis", label: "More driver options") {}
            }
            .foregroundStyle(Theme.Palette.ink)
        }
        .card()
        .accessibilityElement(children: .contain)
    }
}

private struct VehicleBadge: View {
    var body: some View {
        Image(systemName: "car.side.fill")
            .font(.system(size: 20))
            .foregroundStyle(Theme.Palette.vehicleBody)
            .frame(width: 48, height: 48)
            .background(Circle().fill(Color(red: 0.96, green: 0.94, blue: 0.78)))
            .overlay(Circle().stroke(.white, lineWidth: 2))
    }
}

/// A sponsored card, like the one shown in the sheet during a trip.
struct PromoCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                LinearGradient(colors: [Color(red: 0.12, green: 0.08, blue: 0.06), Color(red: 0.36, green: 0.20, blue: 0.10)],
                               startPoint: .leading, endPoint: .trailing)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ROAST & CO.")
                        .font(.title3.weight(.heavy))
                        .tracking(1.5)
                    Text("Fresh coffee, delivered")
                        .font(.caption.italic())
                }
                .foregroundStyle(.white)
                .padding(Theme.Spacing.l)
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, Theme.Spacing.xl)
            }
            .frame(height: 116)
            VStack(alignment: .leading, spacing: 4) {
                Text("Roast & Co.")
                    .font(.headline)
                Text("Now near you")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryInk)
                HStack {
                    Label("Order now", systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabelStyle())
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.Palette.fill, in: Capsule())
                    Spacer()
                    Text("Ad").font(.caption2).foregroundStyle(Theme.Palette.secondaryInk)
                }
                .padding(.top, 6)
            }
            .padding(Theme.Spacing.l)
        }
        .background(Theme.Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Color.black.opacity(0.06)))
    }
}

struct QuickActionsRow: View {
    private struct Item: Identifiable {
        let id: String
        let icon: String
        let badge: String
    }

    private let items = [
        Item(id: "Add stop", icon: "plus.circle.fill", badge: "New"),
        Item(id: "Send items", icon: "shippingbox.fill", badge: "Promo"),
        Item(id: "Reserve", icon: "calendar.badge.clock", badge: "Promo"),
    ]

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            ForEach(items) { item in
                VStack(spacing: 6) {
                    Image(systemName: item.icon)
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.Palette.ink)
                    Text(item.id).font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 76)
                .background(Theme.Palette.fill, in: RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .top) {
                    Text(item.badge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.Palette.cash, in: Capsule())
                        .offset(y: -8)
                }
            }
        }
        .padding(.top, 8)
    }
}

struct CircleIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.subheadline)
                .foregroundStyle(Theme.Palette.ink)
                .frame(width: 40, height: 40)
                .background(Theme.Palette.fill, in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityLabel(label)
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon
        }
    }
}
