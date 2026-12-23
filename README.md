# best-route

[![CI](https://github.com/m7amdelbana/best-route/actions/workflows/ci.yml/badge.svg)](https://github.com/m7amdelbana/best-route/actions/workflows/ci.yml)
[![JitPack](https://jitpack.io/v/m7amdelbana/best-route.svg)](https://jitpack.io/#m7amdelbana/best-route)
![iOS 15+ and Android 5.0+](https://img.shields.io/badge/iOS%2015%2B%20%C2%B7%20Android%205.0%2B-blue)
[![MIT license](https://img.shields.io/badge/license-MIT-green)](LICENSE)

**Give it two points and your Google Maps or Apple Maps credentials. It asks every service at the same time and returns the best routes, ranked, with duplicates merged.**

- **One API on iOS and Android:** a Swift package and a Kotlin library with the same types, options and ranking, tested against the same fixtures
- **Google and Apple together:** the Google Routes API, MapKit on Apple devices, and the Apple Maps Server API on Android or anywhere else
- **No duplicate routes:** routes from different services that follow the same road become one, and `alsoFoundBy` tells you who else found it
- **Ranked your way:** fastest, shortest, a balance of the two, or your own score, with labels such as `fastest`, `shortest` and `noTolls`
- **Keeps going when a service fails:** you get the routes from the services that answered, and the errors of the ones that didn't
- **Small:** no dependencies on Apple platforms; only Kotlin coroutines on Android

[Install](#install) · [Quick start](#quick-start) · [Credentials](#credentials) · [Options](#options) · [Ranking](#how-routes-are-ranked) · [Drawing routes](#drawing-routes) · [Errors](#errors) · [Costs and terms](#costs-and-terms)

## Install

### Swift Package Manager

In Xcode, choose **File > Add Package Dependencies** and enter `https://github.com/m7amdelbana/best-route`. In a `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/m7amdelbana/best-route", from: "0.1.1"),
],
targets: [
    .target(name: "MyApp", dependencies: [.product(name: "BestRoute", package: "best-route")]),
]
```

Needs Xcode 16 or later, and iOS 15, macOS 12, tvOS 15, watchOS 8 or visionOS 1.

### Android

Add JitPack to the repositories in `settings.gradle.kts`:

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        maven("https://jitpack.io")
    }
}
```

Then add the library to your module:

```kotlin
dependencies {
    implementation("com.github.m7amdelbana:best-route:0.1.1")
}
```

Needs Android 5.0 (API 21) or later. The library declares the `INTERNET` permission, so you don't have to.

## Quick start

### Swift

```swift
import BestRoute

let finder = RouteFinder(
    GoogleRoutes(apiKey: "YOUR_GOOGLE_KEY"),
    AppleMaps()
)

let result = try await finder.routes(
    from: Coordinate(latitude: 30.0444, longitude: 31.2357),
    to: Coordinate(latitude: 29.9792, longitude: 31.1342),
    options: RouteOptions(preference: .balanced, avoid: [.tolls])
)

for route in result.routes {
    print(route.id, route.distanceMeters, route.durationSeconds, route.labels, route.alsoFoundBy)
}
for failure in result.failures {
    print(failure.message)
}
```

`AppleMaps()` is MapKit, which needs no credentials. Cancelling the task stops every request and throws `CancellationError`.

### Kotlin

```kotlin
val finder = RouteFinder(
    GoogleRoutes(context, apiKey = "YOUR_GOOGLE_KEY"),
    AppleMaps { myServer.fetchMapsToken() },
)

lifecycleScope.launch {
    try {
        val result = finder.routes(
            from = Coordinate(30.0444, 31.2357),
            to = Coordinate(29.9792, 31.1342),
            options = RouteOptions(preference = RoutePreference.Balanced, avoid = setOf(Avoid.TOLLS)),
        )
        result.routes.forEach { println("${it.id} ${it.distanceMeters} m ${it.durationSeconds} s ${it.labels}") }
        result.failures.forEach { println(it.message) }
    } catch (error: RouteException) {
        println(error.message)
    }
}
```

Cancelling the coroutine stops every request.

### Java

```java
RouteFinder finder = new RouteFinder(new GoogleRoutes(context, "YOUR_GOOGLE_KEY"));

Cancellable search = finder.routes(from, to, new RouteCallback() {
    @Override
    public void onRoutes(RouteResult result) {
        // Called on the main thread.
    }

    @Override
    public void onError(RouteException error) {
        // Called on the main thread.
    }
});

// When the screen goes away. The callback isn't called after this.
search.cancel();
```

## Credentials

### Google Routes API

1. In the Google Cloud console, enable the **Routes API** for your project and create an API key.
2. Restrict the key to your apps:
   - **iOS:** add your bundle ID. `GoogleRoutes` sends the app's bundle ID with each request; pass `bundleIdentifier:` to send another.
   - **Android:** add your package name and the SHA-1 fingerprint of your signing certificate. `GoogleRoutes(context, apiKey)` reads both from the installed app and sends them. Without a `Context`, pass `androidPackage` and `androidCertificate`.
3. Restrict the key to the Routes API, and set a quota. A key shipped in an app can be extracted, and the restrictions are what stop others from spending it.

### Apple Maps

**On Apple devices**, `AppleMaps()` uses MapKit. There's nothing to set up.

**On Android**, or anywhere MapKit isn't available, `AppleMaps` uses the Apple Maps Server API, which needs a paid Apple Developer account. Apple trades a Maps auth token for an access token that lasts 30 minutes, and the library reuses it until a minute before it expires. Pick one way to supply the token:

| Constructor | When to use it |
|---|---|
| `AppleMaps(tokenProvider:)` (Swift) / `AppleMaps { ... }` (Kotlin) | Apps you ship. Your server signs Maps auth tokens with your Maps private key, and the app asks it for one each time the access token has to be renewed. |
| `AppleMaps(token:)` | A Maps auth token you already have, such as one made in your Apple Developer account. |
| `AppleMaps(teamID:keyID:privateKey:)` | Tests and internal tools. The library signs tokens itself with the text of your `.p8` key file. Don't ship the key in an app: anyone who extracts it can spend your quota. |

The key can be pasted with or without its `BEGIN` and `END` lines, on one line, or with `\n` instead of line breaks.

## Options

| Swift | Kotlin | Default | What it does |
|---|---|---|---|
| `mode` | `mode` | driving | `driving`, `walking`, `cycling` or `motorcycle` |
| `preference` | `preference` | fastest | `fastest`, `shortest`, `balanced` or `custom` with your own score |
| `avoid` | `avoid` | none | `tolls`, `highways`, `ferries` |
| `departure` | `departureTimeMillis` | now | When to leave. A time in the past means now |
| `trafficAware` | `trafficAware` | true | Lets Google take traffic into account, which it bills at a higher rate. Apple always does |
| `language` | `language` | the service's | A BCP 47 code for names and instructions, such as `ar` or `en-US` |
| `limit` | `limit` | all | The most routes to return |
| `mergeThreshold` | `mergeThreshold` | 0.9 | How much of their paths two routes must share to be merged. Above 1, nothing is merged |

What each service offers:

| | Google Routes API | MapKit | Apple Maps Server API |
|---|---|---|---|
| Runs on | iOS, Android | Apple devices | iOS, Android |
| Driving, walking | Yes | Yes | Yes |
| Cycling | Yes | When built with Xcode 26+ | Yes |
| Motorcycle | Yes | No | No |
| Avoid tolls | Yes ¹ | iOS 16+ ² | Yes |
| Avoid highways | Yes ¹ | iOS 16+ ² | No |
| Avoid ferries | Yes ¹ | No | No |
| Traffic | When `trafficAware` is on | Always | Always |
| Departure time | When `trafficAware` is on | Yes | Yes |
| Language | Yes | The device's | Yes |
| `hasTolls` | No | iOS 16+ ² | Yes |
| `hasHighways` | No | iOS 16+ ² | No |
| `typicalDurationSeconds` | Yes | No | No |

¹ On driving and motorcycle routes. ² And macOS 13, tvOS 16, watchOS 9.

A service that doesn't offer the travel mode fails with `unsupportedMode`, and the search goes on with the others.

## How routes are ranked

1. **Sorted** by your preference. Routes that a service says use tolls or highways you asked to avoid go after all the others. Equal routes are ordered by travel time, then distance, then the order of the services.
   - `balanced`: the routes at most 5% or 2 minutes slower than the fastest, whichever is more, come first, shortest first. The slower routes follow, fastest first.
   - `custom`: lowest score first. A score that isn't a number puts the route last.
2. **Merged:** going down the list, a route that shares at least `mergeThreshold` of its path with a route already kept, measured both ways, is dropped, and its service is added to the kept route's `alsoFoundBy`. Paths are compared on a grid of 25 m cells, or a thousandth of the straight-line distance on trips over 25 km. Roads a few hundred meters apart stay separate across town and merge on a 500 km trip.
3. **Labeled:** `best` is the first route, `fastest` and `shortest` mark the quickest and shortest, and `noTolls` marks the routes without tolls when another route has them.

Each route has:

| Field | What it is |
|---|---|
| `id` | Such as `google-1` or `apple-2`, unique in the result |
| `service` | The service that found it |
| `name` | The main road, when the service names it |
| `distanceMeters`, `durationSeconds` | Travel time includes traffic when the service takes it into account |
| `typicalDurationSeconds` | Travel time without traffic, from Google |
| `hasTolls`, `hasHighways` | `nil` or `null` when the service doesn't say |
| `coordinates` | The whole path |
| `encodedPolyline` | The path in Google's encoded polyline format |
| `steps` | Each maneuver's instruction, distance, duration and path |
| `warnings` | Notices the service asks you to show with the route |
| `labels`, `alsoFoundBy` | See above |

## Drawing routes

```swift
mapView.addOverlay(route.mapKitPolyline)                                         // MapKit
MapPolyline(coordinates: route.coordinates.map(\.locationCoordinate))           // SwiftUI Map, iOS 17
GMSPolyline(path: GMSPath(fromEncodedPath: route.encodedPolyline))              // Google Maps SDK for iOS
```

```kotlin
Polyline(points = route.coordinates.map { LatLng(it.latitude, it.longitude) })  // Maps Compose
map.addPolyline(PolylineOptions().addAll(route.coordinates.map { LatLng(it.latitude, it.longitude) }))
```

Draw Google's routes on a Google map: see [Costs and terms](#costs-and-terms).

## Errors

A search throws only when no service answers. When some answer, the others are in `result.failures`.

| Swift `RouteError` | Kotlin `RouteException` | When |
|---|---|---|
| `.noServices` | `NoServices` | `RouteFinder` was given no services |
| `.invalidCoordinate` | `InvalidCoordinate` | A point is out of range or isn't a number |
| `.unsupportedMode` | `UnsupportedMode` | The service doesn't offer the travel mode |
| `.badCredentials` | `BadCredentials` | The key or token was refused, or the key isn't allowed to call the service |
| `.quotaExceeded` | `QuotaExceeded` | A rate limit or quota was reached |
| `.requestFailed` | `RequestFailed` | The service answered with an error, or your own service threw |
| `.invalidResponse` | `InvalidResponse` | The answer couldn't be read |
| `.network` | `Network` | No answer arrived |
| `.allServicesFailed` | `AllServicesFailed` | No service answered. It holds each service's error |

## Costs and terms

**Google** bills every Routes API request. Driving requests are traffic-aware by default, which Google bills at its Pro rate; turn `trafficAware` off for the Essentials rate. Motorcycle routes are an Enterprise feature. Prices and free monthly requests are on Google's [usage and billing page](https://developers.google.com/maps/documentation/routes/usage-and-billing). Google's terms ask you to show its routes on a Google map with its attribution, and limit how long you may keep them. Walking, cycling and motorcycle routes are in beta, and Google asks apps to show their `warnings`.

**Apple:** MapKit on the device is free, and Apple slows down apps that ask too often (`quotaExceeded`). The Maps Server API allows 25,000 calls a day for each developer team, shared with MapKit JS. A search is one call, plus one token call about every 30 minutes. See the [Apple Maps Server API](https://developer.apple.com/documentation/applemapsserverapi) documentation.

Read each provider's terms before you mix their routes on one map.

## Your own service or HTTP client

Any type that conforms to `RouteService` can join a search, such as your own backend or another map provider:

```swift
struct MyRoutes: RouteService {
    let name = "mine"

    func routes(for request: RouteRequest) async throws -> [Route] {
        // Ask your service, then return its routes, or an empty array when it found none.
    }
}
```

```kotlin
class MyRoutes : RouteService {
    override val name = "mine"

    override suspend fun routes(request: RouteRequest): List<Route> {
        // Ask your service, then return its routes, or an empty list when it found none.
    }
}
```

On Apple platforms, pass a `URLSession` with your own configuration to `GoogleRoutes` and `AppleMaps`. On Android, pass your own `HttpClient`, such as OkHttp with your interceptors. Return every answer whatever its status, and throw `RouteException.Network` when none arrives:

```kotlin
class OkHttpRouteClient(private val client: OkHttpClient) : HttpClient {
    override suspend fun send(request: HttpRequest): HttpResponse = suspendCancellableCoroutine { continuation ->
        val call = client.newCall(
            Request.Builder()
                .url(request.url)
                .method(request.method, request.body?.toRequestBody())
                .headers(request.headers.toHeaders())
                .build(),
        )
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onResponse(call: Call, response: Response) {
                try {
                    continuation.resume(response.use { HttpResponse(it.code, it.body.bytes()) })
                } catch (error: IOException) {
                    onFailure(call, error)
                }
            }

            override fun onFailure(call: Call, e: IOException) {
                continuation.resumeWithException(RouteException.Network(e.message ?: "No answer", e))
            }
        })
    }
}

val google = GoogleRoutes(apiKey, http = OkHttpRouteClient(okHttpClient))
```

## Development

```sh
swift test
cd android && ./gradlew test
```

Both test suites read the recorded answers and ranking cases in [`fixtures`](fixtures), so the two platforms parse and rank routes the same way.

The live tests call the real services. They're skipped unless `BESTROUTE_LIVE=1` is set, and each one is skipped when its credentials are missing:

```sh
BESTROUTE_LIVE=1 GOOGLE_MAPS_API_KEY=... swift test --filter LiveTests
BESTROUTE_LIVE=1 GOOGLE_MAPS_API_KEY=... ./gradlew :bestroute:testDebugUnitTest --tests '*LiveTest' --rerun
```

| Variable | For |
|---|---|
| `GOOGLE_MAPS_API_KEY` | Google |
| `GOOGLE_BUNDLE_ID` | Google keys limited to iOS apps (Swift) |
| `GOOGLE_ANDROID_PACKAGE`, `GOOGLE_ANDROID_CERT` | Google keys limited to Android apps (Kotlin) |
| `APPLE_MAPS_TOKEN` | The Apple Maps Server API with a Maps auth token |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | The Apple Maps Server API with a private key |

MapKit and the wrong-credentials checks need no variables.

## License

[MIT](LICENSE)
