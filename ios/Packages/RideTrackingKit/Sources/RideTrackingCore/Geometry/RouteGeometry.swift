import Foundation

/// Spherical-earth helpers. Accurate to well under a metre at city scale.
public enum Geo {
    static let earthRadius = 6_371_000.0

    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.latitude.radians, lat2 = b.latitude.radians
        let dLat = lat2 - lat1, dLon = (b.longitude - a.longitude).radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from `a` to `b`, degrees clockwise from north in [0, 360).
    public static func bearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        let lat1 = a.latitude.radians, lat2 = b.latitude.radians
        let dLon = (b.longitude - a.longitude).radians
        let x = sin(dLon) * cos(lat2)
        let y = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(x, y).degrees + 360).truncatingRemainder(dividingBy: 360)
    }
}

/// A route with precomputed cumulative distances.
///
/// The server reports *how far along the route* the driver is. Placing the
/// marker by distance along the route (rather than tweening raw lat/lng)
/// keeps it on the road around corners and makes trimming the
/// already-travelled part of the line trivial.
public struct RouteGeometry: Hashable, Sendable {
    public let coordinates: [Coordinate]
    private let cumulative: [Double]

    public init(coordinates: [Coordinate]) {
        precondition(coordinates.count >= 2, "A route needs at least two points")
        self.coordinates = coordinates
        var acc: [Double] = [0]
        acc.reserveCapacity(coordinates.count)
        for i in 1..<coordinates.count {
            acc.append(acc[i - 1] + Geo.distance(coordinates[i - 1], coordinates[i]))
        }
        cumulative = acc
    }

    public init?(encodedPolyline: String) {
        let coords = PolylineCodec.decode(encodedPolyline)
        guard coords.count >= 2 else { return nil }
        self.init(coordinates: coords)
    }

    public var length: Double { cumulative[cumulative.count - 1] }
    public var start: Coordinate { coordinates[0] }
    public var end: Coordinate { coordinates[coordinates.count - 1] }

    public struct Pose: Hashable, Sendable {
        public let coordinate: Coordinate
        public let heading: Double
    }

    public func pose(at distance: Double) -> Pose {
        let i = segmentIndex(containing: distance)
        let d = min(max(distance, 0), length)
        let a = coordinates[i], b = coordinates[i + 1]
        let segment = cumulative[i + 1] - cumulative[i]
        let t = segment > 0 ? (d - cumulative[i]) / segment : 0
        let point = Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * t,
                               longitude: a.longitude + (b.longitude - a.longitude) * t)
        return Pose(coordinate: point, heading: heading(near: i))
    }

    /// The part of the route still ahead of `distance`, starting exactly at the
    /// vehicle's position so the drawn line never detaches from the marker.
    public func remaining(after distance: Double) -> [Coordinate] {
        guard distance > 0 else { return coordinates }
        guard distance < length else { return [end] }
        let i = segmentIndex(containing: distance)
        return [pose(at: distance).coordinate] + coordinates[(i + 1)...]
    }

    /// Binary search for the segment [i, i+1] containing `distance`.
    private func segmentIndex(containing distance: Double) -> Int {
        var lo = 0, hi = cumulative.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if cumulative[mid] <= distance { lo = mid } else { hi = mid - 1 }
        }
        return min(lo, coordinates.count - 2)
    }

    private func heading(near index: Int) -> Double {
        // Skip zero-length segments so the heading never snaps back to north.
        for j in index..<(coordinates.count - 1) where coordinates[j] != coordinates[j + 1] {
            return Geo.bearing(coordinates[j], coordinates[j + 1])
        }
        for j in stride(from: index, through: 1, by: -1) where coordinates[j - 1] != coordinates[j] {
            return Geo.bearing(coordinates[j - 1], coordinates[j])
        }
        return 0
    }
}

/// Google's encoded polyline algorithm. Routes arrive this way because it is
/// ~8x smaller than an array of coordinate objects.
public enum PolylineCodec {
    public static func decode(_ encoded: String, precision: Double = 1e5) -> [Coordinate] {
        let bytes = Array(encoded.utf8)
        var coords: [Coordinate] = []
        var index = 0, lat = 0, lng = 0

        func nextDelta() -> Int? {
            var result = 0, shift = 0
            while index < bytes.count {
                let b = Int(bytes[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : (result >> 1) }
            }
            return nil // truncated input
        }

        while index < bytes.count {
            guard let dLat = nextDelta(), let dLng = nextDelta() else { break }
            lat += dLat
            lng += dLng
            coords.append(Coordinate(latitude: Double(lat) / precision, longitude: Double(lng) / precision))
        }
        return coords
    }
}

private extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
