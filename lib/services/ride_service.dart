import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:open_trail/models/ride_model.dart';
import 'package:open_trail/models/rider_location_model.dart';
import 'package:open_trail/services/firestore_service.dart';
import 'package:open_trail/services/live_location_service.dart';
import 'package:open_trail/services/ride_analytics_service.dart';
import 'package:open_trail/services/waypoint_service.dart';

class RideService {
  RideService({
    FirebaseAuth? auth,
    FirestoreService? firestoreService,
    Random? random,
    LiveLocationService? liveLocationService,
    RideAnalyticsService? rideAnalyticsService,
    WaypointService? waypointService,
  }) : _auth = auth ?? FirebaseAuth.instance,
       _firestoreService = firestoreService ?? FirestoreService(),
       _random = random ?? Random.secure(),
       _liveLocationService = liveLocationService ?? LiveLocationService(),
       _rideAnalyticsService =
           rideAnalyticsService ?? const RideAnalyticsService(),
       _waypointService = waypointService ?? WaypointService();

  final FirebaseAuth _auth;
  final FirestoreService _firestoreService;
  final Random _random;

  final LiveLocationService _liveLocationService;
  final RideAnalyticsService _rideAnalyticsService;
  final WaypointService _waypointService;

  static const _rideIdPrefix = 'OT';
  static const _rideIdLength = 6;
  static const _rideIdCharacters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';


  Stream<List<RideModel>> watchCreatedRides() {
    try {
      return _watchIndexedRides(leader: true);
    } catch (error) {
      return Stream.error(error);
    }
  }

  Stream<List<RideModel>> watchJoinedRides() {
    try {
      return _watchIndexedRides(leader: false);
    } catch (error) {
      return Stream.error(error);
    }
  }

  Stream<List<RideModel>> _watchIndexedRides({required bool leader}) {
    final user = _requireCurrentUser();

    late final StreamSubscription<QuerySnapshot<Map<String, dynamic>>>
    indexSubscription;

    final rideSubscriptions =
        <String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>{};

    final ridesById = <String, RideModel>{};

    var orderedRideDocumentIds = <String>[];

    final controller = StreamController<List<RideModel>>.broadcast(
      onCancel: () async {
        await indexSubscription.cancel();

        for (final subscription in rideSubscriptions.values) {
          await subscription.cancel();
        }
      },
    );

    void emitRides() {
      if (controller.isClosed) {
        return;
      }

      controller.add([
        for (final rideDocumentId in orderedRideDocumentIds)
          if (ridesById[rideDocumentId] != null) ridesById[rideDocumentId]!,
      ]);
    }

    indexSubscription = _firestoreService.usersCollection
        .doc(user.uid)
        .collection('rides')
        .where('leader', isEqualTo: leader)
        .orderBy('joinedAt', descending: true)
        .snapshots()
        .listen(
          (snapshot) {
            orderedRideDocumentIds = snapshot.docs
                .map((doc) => doc.data()['rideDocumentId'] as String?)
                .whereType<String>()
                .toList();

            final nextIds = orderedRideDocumentIds.toSet();

            for (final rideDocumentId in rideSubscriptions.keys.toList()) {
              if (nextIds.contains(rideDocumentId)) {
                continue;
              }

              rideSubscriptions.remove(rideDocumentId)?.cancel();

              ridesById.remove(rideDocumentId);
            }

            for (final rideDocumentId in nextIds) {
              if (rideSubscriptions.containsKey(rideDocumentId)) {
                continue;
              }

              rideSubscriptions[rideDocumentId] = _firestoreService
                  .ridesCollection
                  .doc(rideDocumentId)
                  .snapshots()
                  .listen(
                    (rideSnapshot) {
                      if (rideSnapshot.exists) {
                        ridesById[rideDocumentId] = RideModel.fromFirestore(
                          rideSnapshot,
                        );
                      } else {
                        ridesById.remove(rideDocumentId);
                      }

                      emitRides();
                    },
                    onError: (error) {
                      if (controller.isClosed) {
                        return;
                      }

                      controller.addError(
                        error is FirebaseException
                            ? _firebaseRideException(error)
                            : error,
                      );
                    },
                  );
            }

            emitRides();
          },
          onError: (error) {
            if (controller.isClosed) {
              return;
            }

            controller.addError(
              error is FirebaseException
                  ? _firebaseRideException(error)
                  : error,
            );
          },
        );

    return controller.stream;
  }


  Future<RideModel> createRide({
    String? destination,
    double? destinationLatitude,
    double? destinationLongitude,
  }) async {
    try {
      final user = _requireCurrentUser();

      final leaderName = _displayNameFor(user);

      for (var attempt = 0; attempt < 8; attempt++) {
        final rideId = _generateRideIdCandidate();

        final rideDocument = _firestoreService.createRideDocument();

        final rideIdDocument = _firestoreService.rideIdDocument(rideId);

        final userRideDocument = _firestoreService.usersCollection
            .doc(user.uid)
            .collection('rides')
            .doc(rideDocument.id);

        var rideCreated = false;

        await _firestoreService.runTransaction((transaction) async {
          final rideIdSnapshot = await transaction.get(rideIdDocument);

          if (rideIdSnapshot.exists) {
            return;
          }

          transaction.set(rideIdDocument, {
            'rideDocumentId': rideDocument.id,
            'createdAt': FieldValue.serverTimestamp(),
          });

          transaction.set(rideDocument, {
            'rideDocumentId': rideDocument.id,
            'rideId': rideId,
            'leaderId': user.uid,
            'leaderName': leaderName,
            'destination': destination,
            'destinationLatitude': destinationLatitude,
            'destinationLongitude': destinationLongitude,
            'isNavigating': false,
            'createdAt': FieldValue.serverTimestamp(),
            'status': RideStatus.active.toString().split('.').last,
            'memberCount': 1,
          });

          transaction.set(rideDocument.collection('members').doc(user.uid), {
            'userId': user.uid,
            'displayName': leaderName,
            'role': 'leader',
            'joinedAt': FieldValue.serverTimestamp(),
          });

          transaction.set(userRideDocument, {
            'rideDocumentId': rideDocument.id,
            'rideId': rideId,
            'leaderId': user.uid,
            'leader': true,
            'joinedAt': FieldValue.serverTimestamp(),
          });

          rideCreated = true;
        });

        if (rideCreated) {
          return RideModel(
            documentId: rideDocument.id,
            rideId: rideId,
            leaderId: user.uid,
            leaderName: leaderName,
            destination: destination,
            destinationLatitude: destinationLatitude,
            destinationLongitude: destinationLongitude,
            createdAt: DateTime.now(),
            status: RideStatus.active,
            memberCount: 1,
            isNavigating: false,
          );
        }
      }

      throw const RideException(
        'Could not generate a unique Ride ID. Try again.',
      );
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<RideModel?> getRideById(String rideId) async {
    try {
      final normalizedRideId = _normalizeRideId(rideId);

      if (normalizedRideId.isEmpty) {
        return null;
      }

      final result = await _firestoreService.findRideByRideId(normalizedRideId);

      if (result.docs.isEmpty) {
        return null;
      }

      return RideModel.fromFirestore(result.docs.first);
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }

  Stream<RideModel?> watchRide(String rideDocumentId) {
    return _firestoreService
        .watchRide(rideDocumentId)
        .map((document) {
          if (!document.exists) {
            return null;
          }

          return RideModel.fromFirestore(document);
        })
        .handleError((error) {
          if (error is FirebaseException) {
            throw _firebaseRideException(error);
          }

          throw error;
        });
  }


  Future<RideModel> joinRide(String rideId) async {
    try {
      final user = _requireCurrentUser();

      final ride = await getRideById(rideId);

      if (ride == null) {
        throw const RideException('Ride not found.');
      }

      if (!ride.isActive) {
        throw const RideException('Ride has already ended.');
      }

      final rideDocument = _firestoreService.ridesCollection.doc(
        ride.documentId,
      );

      final memberDocument = rideDocument.collection('members').doc(user.uid);

      final userRideDocument = _firestoreService.usersCollection
          .doc(user.uid)
          .collection('rides')
          .doc(ride.documentId);

      var addedMember = false;

      await _firestoreService.runTransaction((transaction) async {
        final memberSnapshot = await transaction.get(memberDocument);

        if (!memberSnapshot.exists) {
          addedMember = true;

          transaction.set(memberDocument, {
            'userId': user.uid,
            'displayName': _displayNameFor(user),
            'role': 'member',
            'joinedAt': FieldValue.serverTimestamp(),
          });

          transaction.update(rideDocument, {
            'memberCount': FieldValue.increment(1),
          });

          transaction.set(userRideDocument, {
            'rideDocumentId': ride.documentId,
            'rideId': ride.rideId,
            'leaderId': ride.leaderId,
            'leader': false,
            'joinedAt': FieldValue.serverTimestamp(),
          });
        }
      });

      return ride.copyWith(
        memberCount: addedMember ? ride.memberCount + 1 : ride.memberCount,
      );
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> leaveRide(String rideDocumentId) async {
    try {
      final user = _requireCurrentUser();

      final rideDocument = _firestoreService.ridesCollection.doc(
        rideDocumentId,
      );

      final memberDocument = rideDocument.collection('members').doc(user.uid);

      final userRideDocument = _firestoreService.usersCollection
          .doc(user.uid)
          .collection('rides')
          .doc(rideDocumentId);

      await _firestoreService.runTransaction((transaction) async {
        final rideSnapshot = await transaction.get(rideDocument);

        if (!rideSnapshot.exists) {
          return;
        }

        final ride = RideModel.fromFirestore(rideSnapshot);

        if (ride.leaderId == user.uid) {
          throw const RideException(
            'Leader cannot leave. End the ride instead.',
          );
        }

        final memberSnapshot = await transaction.get(memberDocument);

        if (!memberSnapshot.exists) {
          return;
        }

        transaction.delete(memberDocument);

        transaction.delete(userRideDocument);

        transaction.update(rideDocument, {
          'memberCount': FieldValue.increment(-1),
        });
      });
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> endRide(String rideDocumentId) async {
    try {
      final user = _requireCurrentUser();

      final rideDocument = _firestoreService.ridesCollection.doc(
        rideDocumentId,
      );

      final rideSnapshot = await rideDocument.get();

      if (!rideSnapshot.exists) {
        throw const RideException('Ride not found.');
      }

      final ride = RideModel.fromFirestore(rideSnapshot);

      if (ride.leaderId != user.uid) {
        throw const RideException('Only the leader can end this ride.');
      }

      if (!ride.isActive) {
        throw const RideException('Ride has already ended.');
      }

      final rideData = rideSnapshot.data();

      DateTime? navigationStartedAt;

      if (rideData != null) {
        navigationStartedAt = _parseFirestoreDate(
          rideData['navigationStartedAt'],
        );
      }

      final locationHistory = await _liveLocationService.getRideLocationHistory(
        rideId: rideDocumentId,
        uid: user.uid,
      );

      if (navigationStartedAt == null && locationHistory.isNotEmpty) {
        navigationStartedAt = _earliestHistoryTimestamp(locationHistory);
      }

      if (navigationStartedAt == null) {
        throw const RideException(
          'Unable to determine when navigation started.',
        );
      }

      final endedAt = DateTime.now();

      final analytics = _rideAnalyticsService.calculate(
        points: locationHistory,
        startedAt: navigationStartedAt,
        endedAt: endedAt,
      );

      final waypoints = await _waypointService
          .watchWaypoints(rideDocumentId)
          .first;

      final completedWaypoints = waypoints
          .where((waypoint) => waypoint.completed)
          .length;

      analytics['totalWaypoints'] = waypoints.length;

      analytics['completedWaypoints'] = completedWaypoints;

      await rideDocument.update({
        'status': RideStatus.ended.toString().split('.').last,
        'isNavigating': false,
        'endedAt': Timestamp.fromDate(endedAt),
        'analytics': analytics,
      });
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> updateDestination(
    String rideDocumentId, {
    required String destination,
    required double latitude,
    required double longitude,
  }) async {
    try {
      final user = _requireCurrentUser();

      final rideDoc = _firestoreService.ridesCollection.doc(rideDocumentId);

      final snapshot = await rideDoc.get();

      if (!snapshot.exists) {
        throw const RideException('Ride not found.');
      }

      final ride = RideModel.fromFirestore(snapshot);

      if (ride.leaderId != user.uid) {
        throw const RideException('Only the leader can change destination.');
      }

      if (!ride.isActive) {
        throw const RideException('Ride has already ended.');
      }

      if (!latitude.isFinite ||
          !longitude.isFinite ||
          latitude < -90 ||
          latitude > 90 ||
          longitude < -180 ||
          longitude > 180) {
        throw const RideException('Invalid destination coordinates.');
      }

      await rideDoc.update({
        'destination': destination,
        'destinationLatitude': latitude,
        'destinationLongitude': longitude,
      });
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> startRideNavigation(String rideDocumentId) async {
    try {
      final user = _requireCurrentUser();

      final rideDoc = _firestoreService.ridesCollection.doc(rideDocumentId);

      await _firestoreService.runTransaction((transaction) async {
        final snapshot = await transaction.get(rideDoc);

        if (!snapshot.exists) {
          throw const RideException('Ride not found.');
        }

        final ride = RideModel.fromFirestore(snapshot);

        if (ride.leaderId != user.uid) {
          throw const RideException('Only the leader can start navigation.');
        }

        if (!ride.isActive) {
          throw const RideException('Ride has already ended.');
        }

        final data = snapshot.data();

        final existingStartedAt = data?['navigationStartedAt'];

        if (_hasValidFirestoreDate(existingStartedAt)) {
          transaction.update(rideDoc, {'isNavigating': true});

          return;
        }

        transaction.update(rideDoc, {
          'isNavigating': true,
          'navigationStartedAt': FieldValue.serverTimestamp(),
        });
      });
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> stopRideNavigation(String rideDocumentId) async {
    try {
      final user = _requireCurrentUser();

      final rideDoc = _firestoreService.ridesCollection.doc(rideDocumentId);

      final snapshot = await rideDoc.get();

      if (!snapshot.exists) {
        throw const RideException('Ride not found.');
      }

      final ride = RideModel.fromFirestore(snapshot);

      if (ride.leaderId != user.uid) {
        throw const RideException('Only the leader can stop navigation.');
      }

      await rideDoc.update({'isNavigating': false});
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }


  Future<void> updateMemberLocation(
    String rideDocumentId, {
    required double latitude,
    required double longitude,
    double? heading,
    double? speed,
  }) async {
    try {
      final user = _requireCurrentUser();

      final memberDocument = _firestoreService.ridesCollection
          .doc(rideDocumentId)
          .collection('members')
          .doc(user.uid);

      await memberDocument.set({
        'latitude': latitude,
        'longitude': longitude,
        'heading': heading,
        'speed': speed,
        'locationUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } on FirebaseException catch (error) {
      throw _firebaseRideException(error);
    }
  }

  Stream<List<RiderLocationModel>> watchMemberLocations(String rideDocumentId) {
    return _firestoreService.ridesCollection
        .doc(rideDocumentId)
        .collection('members')
        .snapshots()
        .map((snapshot) {
          return snapshot.docs
              .map((doc) => RiderLocationModel.fromFirestore(doc))
              .toList();
        })
        .handleError((error) {
          if (error is FirebaseException) {
            throw _firebaseRideException(error);
          }

          throw error;
        });
  }


  DateTime? _parseFirestoreDate(dynamic value) {
    if (value is Timestamp) {
      return value.toDate();
    }

    if (value is DateTime) {
      return value;
    }

    if (value is num) {
      final milliseconds = value.toInt();

      if (milliseconds <= 0) {
        return null;
      }

      return DateTime.fromMillisecondsSinceEpoch(milliseconds);
    }

    return null;
  }

  bool _hasValidFirestoreDate(dynamic value) {
    return _parseFirestoreDate(value) != null;
  }

  DateTime? _earliestHistoryTimestamp(
    List<Map<String, dynamic>> locationHistory,
  ) {
    DateTime? earliest;

    for (final point in locationHistory) {
      final timestamp = _parseFirestoreDate(point['timestamp']);

      if (timestamp == null) {
        continue;
      }

      if (earliest == null || timestamp.isBefore(earliest)) {
        earliest = timestamp;
      }
    }

    return earliest;
  }


  String? get currentUserId => _auth.currentUser?.uid;

  RideException _firebaseRideException(FirebaseException error) {
    if (error.code == 'not-found') {
      return RideException(
        'Cloud Firestore database '
        '"${FirestoreService.databaseId}" '
        'was not found in project opentrail-app.',
      );
    }

    if (error.code == 'permission-denied') {
      return const RideException(
        'Firestore permission denied. '
        'Check your Firestore security rules.',
      );
    }

    if (error.message != null && error.message!.trim().isNotEmpty) {
      return RideException(error.message!.trim());
    }

    return RideException('Firestore error: ${error.code}');
  }

  User _requireCurrentUser() {
    final user = _auth.currentUser;

    if (user == null) {
      throw const RideException('You must be signed in to continue.');
    }

    return user;
  }


  String _generateRideIdCandidate() {
    final body = List.generate(_rideIdLength, (_) {
      return _rideIdCharacters[_random.nextInt(_rideIdCharacters.length)];
    }).join();

    return '$_rideIdPrefix-$body';
  }

  String _normalizeRideId(String rideId) {
    return rideId.trim().toUpperCase();
  }

  String _displayNameFor(User user) {
    final displayName = user.displayName?.trim();

    if (displayName != null && displayName.isNotEmpty) {
      return displayName;
    }

    final email = user.email?.trim();

    if (email != null && email.isNotEmpty) {
      return email.split('@').first;
    }

    return 'Rider';
  }
}

class RideException implements Exception {
  const RideException(this.message);

  final String message;

  @override
  String toString() => message;
}
