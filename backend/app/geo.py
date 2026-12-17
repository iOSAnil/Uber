"""Pure geometry helpers: distances, bearings, polyline walking and encoding.

Everything here is side-effect free so it can be unit tested in isolation.
"""
from __future__ import annotations

import math
from bisect import bisect_right
from dataclasses import dataclass
from typing import List, Sequence, Tuple

EARTH_RADIUS_M = 6_371_000.0

LatLng = Tuple[float, float]


@dataclass(frozen=True)
class RoutePoint:
    latitude: float
    longitude: float
    heading: float  # degrees clockwise from true north


def haversine_m(a: LatLng, b: LatLng) -> float:
    lat1, lon1 = map(math.radians, a)
    lat2, lon2 = map(math.radians, b)
    dlat, dlon = lat2 - lat1, lon2 - lon1
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(math.sqrt(h))


def bearing_deg(a: LatLng, b: LatLng) -> float:
    lat1, lon1 = map(math.radians, a)
    lat2, lon2 = map(math.radians, b)
    dlon = lon2 - lon1
    x = math.sin(dlon) * math.cos(lat2)
    y = math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dlon)
    return (math.degrees(math.atan2(x, y)) + 360.0) % 360.0


class Polyline:
    """A route with precomputed cumulative distances, so that we can ask
    "where is the vehicle after travelling N metres?" in O(log n)."""

    def __init__(self, points: Sequence[LatLng]):
        if len(points) < 2:
            raise ValueError("A polyline needs at least two points")
        self.points: List[LatLng] = list(points)
        self.cumulative: List[float] = [0.0]
        for prev, cur in zip(self.points, self.points[1:]):
            self.cumulative.append(self.cumulative[-1] + haversine_m(prev, cur))

    @property
    def length_m(self) -> float:
        return self.cumulative[-1]

    def point_at(self, distance_m: float) -> RoutePoint:
        d = min(max(distance_m, 0.0), self.length_m)
        # Index of the segment that contains `d`.
        i = min(bisect_right(self.cumulative, d) - 1, len(self.points) - 2)
        start, end = self.points[i], self.points[i + 1]
        seg_len = self.cumulative[i + 1] - self.cumulative[i]
        t = 0.0 if seg_len == 0 else (d - self.cumulative[i]) / seg_len
        lat = start[0] + (end[0] - start[0]) * t
        lng = start[1] + (end[1] - start[1]) * t
        return RoutePoint(lat, lng, self._heading_near(i))

    def _heading_near(self, i: int) -> float:
        # Skip zero-length segments so the heading never snaps to 0°.
        for j in range(i, len(self.points) - 1):
            if self.points[j] != self.points[j + 1]:
                return bearing_deg(self.points[j], self.points[j + 1])
        return 0.0


# --- Google encoded polyline (precision 5) ---------------------------------
# Sending ~500 coordinates as JSON objects is ~25 KB; encoded it's ~3 KB.

def encode_polyline(points: Sequence[LatLng], precision: int = 5) -> str:
    factor = 10 ** precision
    out: List[str] = []
    prev_lat = prev_lng = 0
    for lat, lng in points:
        ilat, ilng = round(lat * factor), round(lng * factor)
        for delta in (ilat - prev_lat, ilng - prev_lng):
            value = ~(delta << 1) if delta < 0 else (delta << 1)
            while value >= 0x20:
                out.append(chr((0x20 | (value & 0x1F)) + 63))
                value >>= 5
            out.append(chr(value + 63))
        prev_lat, prev_lng = ilat, ilng
    return "".join(out)


def decode_polyline(encoded: str, precision: int = 5) -> List[LatLng]:
    factor = 10 ** precision
    coords: List[LatLng] = []
    index = lat = lng = 0
    while index < len(encoded):
        deltas = []
        for _ in range(2):
            shift = result = 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            deltas.append(~(result >> 1) if result & 1 else result >> 1)
        lat += deltas[0]
        lng += deltas[1]
        coords.append((lat / factor, lng / factor))
    return coords
