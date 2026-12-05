import 'package:geolocator/geolocator.dart';

class RideAnalyticsService {
  const RideAnalyticsService();

  Map<String, dynamic> calculate({
    required List<Map<String, dynamic>> points,
    required DateTime startedAt,
    required DateTime endedAt,
  }) {
    final validPoints = points
        .map(_parsePoint)
        .whereType<_RidePoint>()
        .toList();

    validPoints.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final rideDurationSeconds =
        endedAt.difference(startedAt).inMilliseconds / 1000.0;

    final durationSeconds = rideDurationSeconds > 0 ? rideDurationSeconds : 0.0;

    if (validPoints.isEmpty) {
      return _analytics(
        distanceMeters: 0.0,
        durationSeconds: durationSeconds,
        movingTimeSeconds: 0.0,
        maxSpeedKmh: 0.0,
        startedAt: startedAt,
        endedAt: endedAt,
      );
    }

    double distanceMeters = 0.0;
    double movingTimeSeconds = 0.0;
    double maxSpeedMps = 0.0;

    const maximumRealisticSpeedMps = 100.0;
    const movingSpeedThresholdMps = 1.4;
    const maxSegmentGapSeconds = 30.0;

    for (var i = 0; i < validPoints.length; i++) {
      final point = validPoints[i];


      if (point.speed.isFinite &&
          point.speed >= 0 &&
          point.speed <= maximumRealisticSpeedMps) {
        if (point.speed > maxSpeedMps) {
          maxSpeedMps = point.speed;
        }
      }

      if (i == 0) {
        continue;
      }

      final previous = validPoints[i - 1];


      final segmentDurationSeconds =
          point.timestamp.difference(previous.timestamp).inMilliseconds /
          1000.0;

      if (segmentDurationSeconds <= 0) {
        continue;
      }

      if (segmentDurationSeconds > maxSegmentGapSeconds) {
        continue;
      }


      final segmentDistance = Geolocator.distanceBetween(
        previous.latitude,
        previous.longitude,
        point.latitude,
        point.longitude,
      );

      if (!segmentDistance.isFinite || segmentDistance < 0) {
        continue;
      }


      final impliedSpeedMps = segmentDistance / segmentDurationSeconds;

      if (!impliedSpeedMps.isFinite ||
          impliedSpeedMps > maximumRealisticSpeedMps) {
        continue;
      }

      distanceMeters += segmentDistance;


      final isMoving =
          point.speed >= movingSpeedThresholdMps ||
          impliedSpeedMps >= movingSpeedThresholdMps;

      if (isMoving) {
        movingTimeSeconds += segmentDurationSeconds;
      }
    }

    movingTimeSeconds = movingTimeSeconds
        .clamp(0.0, durationSeconds)
        .toDouble();


    final stoppedTimeSeconds = (durationSeconds - movingTimeSeconds)
        .clamp(0.0, double.infinity)
        .toDouble();


    final averageSpeedKmh = movingTimeSeconds > 0
        ? (distanceMeters / movingTimeSeconds) * 3.6
        : 0.0;


    final maxSpeedKmh = maxSpeedMps * 3.6;

    return _analytics(
      distanceMeters: distanceMeters,
      durationSeconds: durationSeconds,
      movingTimeSeconds: movingTimeSeconds,
      stoppedTimeSeconds: stoppedTimeSeconds,
      averageSpeedKmh: averageSpeedKmh,
      maxSpeedKmh: maxSpeedKmh,
      startedAt: startedAt,
      endedAt: endedAt,
    );
  }

  Map<String, dynamic> _analytics({
    required double distanceMeters,
    required double durationSeconds,
    required double movingTimeSeconds,
    required double maxSpeedKmh,
    required DateTime? startedAt,
    required DateTime? endedAt,
    double? stoppedTimeSeconds,
    double? averageSpeedKmh,
  }) {
    final safeMovingTime = movingTimeSeconds
        .clamp(0.0, durationSeconds)
        .toDouble();

    final safeStoppedTime =
        stoppedTimeSeconds ??
        (durationSeconds - safeMovingTime)
            .clamp(0.0, double.infinity)
            .toDouble();

    final safeAverageSpeed =
        averageSpeedKmh ??
        (safeMovingTime > 0 ? (distanceMeters / safeMovingTime) * 3.6 : 0.0);

    return {
      'distanceMeters': distanceMeters,
      'durationSeconds': durationSeconds,
      'movingTimeSeconds': safeMovingTime,
      'stoppedTimeSeconds': safeStoppedTime,
      'averageSpeedKmh': safeAverageSpeed,
      'maxSpeedKmh': maxSpeedKmh,
      'startedAt': startedAt?.millisecondsSinceEpoch,
      'endedAt': endedAt?.millisecondsSinceEpoch,
    };
  }

  _RidePoint? _parsePoint(Map<String, dynamic> data) {
    final latitude = (data['latitude'] as num?)?.toDouble();

    final longitude = (data['longitude'] as num?)?.toDouble();

    final speed = (data['speed'] as num?)?.toDouble();

    final timestamp = (data['timestamp'] as num?)?.toInt();

    if (latitude == null ||
        longitude == null ||
        speed == null ||
        timestamp == null) {
      return null;
    }

    if (!latitude.isFinite || !longitude.isFinite || !speed.isFinite) {
      return null;
    }

    if (latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return null;
    }

    if (timestamp <= 0) {
      return null;
    }

    return _RidePoint(
      latitude: latitude,
      longitude: longitude,
      speed: speed,
      timestamp: DateTime.fromMillisecondsSinceEpoch(timestamp),
    );
  }
}

class _RidePoint {
  const _RidePoint({
    required this.latitude,
    required this.longitude,
    required this.speed,
    required this.timestamp,
  });

  final double latitude;
  final double longitude;
  final double speed;
  final DateTime timestamp;
}
