package io.github.m7amdelbana.bestroute

import kotlin.math.abs
import kotlin.math.roundToLong

/** Google's encoded polyline format, with five decimal places. */
public object Polyline {
    private const val PRECISION = 1e5

    /** Encodes the coordinates, leaving out invalid ones. */
    @JvmStatic
    public fun encode(coordinates: List<Coordinate>): String = buildString {
        var previousLatitude = 0L
        var previousLongitude = 0L
        for (coordinate in coordinates) {
            if (!coordinate.isValid) continue
            val latitude = scaled(coordinate.latitude)
            val longitude = scaled(coordinate.longitude)
            appendValue(latitude - previousLatitude)
            appendValue(longitude - previousLongitude)
            previousLatitude = latitude
            previousLongitude = longitude
        }
    }

    /** Decodes a polyline, stopping before the first value that is malformed or out of range. */
    @JvmStatic
    public fun decode(encoded: String): List<Coordinate> {
        var index = 0
        fun nextValue(): Long? {
            var result = 0L
            var shift = 0
            while (index < encoded.length && shift < 60) {
                val chunk = encoded[index++].code - 63
                if (chunk !in 0..63) return null
                result = result or ((chunk and 0x1f).toLong() shl shift)
                shift += 5
                if (chunk < 0x20) return if (result and 1L == 0L) result shr 1 else (result shr 1).inv()
            }
            return null
        }

        val coordinates = ArrayList<Coordinate>()
        var latitude = 0L
        var longitude = 0L
        while (index < encoded.length) {
            latitude += nextValue() ?: break
            longitude += nextValue() ?: break
            val coordinate = Coordinate(latitude / PRECISION, longitude / PRECISION)
            if (!coordinate.isValid) break
            coordinates += coordinate
        }
        return coordinates
    }

    private fun scaled(degrees: Double): Long {
        val magnitude = abs(degrees * PRECISION).roundToLong()
        return if (degrees < 0) -magnitude else magnitude
    }

    private fun StringBuilder.appendValue(value: Long) {
        var rest = if (value < 0) (value shl 1).inv() else value shl 1
        while (rest >= 0x20) {
            append(((0x20L or (rest and 0x1f)) + 63).toInt().toChar())
            rest = rest shr 5
        }
        append((rest + 63).toInt().toChar())
    }
}
