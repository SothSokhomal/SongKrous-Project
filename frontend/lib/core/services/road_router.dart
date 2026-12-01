import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// A drivable route along real roads.
class RoadRoute {
  const RoadRoute({
    required this.points,
    required this.meters,
    required this.seconds,
  });

  /// Polyline from the start to the destination, following the road network.
  final List<LatLng> points;
  final double meters;
  final double seconds;

  double get km => meters / 1000;

  /// Whole minutes, never below 1.
  int get minutes => (seconds / 60).ceil().clamp(1, 24 * 60);
}

/// Finds a road route between two points. Returns `null` when no route is
/// available (offline, timeout, no road link, server error) so callers can
/// fall back to the sample route. Implementations must never throw.
abstract class RoadRouter {
  Future<RoadRoute?> route(LatLng from, LatLng to);
}

/// Routing through an OSRM server (https://project-osrm.org).
///
/// The default [baseUrl] is OSRM's public demo server: fine for a prototype,
/// but it has no uptime guarantee and a fair-use limit, and it receives the
/// caller's start coordinates. Before launch, point it at our own OSRM
/// instance or at the backend's `/v1/route` endpoint (see the API document).
class OsrmRoadRouter implements RoadRouter {
  OsrmRoadRouter({
    http.Client? client,
    this.baseUrl = 'https://router.project-osrm.org',
    this.timeout = const Duration(seconds: 6),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String baseUrl;
  final Duration timeout;

  @override
  Future<RoadRoute?> route(LatLng from, LatLng to) async {
    try {
      // OSRM expects longitude,latitude.
      final uri = Uri.parse(
        '$baseUrl/route/v1/driving/'
        '${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
        '?overview=full&geometries=geojson&alternatives=false&steps=false',
      );
      final res = await _client.get(uri).timeout(timeout);
      if (res.statusCode != 200) return null;
      final parsed = parseOsrm(res.body);
      if (parsed == null) return null;
      // OSRM snaps both ends to the nearest road; join the line to the exact
      // start and destination so it visibly touches the user and the pin.
      return RoadRoute(
        points: [from, ...parsed.points, to],
        meters: parsed.meters,
        seconds: parsed.seconds,
      );
    } catch (_) {
      return null;
    }
  }

  /// Parses an OSRM `route` response body; `null` if it holds no usable route.
  static RoadRoute? parseOsrm(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map || json['code'] != 'Ok') return null;
      final routes = json['routes'];
      if (routes is! List || routes.isEmpty) return null;
      final r = routes.first as Map;
      final coords = (r['geometry'] as Map)['coordinates'] as List;
      final points = <LatLng>[
        for (final c in coords)
          LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
      ];
      if (points.length < 2) return null;
      return RoadRoute(
        points: points,
        meters: (r['distance'] as num).toDouble(),
        seconds: (r['duration'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Overridable in tests and when the backend route endpoint exists.
final roadRouterProvider = Provider<RoadRouter>((ref) => OsrmRoadRouter());

/// Start and end of a route, rounded to ~11 m so GPS jitter does not trigger
/// a new request.
typedef RouteKey = (LatLng from, LatLng to);

double _r4(double v) => (v * 10000).round() / 10000;
LatLng _snap(LatLng p) => LatLng(_r4(p.latitude), _r4(p.longitude));

RouteKey routeKey(LatLng from, LatLng to) => (_snap(from), _snap(to));

/// The road route for [routeKey]. Resolves to `null` when routing failed;
/// the map then keeps the sample route.
final roadRouteProvider = FutureProvider.family<RoadRoute?, RouteKey>(
  (ref, key) => ref.watch(roadRouterProvider).route(key.$1, key.$2),
);
