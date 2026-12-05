import 'package:firebase_database/firebase_database.dart';
import 'package:geolocator/geolocator.dart';
import 'package:open_trail/models/rider_location_model.dart';

class LiveLocationService {
  final DatabaseReference _db = FirebaseDatabase.instance.ref();


  Future<void> updateLocation({
    required String rideId,
    required String uid,
    required String displayName,
    required String role,
    required Position position,
  }) async {
    await _db.child("live_locations").child(rideId).child(uid).update({
      "userId": uid,
      "displayName": displayName,
      "role": role,
      "latitude": position.latitude,
      "longitude": position.longitude,
      "heading": position.heading,
      "speed": position.speed,
      "isOnline": true,
      "updatedAt": ServerValue.timestamp,
    });
  }

  Stream<List<RiderLocationModel>> watchLocations(String rideId) {
    return _db.child("live_locations").child(rideId).onValue.map((event) {
      final value = event.snapshot.value;

      if (value == null) {
        return <RiderLocationModel>[];
      }

      final data = value as Map<dynamic, dynamic>;

      return data.entries.map((entry) {
        return RiderLocationModel.fromRealtime(
          entry.key.toString(),
          Map<dynamic, dynamic>.from(entry.value),
        );
      }).toList();
    });
  }

  Future<void> removeLocation({
    required String rideId,
    required String uid,
  }) async {
    await _db.child("live_locations").child(rideId).child(uid).remove();
  }

  Future<void> enableDisconnectRemoval({
    required String rideId,
    required String uid,
  }) async {
    await _db
        .child("live_locations")
        .child(rideId)
        .child(uid)
        .onDisconnect()
        .update({
          "isOnline": false,
          "updatedAt": ServerValue.timestamp,
        });
  }


  Future<void> recordRideLocation({
    required String rideId,
    required String uid,
    required Position position,
  }) async {
    final historyRef = _db
        .child("ride_location_history")
        .child(rideId)
        .child(uid)
        .push();

    await historyRef.set({
      "latitude": position.latitude,
      "longitude": position.longitude,
      "speed": position.speed,
      "timestamp": ServerValue.timestamp,
    });
  }

  Future<List<Map<String, dynamic>>> getRideLocationHistory({
    required String rideId,
    required String uid,
  }) async {
    final snapshot = await _db
        .child("ride_location_history")
        .child(rideId)
        .child(uid)
        .get();

    if (!snapshot.exists || snapshot.value == null) {
      return [];
    }

    final rawData = snapshot.value;

    if (rawData is! Map) {
      return [];
    }

    final data = Map<dynamic, dynamic>.from(rawData);

    final points = data.values
        .whereType<Map>()
        .map(
          (point) => Map<String, dynamic>.from(point),
        )
        .toList();

    points.sort((a, b) {
      final timestampA = (a["timestamp"] as num?)?.toInt() ?? 0;
      final timestampB = (b["timestamp"] as num?)?.toInt() ?? 0;

      return timestampA.compareTo(timestampB);
    });

    return points;
  }


  Future<void> setSOS({
    required String rideId,
    required String uid,
    required bool active,
  }) async {
    await _db.child("live_locations").child(rideId).child(uid).update({
      "isSOS": active,
      "updatedAt": ServerValue.timestamp,
    });
  }

  Future<void> clearSOS({
    required String rideId,
    required String uid,
  }) async {
    await setSOS(
      rideId: rideId,
      uid: uid,
      active: false,
    );
  }
}
