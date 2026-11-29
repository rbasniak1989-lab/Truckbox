package br.com.truckbox.multimedia.next

import br.com.truckbox.multimedia.next.domain.*
import org.junit.Assert.*
import org.junit.Test

class RouteMapTest {
    private val points = listOf(RoutePosition(-24.0, -52.0), RoutePosition(-24.0, -51.0), RoutePosition(-24.0, -50.0))
    private val route = JourneyRoute("route", "trip", 2, 200_000.0, points, emptyList(), null)

    @Test fun splitsOnSegmentAndIncludesPriorObservedTrack() {
        val prior = listOf(RoutePosition(-24.1, -52.1), points.first())
        val lines = route.copy(remainingM = 150_000.0, driven = listOf(prior)).mapLines()
        assertEquals(prior, lines.traveled.first())
        val cut = lines.remaining.first()
        assertEquals(-51.5, cut.longitude, 1e-8)
        assertEquals(cut, lines.traveled.last().last())
        assertEquals(points.last(), lines.remaining.last())
    }

    @Test fun noUnverifiedProgressAndCompletedRouteIsGray() {
        assertEquals(points, route.mapLines().remaining)
        assertTrue(route.mapLines().traveled.isEmpty())
        val completed = route.copy(remainingM = 0.0).mapLines()
        assertTrue(completed.remaining.isEmpty())
        assertEquals(points, completed.traveled.single())
    }

    @Test fun customStylesRequireHttpsAndZoomFollowsSpeed() {
        assertTrue(validMapStyle(MapStyles.DEFAULT_NIGHT))
        assertFalse(validMapStyle("http://example.invalid/style.json"))
        assertFalse(validMapStyle("https://login:password@example.invalid/style.json"))
        assertTrue(followZoom(20.0) > followZoom(65.0))
        assertTrue(followZoom(65.0) > followZoom(90.0))
    }
}
