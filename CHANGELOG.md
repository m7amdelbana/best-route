# Changelog

## 0.1.1 (2026-12-23)

- The Swift package builds with Xcode 16 again. MapKit cycling directions need Xcode 26 or later: in apps built with Xcode 16, MapKit answers cycling requests with `unsupportedMode`

## 0.1.0 (2026-12-23)

First release.

- Swift package for iOS 15, macOS 12, tvOS 15, watchOS 8 and visionOS 1, and an Android library for Android 5.0 and later, with the same API
- Google Routes API, MapKit on Apple devices, and the Apple Maps Server API with a fixed token, a token provider or a signing key
- All services asked at the same time; routes that follow the same road merged, with the other services listed in `alsoFoundBy`
- Fastest, shortest, balanced and custom ranking, and the `best`, `fastest`, `shortest` and `noTolls` labels
- Travel mode, roads to avoid, departure time, traffic, language, route limit and merge threshold options
