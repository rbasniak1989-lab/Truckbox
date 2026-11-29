package br.com.truckbox.multimedia.next.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.FitScreen
import androidx.compose.material.icons.outlined.MyLocation
import androidx.compose.material.icons.outlined.Navigation
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.foundation.clickable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import br.com.truckbox.multimedia.next.domain.CloudPosition
import br.com.truckbox.multimedia.next.domain.JourneyRoute
import br.com.truckbox.multimedia.next.domain.RouteLines
import br.com.truckbox.multimedia.next.domain.RoutePosition
import br.com.truckbox.multimedia.next.domain.followZoom
import br.com.truckbox.multimedia.next.domain.mapLines
import kotlinx.coroutines.delay
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.offline.OfflineManager
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.android.tile.TileOperation
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.LineString
import org.maplibre.geojson.Point

private const val CACHE_BYTES = 50L * 1024 * 1024
private const val ROUTE_SOURCE = "truckbox-navigation-route"
private const val VEHICLE_SOURCE = "truckbox-navigation-vehicle"
private const val BLUE = 0xFF227AF4.toInt()
private const val GRAY = 0xFF858B94.toInt()
private const val DESTINATION = 0xFFE96F13.toInt()
private var cacheInitialized = false

private fun mapCache(context: Context): OfflineManager {
    MapLibre.getInstance(context.applicationContext)
    return OfflineManager.getInstance(context.applicationContext).also {
        if (!cacheInitialized) {
            it.setMaximumAmbientCacheSize(CACHE_BYTES, null)
            cacheInitialized = true
        }
    }
}

internal fun clearCartographyCache(context: Context, onResult: (Boolean) -> Unit) {
    runCatching {
        mapCache(context).clearAmbientCache(object : OfflineManager.FileSourceCallback {
            override fun onSuccess() = onResult(true)
            override fun onError(message: String) = onResult(false)
        })
    }.onFailure { onResult(false) }
}

@Composable
internal fun CartographicJourneyMap(
    route: JourneyRoute?, position: CloudPosition?, styleUrl: String, fallback: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val native = remember(context) {
        runCatching { NativeJourneyMap(context) }.getOrNull()
    }
    if (native == null) {
        fallback()
        return
    }

    val lines = remember(route) { route?.mapLines() }
    var follow by remember { mutableStateOf(true) }
    var headingUp by remember { mutableStateOf(false) }
    var fullRoute by remember(route?.id, route?.revision) { mutableStateOf(false) }
    var manualZoom by remember { mutableStateOf<Double?>(null) }
    val activeRoute by rememberUpdatedState(route)
    DisposableEffect(native, lifecycle) {
        native.gesture = {
            follow = false
            fullRoute = false
        }
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> native.view.onStart()
                Lifecycle.Event.ON_RESUME -> native.view.onResume()
                Lifecycle.Event.ON_PAUSE -> native.view.onPause()
                Lifecycle.Event.ON_STOP -> native.view.onStop()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) native.view.onPause()
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) native.view.onStop()
            native.view.onDestroy()
        }
    }
    LaunchedEffect(native, styleUrl) {
        var retryDelay = 20_000L
        native.load(styleUrl)
        while (true) {
            delay(retryDelay)
            if (!native.ready) {
                native.load(styleUrl)
                retryDelay = (retryDelay * 2).coerceAtMost(120_000L)
            } else retryDelay = 20_000L
        }
    }
    LaunchedEffect(native, native.style, lines, route?.points?.lastOrNull()) {
        native.drawRoute(lines, activeRoute?.points?.lastOrNull())
    }
    LaunchedEffect(native, native.style, position) { native.drawPosition(position) }
    LaunchedEffect(native, native.style, route?.id, fullRoute, follow, position == null) {
        if (fullRoute || (follow && position == null)) native.fit(activeRoute)
    }
    LaunchedEffect(native, native.style, position, fullRoute, follow, headingUp, manualZoom) {
        if (!fullRoute && follow && position != null) native.follow(position, headingUp, manualZoom)
    }

    Box(Modifier.fillMaxSize()) {
        if (!native.ready) fallback()
        AndroidView(factory = { native.view }, modifier = Modifier.fillMaxSize().alpha(if (native.ready) 1f else 0f))
        if (native.ready && styleUrl.startsWith("https://tiles.openfreemap.org/")) {
            val links = LocalUriHandler.current
            Surface(modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 3.dp)
                .clickable { links.openUri("https://openfreemap.org/#attribution") }, color = Background) {
                Caption("© OpenFreeMap · © OpenMapTiles · © OpenStreetMap", Modifier.padding(horizontal = 5.dp, vertical = 2.dp))
            }
        }
        if (native.ready) Column(Modifier.align(Alignment.TopEnd).padding(8.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            FilledTonalIconButton(enabled = position != null, onClick = {
                fullRoute = false
                follow = true
                manualZoom = null
            }) { Icon(Icons.Outlined.MyLocation, "Centralizar no caminhão") }
            FilledTonalIconButton(enabled = route != null, onClick = {
                fullRoute = true
                follow = false
                native.fit(route)
            }) { Icon(Icons.Outlined.FitScreen, "Mostrar rota completa") }
            FilledTonalIconButton(onClick = {
                headingUp = !headingUp
                if (!follow) native.orient(if (headingUp) position?.headingDeg else null)
            }) { Icon(Icons.Outlined.Navigation, if (headingUp) "Orientar pelo norte" else "Orientar pelo deslocamento") }
            FilledTonalIconButton(onClick = {
                fullRoute = false
                manualZoom = native.zoom(1)
            }) { Icon(Icons.Outlined.Add, "Aproximar mapa") }
            FilledTonalIconButton(onClick = {
                fullRoute = false
                manualZoom = native.zoom(-1)
            }) { Icon(Icons.Outlined.Remove, "Afastar mapa") }
        }
    }
}

private class NativeJourneyMap(context: Context) {
    val view = run {
        mapCache(context)
        MapView(context, MapLibreMapOptions.createFromAttributes(context).textureMode(true).setPrefetchZoomDelta(0))
    }
    var ready by mutableStateOf(false)
        private set
    var style by mutableStateOf<Style?>(null)
        private set
    var gesture: () -> Unit = {}
    private var map: MapLibreMap? = null
    private var uri: String? = null
    private var generation = 0
    private var tilesFailed = false
    private var tileRendered = false

    init {
        view.onCreate(null)
        view.setMaximumFps(30)
        view.addOnDidFailLoadingMapListener {
            if (!tileRendered) ready = false
        }
        view.addOnTileActionListener { operation, _, _, _, _, _, _ ->
            if (operation == TileOperation.Error) tilesFailed = true
            if (operation == TileOperation.EndParse) tileRendered = true
        }
        view.addOnDidFinishRenderingFrameListener { fully, _, _ ->
            if (style != null && (tileRendered || (fully && !tilesFailed))) ready = true
        }
        view.getMapAsync { map ->
            this.map = map
            map.uiSettings.isAttributionEnabled = true
            map.uiSettings.isLogoEnabled = false
            map.uiSettings.isTiltGesturesEnabled = false
            map.uiSettings.isRotateGesturesEnabled = false
            map.uiSettings.isCompassEnabled = true
            map.addOnCameraMoveStartedListener { reason ->
                if (reason == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) gesture()
            }
            uri?.let(::load)
        }
    }

    fun load(styleUri: String) {
        uri = styleUri
        val targetMap = map ?: return
        val current = ++generation
        ready = false
        style = null
        tilesFailed = false
        tileRendered = false
        targetMap.setStyle(Style.Builder().fromUri(styleUri)) { loaded ->
            if (generation != current) return@setStyle
            loaded.addSource(GeoJsonSource(ROUTE_SOURCE))
            loaded.addSource(GeoJsonSource(VEHICLE_SOURCE))
            loaded.addLayer(line("traveled", GRAY, 4f))
            loaded.addLayer(line("remaining", BLUE, 5f))
            loaded.addLayer(CircleLayer("truckbox-destination", ROUTE_SOURCE)
                .withFilter(Expression.eq(Expression.get("kind"), "destination"))
                .withProperties(circleColor(DESTINATION), circleRadius(7f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2f)))
            loaded.addLayer(CircleLayer("truckbox-position", VEHICLE_SOURCE)
                .withFilter(Expression.eq(Expression.get("kind"), "fix"))
                .withProperties(circleColor(BLUE), circleRadius(7f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2f)))
            loaded.addImage("truckbox-course", courseIcon())
            loaded.addLayer(SymbolLayer("truckbox-heading", VEHICLE_SOURCE)
                .withFilter(Expression.eq(Expression.get("kind"), "course"))
                .withProperties(iconImage("truckbox-course"), iconAllowOverlap(true), iconIgnorePlacement(true),
                    iconRotationAlignment(Property.ICON_ROTATION_ALIGNMENT_MAP), iconRotate(Expression.get("heading"))))
            style = loaded
        }
    }

    private fun line(kind: String, color: Int, width: Float) =
        LineLayer("truckbox-$kind", ROUTE_SOURCE)
            .withFilter(Expression.eq(Expression.get("kind"), kind))
            .withProperties(lineColor(color), lineWidth(width), lineCap(Property.LINE_CAP_ROUND), lineJoin(Property.LINE_JOIN_ROUND))

    fun drawRoute(lines: RouteLines?, end: RoutePosition?) {
        val features = buildList {
            fun addLine(positions: List<RoutePosition>, kind: String) {
                if (positions.size > 1) add(Feature.fromGeometry(LineString.fromLngLats(positions.map { it.point() }))
                    .apply { addStringProperty("kind", kind) })
            }
            lines?.traveled?.forEach { addLine(it, "traveled") }
            lines?.remaining?.let { addLine(it, "remaining") }
            end?.let { add(Feature.fromGeometry(it.point()).apply { addStringProperty("kind", "destination") }) }
        }
        style?.getSourceAs<GeoJsonSource>(ROUTE_SOURCE)?.setGeoJson(FeatureCollection.fromFeatures(features))
    }

    fun drawPosition(position: CloudPosition?) {
        val features = listOfNotNull(position?.let { fix ->
            Feature.fromGeometry(Point.fromLngLat(fix.longitude, fix.latitude)).apply {
                val heading = fix.headingDeg
                addStringProperty("kind", if (heading == null) "fix" else "course")
                heading?.let { addNumberProperty("heading", it) }
            }
        })
        style?.getSourceAs<GeoJsonSource>(VEHICLE_SOURCE)?.setGeoJson(FeatureCollection.fromFeatures(features))
    }

    fun follow(position: CloudPosition, headingUp: Boolean, manualZoom: Double?) {
        if (style == null) return
        val bearing = if (headingUp) position.headingDeg ?: map?.cameraPosition?.bearing ?: 0.0 else 0.0
        map?.easeCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder()
            .target(LatLng(position.latitude, position.longitude))
            .bearing(bearing).zoom(manualZoom ?: followZoom(position.speedKmh)).build()), 750)
    }

    fun fit(route: JourneyRoute?) {
        if (style == null || route == null) return
        val shape = route.points
        val bounds = LatLngBounds.Builder().includes(shape.map { LatLng(it.latitude, it.longitude) }).build()
        val padding = (28 * view.resources.displayMetrics.density).toInt()
        view.post { if (view.isAttachedToWindow && view.width > padding * 2 && view.height > padding * 2) {
            map?.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds, padding))
        } }
    }

    fun zoom(delta: Int): Double? {
        val map = map ?: return null
        val zoom = (map.cameraPosition.zoom + delta).coerceIn(3.0, 19.0)
        map.moveCamera(CameraUpdateFactory.zoomTo(zoom))
        return zoom
    }

    fun orient(heading: Double?) {
        val map = map ?: return
        map.moveCamera(CameraUpdateFactory.newCameraPosition(CameraPosition.Builder(map.cameraPosition).bearing(heading ?: 0.0).build()))
    }
}

private fun RoutePosition.point() = Point.fromLngLat(longitude, latitude)

private fun courseIcon(): Bitmap = Bitmap.createBitmap(36, 36, Bitmap.Config.ARGB_8888).also {
    val canvas = Canvas(it)
    val path = Path().apply {
        moveTo(18f, 3f)
        lineTo(31f, 31f)
        lineTo(18f, 24f)
        lineTo(5f, 31f)
        close()
    }
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        strokeWidth = 4f
        strokeJoin = Paint.Join.ROUND
        style = Paint.Style.STROKE
    }
    canvas.drawPath(path, paint)
    paint.style = Paint.Style.FILL
    paint.color = BLUE
    canvas.drawPath(path, paint)
}
