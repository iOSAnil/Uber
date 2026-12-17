import Combine
import XCTest
@testable import RideTrackingCore

private final class FakeTripService: TripServicing {
    let trip = PassthroughSubject<Trip, Error>()
    let updates = PassthroughSubject<TripUpdate, Error>()
    let state = CurrentValueSubject<ConnectionState, Never>(.connected)
    var cancelledIDs: [String] = []

    func startDemoTrip() -> AnyPublisher<Trip, Error> { trip.eraseToAnyPublisher() }
    func cancelTrip(id: String) -> AnyPublisher<Void, Error> {
        cancelledIDs.append(id)
        return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
    }
    func tripUpdates(tripId: String) -> AnyPublisher<TripUpdate, Error> { updates.eraseToAnyPublisher() }
    var connectionState: AnyPublisher<ConnectionState, Never> { state.eraseToAnyPublisher() }
}

@MainActor
final class TripTrackingViewModelTests: XCTestCase {
    private var service: FakeTripService!
    private var ticks: PassthroughSubject<Date, Never>!
    private var clock = Date(timeIntervalSince1970: 1_000)
    private var viewModel: TripTrackingViewModel!

    // A straight 1.1 km road heading east.
    private let road = [Coordinate(latitude: 12.84, longitude: 77.650), Coordinate(latitude: 12.84, longitude: 77.660)]

    override func setUp() async throws {
        service = FakeTripService()
        ticks = PassthroughSubject()
        viewModel = TripTrackingViewModel(service: service, now: { [unowned self] in clock },
                                          frameTicks: ticks.eraseToAnyPublisher())
    }

    private func makeTrip() -> Trip {
        let encoded = Self.encode(road)
        let place = Place(name: "Infosys Avenue", address: "", coordinate: road[1])
        return Trip(id: "t1", pin: "9917", status: .driverEnRoute, paymentMethod: "Cash",
                    pickup: place, dropoff: Place(name: "Tech Park", address: "", coordinate: road[1]),
                    driver: Driver(id: "d", name: "Ravi Kumar", rating: 4.87, totalTrips: 1670, phoneMasked: ""),
                    vehicle: Vehicle(plate: "KA01", makeModel: "Bajaj RE", color: "Green", category: "AUTO"),
                    pickupRoute: encoded, dropoffRoute: encoded, latestUpdate: nil)
    }

    private func update(_ seq: Int, _ status: TripStatus = .driverEnRoute, leg: RouteLeg = .toPickup,
                        progress: Double, eta: Int = 300, message: String? = nil) -> TripUpdate {
        TripUpdate(tripId: "t1", sequence: seq, status: status, leg: leg,
                   driverLocation: DriverLocation(latitude: 0, longitude: 0, heading: 0),
                   routeProgressMeters: progress, remainingDistanceMeters: 0, etaSeconds: eta,
                   occurredAt: clock, message: message)
    }

    private func startTracking() async {
        viewModel.start()
        service.trip.send(makeTrip())
        await Task.yield()
        await drainMain()
    }

    private func drainMain() async {
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
    }

    func testStartLoadsTripAndBeginsTracking() async {
        XCTAssertEqual(viewModel.loadState, .idle)
        await startTracking()
        XCTAssertEqual(viewModel.loadState, .tracking)
        XCTAssertEqual(viewModel.trip?.pin, "9917")
    }

    func testStartFailureIsSurfaced() async {
        viewModel.start()
        service.trip.send(completion: .failure(URLError(.notConnectedToInternet)))
        await drainMain()
        guard case .failed = viewModel.loadState else { return XCTFail("expected failure") }
    }

    func testStaleAndDuplicateUpdatesAreIgnored() async {
        await startTracking()
        viewModel.apply(update(5, progress: 500, eta: 100))
        viewModel.apply(update(4, .driverArriving, progress: 900, eta: 10))
        viewModel.apply(update(5, .driverArriving, progress: 900, eta: 10))
        XCTAssertEqual(viewModel.status, .driverEnRoute)
        XCTAssertEqual(viewModel.etaSeconds, 100)
    }

    func testVehicleAnimatesAlongRouteBetweenSamplesAndRouteIsTrimmed() async {
        await startTracking()
        viewModel.apply(update(1, progress: 0))
        let start = try! XCTUnwrap(viewModel.vehicle).coordinate
        XCTAssertEqual(start, road[0])
        XCTAssertEqual(viewModel.remainingRoute.count, 2)

        clock = clock.addingTimeInterval(0.5)
        viewModel.apply(update(2, progress: 200))
        ticks.send(clock.addingTimeInterval(0.25)) // halfway through the tween
        let mid = try! XCTUnwrap(viewModel.vehicle)
        let route = RouteGeometry(coordinates: road)
        XCTAssertEqual(mid.coordinate.longitude, route.pose(at: 100).coordinate.longitude, accuracy: 1e-7)
        XCTAssertEqual(mid.heading, 90, accuracy: 0.5)
        XCTAssertEqual(viewModel.remainingRoute.first, mid.coordinate)
    }

    func testStatusDrivesHeadlineAndBanner() async {
        await startTracking()
        viewModel.apply(update(1, progress: 0, eta: 125))
        XCTAssertEqual(viewModel.headline, "Pick-up in 3 min")
        XCTAssertEqual(viewModel.tripDetail, "Meet at your pick-up spot on Infosys Avenue")

        viewModel.apply(update(2, .driverArriving, progress: 1000, eta: 20, message: "Ravi is arriving soon"))
        XCTAssertEqual(viewModel.headline, "RAVI is arriving now")
        XCTAssertEqual(viewModel.banner?.title, "Your driver is arriving")

        viewModel.apply(update(3, .onTrip, leg: .toDropoff, progress: 0))
        XCTAssertEqual(viewModel.tripDetail, "Heading to Tech Park")
        XCTAssertEqual(viewModel.currentLeg, .toDropoff)
    }

    func testCameraRefocusesOnStatusChange() async {
        await startTracking()
        viewModel.apply(update(1, progress: 0))
        let first = viewModel.cameraFocus?.id
        viewModel.apply(update(2, progress: 10))
        XCTAssertEqual(viewModel.cameraFocus?.id, first, "no refocus on every tick")
        viewModel.apply(update(3, .driverArrived, progress: 1000, eta: 0))
        XCTAssertNotEqual(viewModel.cameraFocus?.id, first)
        XCTAssertEqual(viewModel.cameraFocus?.coordinates, [road[1]])
    }

    func testCancelGoesThroughService() async {
        await startTracking()
        viewModel.cancelTrip()
        XCTAssertEqual(service.cancelledIDs, ["t1"])
    }

    // Small encoder for fixtures (the app only ever decodes).
    static func encode(_ coords: [Coordinate]) -> String {
        var out = "", pLat = 0, pLng = 0
        for c in coords {
            let lat = Int((c.latitude * 1e5).rounded()), lng = Int((c.longitude * 1e5).rounded())
            for delta in [lat - pLat, lng - pLng] {
                var v = delta < 0 ? ~(delta << 1) : delta << 1
                while v >= 0x20 { out.append(Character(UnicodeScalar(UInt8((0x20 | (v & 0x1F)) + 63)))); v >>= 5 }
                out.append(Character(UnicodeScalar(UInt8(v + 63))))
            }
            pLat = lat; pLng = lng
        }
        return out
    }
}
