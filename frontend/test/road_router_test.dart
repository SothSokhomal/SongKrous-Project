import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:songkrous/core/constants/app_state.dart';
import 'package:songkrous/core/constants/app_strings.dart';
import 'package:songkrous/core/constants/facilities.dart';
import 'package:songkrous/core/router/app_router.dart';
import 'package:songkrous/core/router/app_routes.dart';
import 'package:songkrous/core/services/road_router.dart';
import 'package:songkrous/core/state/map_state.dart';
import 'package:songkrous/main.dart';

const _from = LatLng(11.5813, 104.9158);
const _to = LatLng(11.5732, 104.9176);

String _osrmBody({
  String code = 'Ok',
  double distance = 2345.6,
  double duration = 301,
}) => jsonEncode({
  'code': code,
  'routes': code == 'Ok'
      ? [
          {
            'distance': distance,
            'duration': duration,
            'geometry': {
              'type': 'LineString',
              // GeoJSON is [lng, lat].
              'coordinates': [
                [104.9158, 11.5813],
                [104.9170, 11.5790],
                [104.9176, 11.5732],
              ],
            },
          },
        ]
      : [],
});

class _Fake implements RoadRouter {
  _Fake(this.result);
  final RoadRoute? result;
  int calls = 0;
  @override
  Future<RoadRoute?> route(LatLng from, LatLng to) async {
    calls++;
    return result;
  }
}

void main() {
  group('OsrmRoadRouter.parseOsrm', () {
    test('reads geometry, distance and duration', () {
      final r = OsrmRoadRouter.parseOsrm(_osrmBody())!;
      expect(r.points, hasLength(3));
      // lng/lat swapped into LatLng(lat, lng).
      expect(r.points.first, const LatLng(11.5813, 104.9158));
      expect(r.points.last, const LatLng(11.5732, 104.9176));
      expect(r.km, closeTo(2.3456, 1e-9));
      expect(r.minutes, 6); // 301 s rounds up to 6 min
    });

    test('minutes is never below 1', () {
      final r = OsrmRoadRouter.parseOsrm(_osrmBody(duration: 4))!;
      expect(r.minutes, 1);
    });

    test('rejects errors and malformed bodies', () {
      expect(OsrmRoadRouter.parseOsrm(_osrmBody(code: 'NoRoute')), isNull);
      expect(OsrmRoadRouter.parseOsrm('not json'), isNull);
      expect(OsrmRoadRouter.parseOsrm('{}'), isNull);
      expect(OsrmRoadRouter.parseOsrm('[]'), isNull);
      expect(
        OsrmRoadRouter.parseOsrm(
          jsonEncode({
            'code': 'Ok',
            'routes': [
              {
                'distance': 1,
                'duration': 1,
                'geometry': {
                  'coordinates': [
                    [1, 1],
                  ],
                },
              },
            ],
          }),
        ),
        isNull,
        reason: 'a single point is not a route',
      );
    });
  });

  group('OsrmRoadRouter.route', () {
    test('requests lng,lat pairs and parses the answer', () async {
      late Uri seen;
      final router = OsrmRoadRouter(
        client: MockClient((req) async {
          seen = req.url;
          return http.Response(_osrmBody(), 200);
        }),
      );
      final r = await router.route(_from, _to);
      expect(r, isNotNull);
      expect(r!.points.first, _from);
      expect(r.points.last, _to);
      expect(r.points, hasLength(5)); // 3 from OSRM + exact start and end
      expect(seen.path, '/route/v1/driving/104.9158,11.5813;104.9176,11.5732');
      expect(seen.queryParameters['geometries'], 'geojson');
      expect(seen.queryParameters['overview'], 'full');
    });

    test('returns null on HTTP errors, network errors and timeouts', () async {
      final http500 = OsrmRoadRouter(
        client: MockClient((_) async => http.Response('boom', 500)),
      );
      expect(await http500.route(_from, _to), isNull);

      final offline = OsrmRoadRouter(
        client: MockClient((_) async => throw http.ClientException('offline')),
      );
      expect(await offline.route(_from, _to), isNull);

      final slow = OsrmRoadRouter(
        timeout: const Duration(milliseconds: 20),
        client: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response(_osrmBody(), 200);
        }),
      );
      expect(await slow.route(_from, _to), isNull);
    });
  });

  group('roadRouteProvider', () {
    test('keys are snapped so GPS jitter reuses one request', () async {
      final fake = _Fake(
        const RoadRoute(points: [_from, _to], meters: 1000, seconds: 120),
      );
      final c = ProviderContainer(
        overrides: [roadRouterProvider.overrideWithValue(fake)],
      );
      addTearDown(c.dispose);

      final a = routeKey(const LatLng(11.58131, 104.91581), _to);
      final b = routeKey(const LatLng(11.58133, 104.91579), _to);
      expect(a, b);

      await c.read(roadRouteProvider(a).future);
      await c.read(roadRouteProvider(b).future);
      expect(fake.calls, 1);
    });
  });

  group('map uses the road route', () {
    Future<ProviderContainer> boot(
      WidgetTester tester,
      RoadRouter router,
    ) async {
      tester.view.physicalSize = const Size(1170, 2532);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final c = ProviderContainer(
        overrides: [roadRouterProvider.overrideWithValue(router)],
      );
      addTearDown(c.dispose);
      c.read(langProvider.notifier).set(AppLang.en);
      appRouter.go(AppRoutes.map);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SongkrousApp()),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      c
          .read(selectedMapTargetProvider.notifier)
          .set(EmergencyCategory.hospital);
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      return c;
    }

    testWidgets('routed row shows road distance and time', (tester) async {
      await boot(
        tester,
        _Fake(
          const RoadRoute(
            points: [_from, LatLng(11.579, 104.917), _to],
            meters: 7300,
            seconds: 1260,
          ),
        ),
      );
      // The routed (nearest) hospital row shows the road figures.
      expect(find.text('7.3 km · 21 min'), findsOneWidget);
    });

    testWidgets('falls back to the sample estimate when routing fails', (
      tester,
    ) async {
      await boot(tester, _Fake(null));
      expect(find.text('1.2 km · 4 min'), findsOneWidget);
    });
  });
}
