package io.github.m7amdelbana.bestroute

import kotlin.math.abs

/** A WGS 84 position in degrees. */
public data class Coordinate(val latitude: Double, val longitude: Double) {
    /** Whether both values are finite and within ±90° latitude and ±180° longitude. */
    public val isValid: Boolean
        get() = latitude.isFinite() && longitude.isFinite() && abs(latitude) <= 90 && abs(longitude) <= 180
}
