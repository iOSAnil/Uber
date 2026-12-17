import XCTest
@testable import RideTrackingCore

final class GeometryTests: XCTestCase {
    func testDecodesGoogleReferencePolyline() {
        let coords = PolylineCodec.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(coords, [
            Coordinate(latitude: 38.5, longitude: -120.2),
            Coordinate(latitude: 40.7, longitude: -120.95),
            Coordinate(latitude: 43.252, longitude: -126.453),
        ])
    }

    func testTruncatedPolylineDoesNotCrash() {
        XCTAssertEqual(PolylineCodec.decode("_p~iF~ps|U_ulL").count, 1)
    }

    func testPoseInterpolatesAlongRouteAndClamps() {
        let route = RouteGeometry(coordinates: [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0, longitude: 0.01),   // east
            Coordinate(latitude: 0.01, longitude: 0.01), // then north
        ])
        let firstLeg = Geo.distance(route.coordinates[0], route.coordinates[1])

        let mid = route.pose(at: firstLeg / 2)
        XCTAssertEqual(mid.coordinate.longitude, 0.005, accuracy: 1e-9)
        XCTAssertEqual(mid.heading, 90, accuracy: 0.01)

        let afterCorner = route.pose(at: firstLeg + 10)
        XCTAssertEqual(afterCorner.heading, 0, accuracy: 0.01)

        XCTAssertEqual(route.pose(at: -50).coordinate, route.start)
        XCTAssertEqual(route.pose(at: route.length * 2).coordinate, route.end)
    }

    func testRemainingRouteStartsAtVehicleAndKeepsUpcomingVertices() {
        let route = RouteGeometry(coordinates: [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0, longitude: 0.01),
            Coordinate(latitude: 0.01, longitude: 0.01),
        ])
        let firstLeg = Geo.distance(route.coordinates[0], route.coordinates[1])
        let remaining = route.remaining(after: firstLeg / 2)

        XCTAssertEqual(remaining.count, 3)
        XCTAssertEqual(remaining[0], route.pose(at: firstLeg / 2).coordinate)
        XCTAssertEqual(remaining.last, route.end)
        XCTAssertEqual(route.remaining(after: 0), route.coordinates)
        XCTAssertEqual(route.remaining(after: route.length + 1), [route.end])
    }

    func testZeroLengthSegmentsKeepPreviousHeading() {
        let route = RouteGeometry(coordinates: [
            Coordinate(latitude: 0, longitude: 0),
            Coordinate(latitude: 0, longitude: 0.01),
            Coordinate(latitude: 0, longitude: 0.01),
        ])
        XCTAssertEqual(route.pose(at: route.length).heading, 90, accuracy: 0.01)
    }
}

final class ProgressInterpolatorTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testFirstSampleJumpsThenTweensOverSampleGap() {
        var interpolator = ProgressInterpolator()
        interpolator.push(progress: 100, leg: .toPickup, at: t0)
        XCTAssertEqual(interpolator.value(at: t0), 100)
        XCTAssertTrue(interpolator.isSettled(at: t0))

        let t1 = t0.addingTimeInterval(0.5)
        interpolator.push(progress: 200, leg: .toPickup, at: t1)
        XCTAssertEqual(interpolator.value(at: t1), 100)
        XCTAssertEqual(interpolator.value(at: t1.addingTimeInterval(0.25)), 150, accuracy: 1e-9)
        XCTAssertEqual(interpolator.value(at: t1.addingTimeInterval(5)), 200)
        XCTAssertFalse(interpolator.isSettled(at: t1.addingTimeInterval(0.25)))
    }

    func testNeverMovesBackwards() {
        var interpolator = ProgressInterpolator()
        interpolator.push(progress: 300, leg: .toPickup, at: t0)
        interpolator.push(progress: 250, leg: .toPickup, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(interpolator.value(at: t0.addingTimeInterval(2)), 300)
    }

    func testLegChangeJumps() {
        var interpolator = ProgressInterpolator()
        interpolator.push(progress: 2_000, leg: .toPickup, at: t0)
        interpolator.push(progress: 0, leg: .toDropoff, at: t0.addingTimeInterval(0.5))
        XCTAssertEqual(interpolator.value(at: t0.addingTimeInterval(0.5)), 0)
        XCTAssertEqual(interpolator.leg, .toDropoff)
    }
}

final class TripPresenterTests: XCTestCase {
    let presenter = TripPresenter(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "Asia/Kolkata")!)

    func testHeadlines() {
        let now = Date(timeIntervalSince1970: 1_797_478_920) // 2026-12-17 03:42 UTC = 09:12 IST
        XCTAssertEqual(presenter.headline(status: .driverEnRoute, driverName: "Ravi Kumar", etaSeconds: 61, now: now), "Pick-up in 2 min")
        XCTAssertEqual(presenter.headline(status: .driverEnRoute, driverName: "Ravi Kumar", etaSeconds: 5, now: now), "Pick-up in 1 min")
        XCTAssertEqual(presenter.headline(status: .driverArriving, driverName: "Ravi Kumar", etaSeconds: 30, now: now), "RAVI is arriving now")
        XCTAssertEqual(presenter.headline(status: .driverArrived, driverName: "Ravi Kumar", etaSeconds: 0, now: now), "RAVI has arrived")
        // Foundation separates "AM" with a narrow no-break space (U+202F).
        let dropOff = presenter.headline(status: .onTrip, driverName: "Ravi Kumar", etaSeconds: 40 * 60, now: now)
        XCTAssertEqual(dropOff.replacingOccurrences(of: "\u{202F}", with: " "), "Drop-off at 9:52 AM")
    }
}
