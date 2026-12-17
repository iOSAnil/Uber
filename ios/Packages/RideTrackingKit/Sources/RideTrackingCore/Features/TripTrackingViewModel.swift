import Combine
import Foundation

/// State and behaviour of the live trip-tracking screen.
///
/// Data flow (one direction only):
///
///     TripServicing ──updates──▶ apply(_:) ──▶ ProgressInterpolator
///                                                   │
///     frame ticker (30 Hz) ─────────────────────────┴──▶ renderFrame ──▶ @Published state ──▶ SwiftUI
///
/// The view never mutates state directly; it calls intent methods
/// (`start`, `cancelTrip`, `dismissBanner`).
@MainActor
public final class TripTrackingViewModel: ObservableObject {
    public enum LoadState: Equatable {
        case idle, loading, tracking
        case failed(String)
    }

    public struct VehiclePose: Equatable {
        public let coordinate: Coordinate
        public let heading: Double
    }

    public struct Banner: Identifiable, Equatable {
        public let id = UUID()
        public let title: String
        public let message: String
    }

    /// A request for the map to frame a set of coordinates. `id` changes on each
    /// request, so the view can react even when the coordinates are the same.
    public struct CameraFocus: Equatable {
        public let id: Int
        public let coordinates: [Coordinate]
    }

    // MARK: Published state

    @Published public private(set) var loadState: LoadState = .idle
    @Published public private(set) var trip: Trip?
    @Published public private(set) var status: TripStatus = .driverEnRoute
    @Published public private(set) var etaSeconds = 0
    @Published public private(set) var vehicle: VehiclePose?
    @Published public private(set) var remainingRoute: [Coordinate] = []
    @Published public private(set) var banner: Banner?
    @Published public private(set) var connectionState: ConnectionState = .idle
    @Published public private(set) var cameraFocus: CameraFocus?

    // MARK: Derived state

    public var headline: String {
        guard let trip else { return "" }
        return presenter.headline(status: status, driverName: trip.driver.name, etaSeconds: etaSeconds, now: now())
    }

    public var tripDetail: String {
        trip.map { presenter.tripDetail(status: status, trip: $0) } ?? ""
    }

    public var currentLeg: RouteLeg? { interpolator.leg }
    public var isReconnecting: Bool {
        if case .reconnecting = connectionState { return true }
        return false
    }

    // MARK: Dependencies

    private let service: TripServicing
    private let presenter: TripPresenter
    private let now: () -> Date
    private let frameTicks: AnyPublisher<Date, Never>
    private let bannerDuration: TimeInterval

    // MARK: Internal state

    private var routes: [RouteLeg: RouteGeometry] = [:]
    private var interpolator = ProgressInterpolator()
    private var lastSequence = 0
    private var hasRenderedSettledFrame = false
    private var focusCounter = 0
    private var updatesSinceFocus = 0
    private var tripSubscriptions = Set<AnyCancellable>()
    private var bannerDismissal: AnyCancellable?

    /// Re-frame the camera every N updates so it zooms in as the driver approaches.
    static let refocusEveryUpdates = 6

    public init(service: TripServicing,
                presenter: TripPresenter = TripPresenter(),
                now: @escaping () -> Date = Date.init,
                frameTicks: AnyPublisher<Date, Never>? = nil,
                bannerDuration: TimeInterval = 4) {
        self.service = service
        self.presenter = presenter
        self.now = now
        self.frameTicks = frameTicks
            ?? Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect().eraseToAnyPublisher()
        self.bannerDuration = bannerDuration

        service.connectionState
            .receive(on: DispatchQueue.main)
            .assign(to: &$connectionState)
    }

    // MARK: Intents

    public func start() {
        switch loadState {
        case .loading, .tracking: return
        case .idle, .failed: break
        }
        loadState = .loading
        tripSubscriptions.removeAll()

        service.startDemoTrip()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                guard case .failure(let error) = completion else { return }
                MainActor.assumeIsolated { self?.loadState = .failed(error.localizedDescription) }
            } receiveValue: { [weak self] trip in
                MainActor.assumeIsolated { self?.begin(trip) }
            }
            .store(in: &tripSubscriptions)
    }

    public func cancelTrip() {
        guard let trip, !status.isTerminal else { return }
        // The resulting CANCELLED event arrives through the live subscription,
        // which keeps one source of truth for state changes.
        service.cancelTrip(id: trip.id)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                guard case .failure(let error) = completion else { return }
                MainActor.assumeIsolated {
                    self?.showBanner(title: "Couldn't cancel", message: error.localizedDescription)
                }
            } receiveValue: { _ in }
            .store(in: &tripSubscriptions)
    }

    /// Tears down the current trip and books a fresh one (demo convenience).
    public func restart() {
        tripSubscriptions.removeAll()
        trip = nil
        vehicle = nil
        remainingRoute = []
        loadState = .idle
        start()
    }

    public func dismissBanner() {
        bannerDismissal = nil
        banner = nil
    }

    // MARK: Stream handling

    private func begin(_ trip: Trip) {
        self.trip = trip
        status = trip.status
        routes = [:]
        routes[.toPickup] = RouteGeometry(encodedPolyline: trip.pickupRoute)
        routes[.toDropoff] = RouteGeometry(encodedPolyline: trip.dropoffRoute)
        interpolator = ProgressInterpolator()
        lastSequence = 0
        if let snapshot = trip.latestUpdate { apply(snapshot) }
        loadState = .tracking

        service.tripUpdates(tripId: trip.id)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                guard case .failure(let error) = completion else { return }
                MainActor.assumeIsolated {
                    self?.showBanner(title: "Live updates stopped", message: error.localizedDescription)
                }
            } receiveValue: { [weak self] update in
                MainActor.assumeIsolated { self?.apply(update) }
            }
            .store(in: &tripSubscriptions)

        frameTicks
            .sink { [weak self] date in
                MainActor.assumeIsolated { self?.renderFrame(at: date) }
            }
            .store(in: &tripSubscriptions)
    }

    /// Applies one server event. Exposed internally for tests.
    func apply(_ update: TripUpdate) {
        guard update.tripId == trip?.id, update.sequence > lastSequence else { return } // stale or replayed
        lastSequence = update.sequence

        let previousStatus = status
        let previousLeg = interpolator.leg
        let timestamp = now()

        status = update.status
        etaSeconds = update.etaSeconds
        interpolator.push(progress: update.routeProgressMeters, leg: update.leg, at: timestamp)
        hasRenderedSettledFrame = false

        if previousLeg != update.leg || status.isTerminal {
            renderFrame(at: timestamp) // jump immediately; nothing to animate from
        }
        if let message = update.message {
            showBanner(title: presenter.bannerTitle(for: update.status), message: message)
        }

        updatesSinceFocus += 1
        if previousStatus != status || previousLeg != update.leg || updatesSinceFocus >= Self.refocusEveryUpdates {
            refocusCamera(progress: update.routeProgressMeters)
        }
    }

    func renderFrame(at date: Date) {
        guard !hasRenderedSettledFrame, let leg = interpolator.leg, let route = routes[leg] else { return }
        let progress = interpolator.value(at: date)
        let pose = route.pose(at: progress)
        vehicle = VehiclePose(coordinate: pose.coordinate, heading: pose.heading)
        remainingRoute = (status.isTerminal || status == .driverArrived) ? [] : route.remaining(after: progress)
        hasRenderedSettledFrame = interpolator.isSettled(at: date)
    }

    private func refocusCamera(progress: Double) {
        guard let trip, let leg = interpolator.leg, let route = routes[leg] else { return }
        updatesSinceFocus = 0
        let coordinates: [Coordinate]
        switch status {
        case .driverEnRoute, .driverArriving, .onTrip:
            coordinates = route.remaining(after: progress)
        case .driverArrived:
            coordinates = [trip.pickup.coordinate]
        case .completed:
            coordinates = [trip.dropoff.coordinate]
        case .cancelled:
            coordinates = [route.pose(at: progress).coordinate, trip.pickup.coordinate]
        }
        focusCounter += 1
        cameraFocus = CameraFocus(id: focusCounter, coordinates: coordinates)
    }

    private func showBanner(title: String, message: String) {
        banner = Banner(title: title, message: message)
        bannerDismissal = Just(())
            .delay(for: .seconds(bannerDuration), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.banner = nil }
            }
    }
}
