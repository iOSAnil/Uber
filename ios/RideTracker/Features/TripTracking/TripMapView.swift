import MapKit
import RideTrackingCore
import SwiftUI

/// Apple Maps layer: remaining route, pickup/destination pins and the live
/// vehicle. Pure rendering of view-model state plus camera management.
struct TripMapView: View {
    @ObservedObject var viewModel: TripTrackingViewModel
    /// Share of the screen height covered by the bottom sheet, so framing
    /// keeps the route in the visible part of the map.
    let bottomObstruction: CGFloat
    @Binding var isFollowing: Bool

    @State private var position: MapCameraPosition = .automatic
    @State private var cameraHeading: CLLocationDirection = 0

    var body: some View {
        GeometryReader { proxy in
            Map(position: $position, interactionModes: [.pan, .zoom, .rotate]) {
                if viewModel.remainingRoute.count > 1 {
                    MapPolyline(coordinates: viewModel.remainingRoute.map(\.cl))
                        .stroke(Theme.Palette.route, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveRoads) // keep flyovers from hiding the route
                }

                if let trip = viewModel.trip {
                    if viewModel.status.isBeforePickup || viewModel.status == .cancelled {
                        Annotation("Pick-up spot", coordinate: trip.pickup.coordinate.cl, anchor: .center) {
                            PickupMarker()
                        }
                        .annotationTitles(.hidden)
                    } else {
                        Annotation("Destination", coordinate: trip.dropoff.coordinate.cl, anchor: .center) {
                            DestinationMarker()
                        }
                        .annotationTitles(.hidden)
                    }
                }

                if let vehicle = viewModel.vehicle, viewModel.status != .completed {
                    Annotation("Driver", coordinate: vehicle.coordinate.cl, anchor: .center) {
                        VehicleMarker(heading: vehicle.heading - cameraHeading)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { context in
                cameraHeading = context.camera.heading
            }
            // Any manual pan stops auto-follow until the user taps "re-center".
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in
                if isFollowing { isFollowing = false }
            })
            .onChange(of: viewModel.cameraFocus) { _, focus in
                frame(focus, in: proxy.size, animated: true)
            }
            .onChange(of: isFollowing) { _, following in
                if following { frame(viewModel.cameraFocus, in: proxy.size, animated: true) }
            }
            .onChange(of: bottomObstruction) { _, _ in
                frame(viewModel.cameraFocus, in: proxy.size, animated: true)
            }
        }
    }

    private func frame(_ focus: TripTrackingViewModel.CameraFocus?, in size: CGSize, animated: Bool) {
        guard isFollowing, let focus, !focus.coordinates.isEmpty, size.height > 0 else { return }
        let rect = CameraFraming.rect(fitting: focus.coordinates, viewSize: size,
                                      insets: EdgeInsets(top: 130, leading: 48, bottom: size.height * bottomObstruction + 40, trailing: 48))
        withAnimation(animated ? .easeInOut(duration: 0.8) : nil) {
            position = .rect(rect)
        }
    }
}

/// Computes a camera rect so that `coordinates` land inside the unobstructed
/// part of the map (between the top controls and the bottom sheet).
enum CameraFraming {
    static let minimumSpanMeters: Double = 450

    static func rect(fitting coordinates: [Coordinate], viewSize: CGSize, insets: EdgeInsets) -> MKMapRect {
        let points = coordinates.map { MKMapPoint($0.cl) }
        var content = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }

        // Never zoom in further than a few street blocks.
        let minSpan = MKMapPointsPerMeterAtLatitude(coordinates[0].latitude) * minimumSpanMeters
        if content.width < minSpan { content = content.insetBy(dx: -(minSpan - content.width) / 2, dy: 0) }
        if content.height < minSpan { content = content.insetBy(dx: 0, dy: -(minSpan - content.height) / 2) }

        let visibleWidth = max(1, viewSize.width - insets.leading - insets.trailing)
        let visibleHeight = max(1, viewSize.height - insets.top - insets.bottom)
        // Map points per screen point needed to fit the content in the visible area.
        let scale = max(content.width / visibleWidth, content.height / visibleHeight)

        let width = viewSize.width * scale
        let height = viewSize.height * scale
        let x = content.midX - (insets.leading + visibleWidth / 2) * scale
        let y = content.midY - (insets.top + visibleHeight / 2) * scale
        return MKMapRect(x: x, y: y, width: width, height: height)
    }
}

extension Coordinate {
    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
