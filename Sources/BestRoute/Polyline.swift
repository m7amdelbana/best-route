import Foundation

/// Google's encoded polyline format, with five decimal places.
public enum Polyline {
    private static let precision = 1e5

    /// Encodes the coordinates, leaving out invalid ones.
    public static func encode(_ coordinates: [Coordinate]) -> String {
        var output: [UInt8] = []
        var previousLatitude = 0
        var previousLongitude = 0
        for coordinate in coordinates where coordinate.isValid {
            let latitude = Int((coordinate.latitude * precision).rounded())
            let longitude = Int((coordinate.longitude * precision).rounded())
            append(latitude - previousLatitude, to: &output)
            append(longitude - previousLongitude, to: &output)
            previousLatitude = latitude
            previousLongitude = longitude
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Decodes a polyline, stopping before the first value that is malformed or out of range.
    public static func decode(_ encoded: String) -> [Coordinate] {
        var bytes = encoded.utf8.makeIterator()
        var coordinates: [Coordinate] = []
        var latitude = 0
        var longitude = 0
        while let latitudeChange = nextValue(from: &bytes), let longitudeChange = nextValue(from: &bytes) {
            latitude += latitudeChange
            longitude += longitudeChange
            let coordinate = Coordinate(latitude: Double(latitude) / precision, longitude: Double(longitude) / precision)
            guard coordinate.isValid else { break }
            coordinates.append(coordinate)
        }
        return coordinates
    }

    private static func append(_ value: Int, to output: inout [UInt8]) {
        var rest = value < 0 ? ~(value << 1) : value << 1
        while rest >= 0x20 {
            output.append(UInt8(0x20 | (rest & 0x1f)) + 63)
            rest >>= 5
        }
        output.append(UInt8(rest) + 63)
    }

    private static func nextValue(from bytes: inout String.UTF8View.Iterator) -> Int? {
        var result = 0
        var shift = 0
        while shift < 60, let byte = bytes.next() {
            let chunk = Int(byte) - 63
            guard (0..<64).contains(chunk) else { return nil }
            result |= (chunk & 0x1f) << shift
            shift += 5
            if chunk < 0x20 {
                return result & 1 == 0 ? result >> 1 : ~(result >> 1)
            }
        }
        return nil
    }
}
