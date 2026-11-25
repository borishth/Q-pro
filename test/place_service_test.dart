import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/services/geo_stamp_service.dart';
import 'package:q_pro/core/services/place_service.dart';

final now = DateTime(2026, 11, 18, 15, 30);

GeoStamp at(String? city, String? region) => GeoStamp(
  localTime: now,
  networkTime: null,
  latitude: 24.8,
  longitude: 93.9,
  locality: city,
  region: region,
);

GeoStamp failed(GeoStampFailure f) =>
    GeoStamp(localTime: now, networkTime: null, failure: f);

void main() {
  late Object? saved;
  late int reads;

  PlaceService service({GeoStamp Function()? locate, DateTime? clock}) =>
      PlaceService(
        locate: () async {
          reads++;
          return (locate ?? () => at('Imphal', 'Manipur'))();
        },
        readCache: () async => saved,
        writeCache: (json) async => saved = json,
        clock: () => clock ?? now,
      );

  setUp(() {
    saved = null;
    reads = 0;
  });

  test('names the place from the phone\'s own location', () async {
    final s = service();
    await s.refresh();
    expect(s.state.value.city, 'Imphal');
    expect(s.state.value.region, 'Manipur');
    expect(s.state.value.label, 'Imphal, Manipur');
    expect(s.state.value.problem, isNull);
    expect(s.state.value.loading, isFalse);
  });

  test(
    'a place read under 30 minutes ago is reused without reading again',
    () async {
      saved = {
        'city': 'Guwahati',
        'region': 'Assam',
        'at': now.subtract(const Duration(minutes: 5)).toIso8601String(),
      };
      final s = service();
      await s.refresh();
      expect(reads, 0);
      expect(s.state.value.label, 'Guwahati, Assam');
    },
  );

  test(
    'an older saved place is read again; pull-to-refresh always reads',
    () async {
      saved = {
        'city': 'Guwahati',
        'region': 'Assam',
        'at': now.subtract(const Duration(hours: 2)).toIso8601String(),
      };
      final s = service();
      await s.refresh();
      expect(reads, 1);
      expect(s.state.value.label, 'Imphal, Manipur');

      await s.refresh(force: true);
      expect(reads, 2);
    },
  );

  test('without a fix, the last saved place stays on show', () async {
    saved = {
      'city': 'Guwahati',
      'region': 'Assam',
      'at': now.subtract(const Duration(hours: 2)).toIso8601String(),
    };
    final s = service(locate: () => failed(GeoStampFailure.noFix));
    await s.refresh();
    expect(s.state.value.label, 'Guwahati, Assam');
    expect(s.state.value.problem, PlaceProblem.unavailable);
  });

  test('location problems say what to fix', () async {
    for (final (failure, problem) in [
      (GeoStampFailure.servicesOff, PlaceProblem.locationOff),
      (GeoStampFailure.permissionDenied, PlaceProblem.permissionDenied),
      (
        GeoStampFailure.permissionDeniedForever,
        PlaceProblem.permissionDeniedForever,
      ),
      (GeoStampFailure.noFix, PlaceProblem.unavailable),
    ]) {
      final s = service(locate: () => failed(failure));
      await s.refresh();
      expect(s.state.value.problem, problem, reason: '$failure');
      expect(s.state.value.hasPlace, isFalse);
    }
  });

  test('a position the phone cannot name counts as unavailable', () async {
    final s = service(locate: () => at(null, null));
    await s.refresh();
    expect(s.state.value.problem, PlaceProblem.unavailable);
  });

  test('a region alone is still shown', () async {
    final s = service(locate: () => at(null, 'Manipur'));
    await s.refresh();
    expect(s.state.value.label, 'Manipur');
  });
}
