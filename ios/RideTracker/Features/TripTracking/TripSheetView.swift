import RideTrackingCore
import SwiftUI

/// Bottom-sheet content. Card order follows the trip phase, as in the reference:
/// before pickup the PIN and driver come first; during the trip, sharing and
/// trip details lead and the driver card moves down.
struct TripSheetView: View {
    @ObservedObject var viewModel: TripTrackingViewModel
    @State private var notice: String?

    var body: some View {
        ScrollView {
            if let trip = viewModel.trip {
                VStack(spacing: Theme.Spacing.m) {
                    header
                    content(for: trip)
                }
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.top, Theme.Spacing.xl)
                .padding(.bottom, Theme.Spacing.xl)
                .animation(.easeInOut(duration: 0.3), value: viewModel.status)
            }
        }
        .scrollIndicators(.hidden)
        .background(Color(.systemBackground))
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(viewModel.headline)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.Palette.ink)
                .contentTransition(.numericText())
                .multilineTextAlignment(.center)
            if viewModel.isReconnecting {
                ConnectionStatusPill()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, Theme.Spacing.s)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private func content(for trip: Trip) -> some View {
        let driverCard = DriverCard(driver: trip.driver, vehicle: trip.vehicle,
                                    onMessage: { notice = "Messaging is not part of this demo." },
                                    onCall: { notice = "Calls go through \(trip.driver.phoneMasked)." })
        let details = TripDetailsCard(detail: viewModel.tripDetail, paymentMethod: trip.paymentMethod)

        switch viewModel.status {
        case .driverEnRoute, .driverArriving, .driverArrived:
            SharePinCard(pin: trip.pin)
            details
            driverCard
            PromoCard()
            QuickActionsRow()
            Button("Cancel trip", role: .destructive, action: viewModel.cancelTrip)
                .font(.subheadline.weight(.semibold))
                .padding(.top, Theme.Spacing.s)
        case .onTrip:
            ShareTripCard(destination: trip.dropoff.name)
            details
            PromoCard()
            QuickActionsRow()
            driverCard
        case .completed, .cancelled:
            details
            driverCard
            Button(action: viewModel.restart) {
                Text("Start another demo trip")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.Palette.ink, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
            }
        }
    }
}
