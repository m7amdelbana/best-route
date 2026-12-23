package io.github.m7amdelbana.bestroute

import org.junit.Assert.assertEquals
import org.junit.Test

class PolylineTest {
    private val example = listOf(Coordinate(38.5, -120.2), Coordinate(40.7, -120.95), Coordinate(43.252, -126.453))
    private val encodedExample = "_p~iF~ps|U_ulLnnqC_mqNvxq`@"

    @Test
    fun encodesGooglesExample() {
        assertEquals(encodedExample, Polyline.encode(example))
    }

    @Test
    fun decodesGooglesExample() {
        assertEquals(example, Polyline.decode(encodedExample))
    }

    @Test
    fun roundTripKeepsFiveDecimals() {
        val points = listOf(Coordinate(0.0, 0.0), Coordinate(-33.86785, 151.20732), Coordinate(64.1, -21.9), Coordinate(30.044419, 31.235711))
        val decoded = Polyline.decode(Polyline.encode(points))
        assertEquals(points.size, decoded.size)
        for ((original, copy) in points.zip(decoded)) {
            assertEquals(original.latitude, copy.latitude, 0.000006)
            assertEquals(original.longitude, copy.longitude, 0.000006)
        }
    }

    @Test
    fun roundsHalvesAwayFromZero() {
        assertEquals("ngjjAogjjA", Polyline.encode(listOf(Coordinate(-12.345675, 12.345675))))
    }

    @Test
    fun encodeLeavesOutInvalidCoordinates() {
        val points = listOf(example[0], Coordinate(Double.NaN, 0.0), example[1], Coordinate(91.0, 0.0), example[2])
        assertEquals(encodedExample, Polyline.encode(points))
    }

    @Test
    fun decodeStopsAtTheLastWholePoint() {
        assertEquals(emptyList<Coordinate>(), Polyline.decode(""))
        assertEquals(listOf(example[0]), Polyline.decode("_p~iF~ps|U_"))
        assertEquals(listOf(example[0]), Polyline.decode("_p~iF~ps|U\u007f"))
    }

    @Test
    fun decodeStopsAtCoordinatesOutOfRange() {
        val hugeValue = "~~~~~~~~~~~^"
        assertEquals(emptyList<Coordinate>(), Polyline.decode(hugeValue.repeat(40)))
        assertEquals(listOf(example[0]), Polyline.decode("_p~iF~ps|U" + hugeValue.repeat(2)))
    }

    @Test
    fun routesEncodeTheirCoordinates() {
        assertEquals(encodedExample, Route(1, 1, example).encodedPolyline)
    }

    @Test
    fun fixturePathsSurviveARoundTrip() {
        val paths = Fixtures.json("ranking.json").getJSONObject("paths")
        assertEquals(listOf(21, 41, 27, 25), listOf("P", "P2", "Q", "R").map { Fixtures.path(it).size })
        for (name in paths.keys()) {
            val encoded = paths.getString(name)
            assertEquals(name, encoded, Polyline.encode(Polyline.decode(encoded)))
        }
    }
}
