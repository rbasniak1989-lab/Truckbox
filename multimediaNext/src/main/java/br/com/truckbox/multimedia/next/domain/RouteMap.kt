package br.com.truckbox.multimedia.next.domain

import java.net.URI
import kotlin.math.cos
import kotlin.math.hypot

data class MapStyles(val day: String = DEFAULT_DAY, val night: String = DEFAULT_NIGHT) {
    companion object {
        const val DEFAULT_DAY = "https://tiles.openfreemap.org/styles/liberty"
        const val DEFAULT_NIGHT = "https://tiles.openfreemap.org/styles/dark"
    }
}

fun validMapStyle(value: String): Boolean = value.length in 1..512 && runCatching {
    val uri = URI(value)
    uri.scheme == "https" && uri.host != null && uri.userInfo == null && uri.fragment == null
}.getOrDefault(false)

internal data class RouteLines(
    val remaining: List<RoutePosition>,
    val traveled: List<List<RoutePosition>>,
)

internal fun JourneyRoute.mapLines(): RouteLines {
    val fraction = remainingM?.let { ((distanceM - it) / distanceM).coerceIn(0.0, 1.0) }
    if (fraction == null || fraction == 0.0) return RouteLines(points, driven)
    if (fraction == 1.0) return RouteLines(emptyList(), driven + listOf(points))

    val lengths = points.zipWithNext { a, b ->
        val latitude = Math.toRadians((a.latitude + b.latitude) / 2)
        hypot(b.latitude - a.latitude, (b.longitude - a.longitude) * cos(latitude))
    }
    var distanceToCut = lengths.sum() * fraction
    for ((index, length) in lengths.withIndex()) {
        if (length <= 0.0) continue
        if (distanceToCut <= length) {
            val a = points[index]
            val b = points[index + 1]
            val t = distanceToCut / length
            val cut = RoutePosition(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t)
            return RouteLines(listOf(cut) + points.drop(index + 1), driven + listOf(points.take(index + 1) + cut))
        }
        distanceToCut -= length
    }
    return RouteLines(points, driven)
}

internal fun followZoom(speedKmh: Double?): Double = when {
    speedKmh == null || speedKmh < 25.0 -> 16.0
    speedKmh < 55.0 -> 15.0
    speedKmh < 85.0 -> 14.0
    else -> 13.0
}
