import Foundation
import CoreLocation
import SwiftUI

/// Spherical-earth geometry helpers. Accurate to well under a metre over a day's walk.
enum Geo {
    static let earthRadius = 6_371_008.8

    static func rad(_ d: Double) -> Double { d * .pi / 180 }
    static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// Great-circle distance in metres.
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude)
        let dp = p2 - p1, dl = rad(b.longitude - a.longitude)
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadius * atan2(sqrt(h), sqrt(max(0, 1 - h)))
    }

    /// Initial bearing from a to b, degrees 0..<360 (true north).
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude), dl = rad(b.longitude - a.longitude)
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return normalise(deg(atan2(y, x)))
    }

    /// Point reached travelling `distance` metres from `a` on initial `bearing`.
    static func destination(_ a: CLLocationCoordinate2D, bearing: Double, distance: Double) -> CLLocationCoordinate2D {
        let d = distance / earthRadius, t = rad(bearing)
        let p1 = rad(a.latitude), l1 = rad(a.longitude)
        let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(t))
        let l2 = l1 + atan2(sin(t) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
        var lon = deg(l2)
        lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return CLLocationCoordinate2D(latitude: deg(p2), longitude: lon)
    }

    static func normalise(_ b: Double) -> Double {
        let r = b.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Signed smallest difference target - current, in -180...180.
    static func angleDiff(_ target: Double, _ current: Double) -> Double {
        var d = (target - current).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

struct Coord: Codable, Equatable {
    var lat: Double
    var lon: Double

    init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    init(_ c: CLLocationCoordinate2D) {
        lat = c.latitude
        lon = c.longitude
    }

    var cl: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// A straight (great-circle) line: a start point, an initial bearing and a length.
struct LineDef: Codable, Equatable {
    var start: Coord
    var bearing: Double
    var length: Double

    var end: Coord { Coord(point(at: length)) }

    func point(at d: Double) -> CLLocationCoordinate2D {
        Geo.destination(start.cl, bearing: bearing, distance: d)
    }

    /// Direction of the line at a distance along it.
    func localBearing(at d: Double) -> Double {
        Geo.bearing(point(at: d), point(at: d + 20))
    }

    /// Cross-track distance (positive = right of the line, looking along it)
    /// and along-track distance (negative = behind the start), both in metres.
    func position(_ p: CLLocationCoordinate2D) -> (xt: Double, along: Double) {
        let R = Geo.earthRadius
        let d13 = Geo.distance(start.cl, p) / R
        if d13 < 1e-9 { return (0, 0) }
        let t13 = Geo.rad(Geo.bearing(start.cl, p))
        let t12 = Geo.rad(bearing)
        let dxt = asin(max(-1, min(1, sin(d13) * sin(t13 - t12))))
        let c = max(-1, min(1, cos(d13) / max(1e-12, cos(dxt))))
        var at = acos(c) * R
        if cos(t13 - t12) < 0 { at = -at }
        return (dxt * R, at)
    }

    private var sampleDistances: [Double] {
        let n = max(2, min(400, Int(length / 100)))
        return (0...n).map { length * Double($0) / Double(n) }
    }

    func samples() -> [CLLocationCoordinate2D] {
        sampleDistances.map { point(at: $0) }
    }

    /// Polygon covering everything within `w` metres of the line.
    func band(_ w: Double) -> [CLLocationCoordinate2D] {
        var left: [CLLocationCoordinate2D] = []
        var right: [CLLocationCoordinate2D] = []
        for d in sampleDistances {
            let p = point(at: d)
            let b = localBearing(at: d)
            left.append(Geo.destination(p, bearing: b - 90, distance: w))
            right.append(Geo.destination(p, bearing: b + 90, distance: w))
        }
        return left + right.reversed()
    }
}

enum Grade: String {
    case platinum = "Platinum"
    case gold = "Gold"
    case silver = "Silver"
    case bronze = "Bronze"
    case over = "Over 100 m"

    static func from(_ metres: Double) -> Grade {
        if metres < 25 { return .platinum }
        if metres < 50 { return .gold }
        if metres < 75 { return .silver }
        if metres < 100 { return .bronze }
        return .over
    }

    var color: Color {
        switch self {
        case .platinum: return Color(red: 0.1, green: 0.65, blue: 0.75)
        case .gold: return Color(red: 0.85, green: 0.62, blue: 0.05)
        case .silver: return Color.gray
        case .bronze: return Color(red: 0.72, green: 0.42, blue: 0.2)
        case .over: return Color.red
        }
    }
}
