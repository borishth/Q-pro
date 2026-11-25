import 'dart:async';

import 'package:flutter/foundation.dart';

import '../storage/outbox_db.dart';
import 'geo_stamp_service.dart';

/// Why the place can't be shown.
enum PlaceProblem {
  /// Location services are switched off on the phone.
  locationOff,

  /// The app may not read the location (the user can allow it).
  permissionDenied,

  /// Denied for good: only the system's app settings can change it.
  permissionDeniedForever,

  /// No GPS fix, or the phone couldn't name the place.
  unavailable;

  /// Short text for the card.
  String get label => switch (this) {
    locationOff => 'Location is off',
    permissionDenied || permissionDeniedForever => 'Allow location',
    unavailable => 'Location unavailable',
  };
}

/// What the home screen's card shows: the town and state (possibly an older
/// saved reading), and the reason a fresh one couldn't be had, if any.
@immutable
class PlaceState {
  const PlaceState({
    this.city,
    this.region,
    this.problem,
    this.loading = false,
  });

  /// Town or city (or district), e.g. "Imphal".
  final String? city;

  /// State or province, e.g. "Manipur".
  final String? region;
  final PlaceProblem? problem;

  /// A reading is running.
  final bool loading;

  bool get hasPlace => city != null || region != null;

  /// "Imphal, Manipur" — whichever parts are known.
  String? get label {
    final parts = [city, region].whereType<String>().where((p) => p.isNotEmpty);
    return parts.isEmpty ? null : parts.join(', ');
  }
}

typedef PlaceLocator = Future<GeoStamp> Function();
typedef PlaceCacheRead = Future<Object?> Function();
typedef PlaceCacheWrite = Future<void> Function(Map<String, dynamic> json);

/// Where the phone is, named as a place, for the home screen. Everything
/// happens on the phone: the GPS position and the place name come from the
/// same reading the photo stamps use ([PhotoStampService]), and nothing is
/// sent to any outside service.
class PlaceService {
  PlaceService({
    PlaceLocator? locate,
    PlaceCacheRead? readCache,
    PlaceCacheWrite? writeCache,
    DateTime Function()? clock,
  }) : _locate = locate ?? PhotoStampService.instance.capture,
       _readCache =
           readCache ?? (() => OutboxDatabase.instance.cacheGet(_cacheKey)),
       _writeCache =
           writeCache ??
           ((json) => OutboxDatabase.instance.cachePut(_cacheKey, json)),
       _clock = clock ?? DateTime.now;

  static PlaceService? _instance;
  static PlaceService get instance => _instance ??= PlaceService();

  @visibleForTesting
  static set instance(PlaceService service) => _instance = service;

  static const _cacheKey = 'home_place';

  /// A saved reading younger than this is shown without reading again.
  static const freshFor = Duration(minutes: 30);

  final PlaceLocator _locate;
  final PlaceCacheRead _readCache;
  final PlaceCacheWrite _writeCache;
  final DateTime Function() _clock;

  final ValueNotifier<PlaceState> state = ValueNotifier(
    const PlaceState(loading: true),
  );

  DateTime? _readAt;
  Future<void>? _inFlight;

  /// Shows the saved place straight away, then reads the location again
  /// when that is older than [freshFor] (or always, with [force]). Never
  /// throws.
  Future<void> refresh({bool force = false}) =>
      _inFlight ??= _refresh(force).whenComplete(() => _inFlight = null);

  Future<void> _refresh(bool force) async {
    var saved = state.value.hasPlace ? state.value : null;
    if (saved == null) {
      try {
        final json = await _readCache();
        if (json is Map) {
          final at = DateTime.tryParse('${json['at']}');
          final city = json['city'] as String?;
          final region = json['region'] as String?;
          if (at != null && (city != null || region != null)) {
            saved = PlaceState(city: city, region: region);
            _readAt = at;
          }
        }
      } catch (_) {}
    }
    final fresh =
        saved != null &&
        _readAt != null &&
        _clock().difference(_readAt!) < freshFor;
    if (fresh && !force) {
      state.value = saved;
      return;
    }
    state.value = PlaceState(
      city: saved?.city,
      region: saved?.region,
      loading: true,
    );

    GeoStamp? here;
    try {
      here = await _locate();
    } catch (_) {}

    if (here == null || here.placeLabel == null) {
      state.value = PlaceState(
        city: saved?.city,
        region: saved?.region,
        problem: switch (here?.failure) {
          GeoStampFailure.servicesOff => PlaceProblem.locationOff,
          GeoStampFailure.permissionDenied => PlaceProblem.permissionDenied,
          GeoStampFailure.permissionDeniedForever =>
            PlaceProblem.permissionDeniedForever,
          _ => PlaceProblem.unavailable,
        },
      );
      return;
    }

    _readAt = _clock();
    state.value = PlaceState(city: here.locality, region: here.region);
    unawaited(
      _writeCache({
        'city': here.locality,
        'region': here.region,
        'at': _readAt!.toIso8601String(),
      }).catchError((_) {}),
    );
  }
}
