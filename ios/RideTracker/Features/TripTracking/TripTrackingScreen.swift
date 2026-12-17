import RideTrackingCore
import SwiftUI

/// Live trip screen: full-bleed Apple Map with floating controls, an in-app
/// notification banner and a non-dismissable bottom sheet.
struct TripTrackingScreen: View {
    @StateObject private var viewModel: TripTrackingViewModel
    @State private var detent: PresentationDetent = Self.collapsed
    @State private var isFollowing = true
    @State private var showsSafety = false

    private static let collapsedFraction: CGFloat = 0.46
    private static let expandedFraction: CGFloat = 0.9
    private static let collapsed = PresentationDetent.fraction(collapsedFraction)
    private static let expanded = PresentationDetent.fraction(expandedFraction)

    init(viewModel: @autoclosure @escaping () -> TripTrackingViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        ZStack(alignment: .top) {
            TripMapView(viewModel: viewModel,
                        bottomObstruction: detent == Self.expanded ? Self.expandedFraction : Self.collapsedFraction,
                        isFollowing: $isFollowing)
                .ignoresSafeArea()

            topControls

            if let banner = viewModel.banner {
                TripBannerView(banner: banner, onDismiss: viewModel.dismissBanner)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }

            stateOverlay
        }
        .animation(.spring(duration: 0.4), value: viewModel.banner)
        .sheet(isPresented: .constant(viewModel.trip != nil)) {
            TripSheetView(viewModel: viewModel)
                .presentationDetents([Self.collapsed, Self.expanded], selection: $detent)
                .presentationBackgroundInteraction(.enabled(upThrough: Self.collapsed))
                .presentationCornerRadius(24)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled()
                .sheet(isPresented: $showsSafety) { SafetySheet() }
        }
        .task { viewModel.start() }
    }

    private var topControls: some View {
        HStack(alignment: .top) {
            Button { detent = Self.collapsed } label: {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel("Minimise trip details")
            Spacer()
            VStack(alignment: .trailing, spacing: Theme.Spacing.m) {
                Button { showsSafety = true } label: {
                    Label("Safety", systemImage: "shield.lefthalf.filled")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(Theme.Palette.accent, Theme.Palette.ink)
                }
                if !isFollowing {
                    Button { isFollowing = true } label: {
                        Image(systemName: "location.fill")
                    }
                    .accessibilityLabel("Re-center map on trip")
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(FloatingControlStyle())
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.top, Theme.Spacing.s)
        .animation(.spring(duration: 0.3), value: isFollowing)
    }

    @ViewBuilder
    private var stateOverlay: some View {
        switch viewModel.loadState {
        case .idle, .loading:
            VStack(spacing: Theme.Spacing.m) {
                ProgressView()
                Text("Connecting you with a driver…").font(.subheadline)
            }
            .padding(Theme.Spacing.xl)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .frame(maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't start the trip", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again", action: viewModel.start)
                    .buttonStyle(.borderedProminent)
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(Theme.Spacing.xl)
            .frame(maxHeight: .infinity)
        case .tracking:
            EmptyView()
        }
    }
}

private struct SafetySheet: View {
    var body: some View {
        NavigationStack {
            List {
                Label("Share trip status", systemImage: "person.2.wave.2")
                Label("Record audio", systemImage: "waveform")
                Label("Call emergency services", systemImage: "phone.fill")
                    .foregroundStyle(.red)
            }
            .navigationTitle("Safety toolkit")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
