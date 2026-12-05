import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_animations/flutter_map_animations.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:open_trail/features/maps/widgets/_waypoint_info_sheet.dart';
import 'package:open_trail/features/maps/widgets/add_waypoint_sheet.dart';
import 'package:open_trail/features/maps/widgets/floating_control_bar.dart';
import 'package:open_trail/features/maps/widgets/map_view.dart';
import 'package:open_trail/features/maps/widgets/navigation_banner.dart';
import 'package:open_trail/features/maps/widgets/ride_info_card.dart';
import 'package:open_trail/features/maps/widgets/sos_overlay.dart';
import 'package:open_trail/features/maps/widgets/waypoint_search_bar.dart';
import 'package:open_trail/features/maps/widgets/waypoint_search_results.dart';

import 'package:open_trail/models/navigation_step.dart';
import 'package:open_trail/models/ride_model.dart';
import 'package:open_trail/models/rider_location_model.dart';
import 'package:open_trail/models/waypoint_model.dart';

import 'package:open_trail/services/live_location_service.dart';
import 'package:open_trail/services/location_search_service.dart';
import 'package:open_trail/services/navigation_service.dart';
import 'package:open_trail/services/ride_service.dart';
import 'package:open_trail/services/route_service.dart';
import 'package:open_trail/services/waypoint_service.dart';

import 'package:open_trail/widgets/inline_search_bar.dart';
import 'package:open_trail/widgets/inline_search_results.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class MapPage extends StatefulWidget {
  const MapPage({super.key, this.rideDocumentId, this.initialRide});

  final String? rideDocumentId;
  final RideModel? initialRide;

  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> with TickerProviderStateMixin {
  static final Map<String, _MapPageSnapshot> _stateCache = {};

  late final AnimatedMapController _animatedMapController;

  final RideService _rideService = RideService();
  final RouteService _routeService = RouteService();

  late final NavigationService _navigationService;

  final LiveLocationService _liveLocationService = LiveLocationService();

  final WaypointService _waypointService = WaypointService();

  final LocationSearchService _locationSearchService = LocationSearchService();

  RideModel? _currentRide;

  StreamSubscription<RideModel?>? _rideSubscription;

  bool get _isLeader => _currentRide?.leaderId == _rideService.currentUserId;

  bool get _isCommunityRide => _currentRide?.isCommunityRide == true;

  LatLng? _searchedLocation;
  String? _searchedLocationLabel;

  List<LatLng> _remainingRoute = [];
  List<LatLng> _completedRoute = [];

  double? _routeDistanceMeters;
  double? _routeDurationSeconds;

  double? _remainingDistanceMeters;
  double? _remainingDurationSeconds;

  bool _routeReceived = false;

  bool _isBuildingRideRoute = false;
  int _rideRouteRequestId = 0;

  String? _lastBuiltDestinationKey;

  List<LatLng> _lastNavigationRemainingRoute = [];
  List<LatLng> _lastNavigationCompletedRoute = [];

  int _destinationChangeRequestId = 0;

  LatLng? _meetingPoint;
  List<LatLng> _meetingPointRoute = [];

  bool _isBuildingMeetingPointRoute = false;
  int _meetingRouteRequestId = 0;

  LatLng? _lastMeetingRouteStart;

  static const _meetingPointRouteRefreshDistanceMeters = 100.0;

  bool _isNavigating = false;
  bool _hasReachedDestination = false;
  bool _arrivalHandled = false;

  List<NavigationStep> _steps = [];

  int _currentStep = 0;

  double _distanceToNextTurn = 0;

  bool _showTurnBanner = true;

  Timer? _turnBannerTimer;

  Position? _currentPosition;

  LatLng? _restoredMapCenter;
  double? _restoredMapZoom;

  bool _restoredFromCache = false;

  bool isSatelliteMode = false;

  LatLng? _lastCameraFollowPosition;

  static const _cameraFollowDistanceMeters = 8.0;

  LatLng? _lastRenderedPosition;

  static const _visualPositionUpdateDistanceMeters = 2.0;

  final Map<String, List<LatLng>> _leaderRoutes = {};

  int _leaderRouteRequestId = 0;

  bool _isLoadingLeaderRoutes = false;
  bool _needsLeaderRouteRefresh = false;

  Timer? _leaderRouteRefreshTimer;

  DateTime? _lastLeaderRouteRefreshAt;

  LatLng? _lastLeaderRouteLeader;

  final Map<String, LatLng> _lastLeaderRouteTargets = {};

  static const _leaderRouteRefreshInterval = Duration(seconds: 8);

  static const _leaderRouteEndpointMinDistanceMeters = 12.0;

  final TextEditingController _searchController = TextEditingController();

  Timer? _searchDebounce;

  List<dynamic> _searchResults = [];

  bool _showSearch = false;
  bool _isSearching = false;

  String _searchQuery = "";

  int _searchRequestId = 0;

  final TextEditingController _waypointSearchController =
      TextEditingController();

  Timer? _waypointSearchDebounce;

  bool _showWaypointSearch = false;
  bool _isWaypointSearching = false;

  String _waypointSearchQuery = "";

  List<dynamic> _waypointSearchResults = [];

  int _waypointSearchRequestId = 0;

  late final Stream<List<RiderLocationModel>> _ridersStream;

  StreamSubscription<List<RiderLocationModel>>? _memberLocationsSubscription;

  List<RiderLocationModel> _allRiders = [];
  List<RiderLocationModel> _otherRiders = [];

  late final Stream<List<WaypointModel>> _waypointsStream;

  StreamSubscription<List<WaypointModel>>? _waypointSubscription;

  List<WaypointModel> _waypoints = [];

  StreamSubscription<Position>? _positionSubscription;

  DateTime? _lastLocationPushAt;

  LatLng? _lastPushedLatLng;

  static const _locationPushInterval = Duration(seconds: 4);

  static const _locationPushMinDistanceMeters = 8.0;

  bool _isLoadingLocation = true;

  bool _isLocationServiceDisabled = false;

  String _cachedUserName = "You";

  Key _sosOverlayKey = UniqueKey();

  @override
  void initState() {
    super.initState();

    if (widget.rideDocumentId != null) {
      _ridersStream = _liveLocationService.watchLocations(
        widget.rideDocumentId!,
      );

      _waypointsStream = _waypointService.watchWaypoints(
        widget.rideDocumentId!,
      );
    }

    _navigationService = NavigationService(_routeService)
      ..addListener(_handleNavigationStateChanged);

    _animatedMapController = AnimatedMapController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOutCubic,
    );

    _cacheUserProfile();

    _currentRide = widget.initialRide;

    _restoreCachedState();

    if (_currentRide != null) {
      _applyRideData(_currentRide!);
    }

    _listenToRide();
    _listenToConvoy();
    _listenToWaypoints();

    unawaited(_initializeLocation());
  }

  void _clearRideRouteState({bool clearDestinationKey = true}) {
    _remainingRoute = [];
    _completedRoute = [];

    _remainingDistanceMeters = null;
    _remainingDurationSeconds = null;

    _routeDistanceMeters = null;
    _routeDurationSeconds = null;

    _steps = [];
    _currentStep = 0;
    _distanceToNextTurn = 0;

    _routeReceived = false;

    _lastNavigationRemainingRoute = [];
    _lastNavigationCompletedRoute = [];

    if (clearDestinationKey) {
      _lastBuiltDestinationKey = null;
    }
  }

  void _applyRideData(RideModel ride) {
    _currentRide = ride;

    final latitude = ride.destinationLatitude;
    final longitude = ride.destinationLongitude;

    if (latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite) {
      final destination = LatLng(latitude, longitude);

      final destinationKey = '${destination.latitude},${destination.longitude}';

      final destinationChanged =
          _lastBuiltDestinationKey != null &&
          _lastBuiltDestinationKey != destinationKey;

      if (destinationChanged) {
        _clearRideRouteState(clearDestinationKey: true);
      }

      _searchedLocation = destination;
      _searchedLocationLabel = ride.destination;
    } else {
      _searchedLocation = null;
      _searchedLocationLabel = null;

      _clearRideRouteState(clearDestinationKey: true);
    }

    if (ride.isCommunityRide &&
        ride.meetingPointLatitude != null &&
        ride.meetingPointLongitude != null &&
        ride.meetingPointLatitude!.isFinite &&
        ride.meetingPointLongitude!.isFinite) {
      _meetingPoint = LatLng(
        ride.meetingPointLatitude!,
        ride.meetingPointLongitude!,
      );
    } else {
      _meetingPoint = null;
      _meetingPointRoute = [];
      _lastMeetingRouteStart = null;
    }

    if (ride.status == RideStatus.ended) {
      _isNavigating = false;
      _hasReachedDestination = false;
      _arrivalHandled = true;
    }
  }

  List<LatLng> _cleanRoute(Iterable<LatLng> route) {
    final cleaned = <LatLng>[];

    for (final point in route) {
      if (!point.latitude.isFinite || !point.longitude.isFinite) {
        continue;
      }

      if (point.latitude < -90 ||
          point.latitude > 90 ||
          point.longitude < -180 ||
          point.longitude > 180) {
        continue;
      }

      cleaned.add(point);
    }

    return cleaned;
  }

  List<LatLng> _anchorRouteToCurrentPosition(List<LatLng> route) {
    final position = _currentPosition;

    final validRoute = _cleanRoute(route);

    if (position == null || validRoute.isEmpty) {
      return validRoute;
    }

    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return validRoute;
    }

    final current = LatLng(position.latitude, position.longitude);

    final distanceToRouteStart = const Distance().as(
      LengthUnit.Meter,
      current,
      validRoute.first,
    );

    if (distanceToRouteStart < 5) {
      validRoute[0] = current;
      return validRoute;
    }

    return [current, ...validRoute];
  }

  bool _sameRoute(
    List<LatLng> a,
    List<LatLng> b, {
    double toleranceMeters = 2.5,
  }) {
    if (a.length != b.length) {
      return false;
    }

    if (a.isEmpty) {
      return true;
    }

    final distance = const Distance();

    for (var i = 0; i < a.length; i++) {
      if (distance.as(LengthUnit.Meter, a[i], b[i]) > toleranceMeters) {
        return false;
      }
    }

    return true;
  }

  void _followNavigationCamera(LatLng position) {
    final previous = _lastCameraFollowPosition;

    if (previous != null) {
      final moved = const Distance().as(LengthUnit.Meter, previous, position);

      if (moved < _cameraFollowDistanceMeters) {
        return;
      }
    }

    _lastCameraFollowPosition = position;

    _animatedMapController.animateTo(dest: position, zoom: 18);
  }

  void _resetMapFollowState() {
    _lastCameraFollowPosition = null;
    _lastRenderedPosition = null;
  }

  void _updateVisiblePosition(Position position) {
    final current = LatLng(position.latitude, position.longitude);

    final previous = _lastRenderedPosition;

    if (previous != null) {
      final moved = const Distance().as(LengthUnit.Meter, previous, current);

      if (moved < _visualPositionUpdateDistanceMeters) {
        return;
      }
    }

    _lastRenderedPosition = current;

    if (!mounted) {
      return;
    }

    setState(() {
      _currentPosition = position;
    });
  }

  Future<void> _buildRideRoute({bool startNavigationAfterRoute = false}) async {
    final destination = _searchedLocation;
    final position = _currentPosition;

    if (destination == null || position == null) {
      return;
    }

    if (_currentRide?.status != RideStatus.active) {
      return;
    }

    if (_hasReachedDestination) {
      return;
    }

    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return;
    }

    final start = LatLng(position.latitude, position.longitude);

    final destinationKey = '${destination.latitude},${destination.longitude}';

    if (_isBuildingRideRoute) {
      return;
    }

    if (!startNavigationAfterRoute &&
        _lastBuiltDestinationKey == destinationKey &&
        _remainingRoute.isNotEmpty) {
      return;
    }

    final requestId = ++_rideRouteRequestId;

    _isBuildingRideRoute = true;

    try {
      await _navigationService.previewRoute(
        start: start,
        destination: destination,
      );

      if (!mounted || requestId != _rideRouteRequestId) {
        return;
      }

      final navigationState = _navigationService.state;

      var route = _cleanRoute(navigationState?.remainingRoute ?? const []);

      if (route.isEmpty) {
        route = [destination];
      } else {
        final lastPoint = route.last;

        final distance = const Distance().as(
          LengthUnit.Meter,
          lastPoint,
          destination,
        );

        if (distance > 5) {
          route.add(destination);
        }
      }

      final completedRoute = _cleanRoute(
        navigationState?.completedRoute ?? const [],
      );

      final displayedRoute = _anchorRouteToCurrentPosition(route);

      final remainingDistance = navigationState?.remainingDistance;

      final remainingDuration = navigationState?.remainingDuration;

      if (!mounted || requestId != _rideRouteRequestId) {
        return;
      }

      setState(() {
        _searchedLocation = destination;

        _remainingRoute = displayedRoute;
        _completedRoute = completedRoute;

        _remainingDistanceMeters = remainingDistance;
        _remainingDurationSeconds = remainingDuration;

        _routeDistanceMeters = remainingDistance;
        _routeDurationSeconds = remainingDuration;

        _steps = List<NavigationStep>.from(navigationState?.steps ?? const []);

        final stepIndex = navigationState?.currentStepIndex ?? 0;

        _currentStep = _steps.isEmpty
            ? 0
            : stepIndex.clamp(0, _steps.length - 1);

        _distanceToNextTurn = navigationState?.distanceToNextStep ?? 0;

        _routeReceived = displayedRoute.isNotEmpty;
      });

      _lastNavigationRemainingRoute = List<LatLng>.of(route);

      _lastNavigationCompletedRoute = List<LatLng>.of(completedRoute);

      _lastBuiltDestinationKey = destinationKey;

      _lastCameraFollowPosition = null;

      if (displayedRoute.length > 1) {
        _animatedMapController.animatedFitCamera(
          cameraFit: CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(displayedRoute),
            padding: const EdgeInsets.all(70),
          ),
        );
      } else {
        _animatedMapController.animateTo(dest: destination, zoom: 15);
      }

      if (startNavigationAfterRoute &&
          !_hasReachedDestination &&
          mounted &&
          requestId == _rideRouteRequestId) {
        await _startNavigationOnly();
      }
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Failed to build ride route: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted || requestId != _rideRouteRequestId) {
        return;
      }

      setState(() {
        _searchedLocation = destination;
        _remainingRoute = [destination];
        _routeReceived = false;
      });
    } finally {
      if (requestId == _rideRouteRequestId) {
        _isBuildingRideRoute = false;
      }
    }
  }

  Future<void> _buildMeetingPointRoute() async {
    if (_isBuildingMeetingPointRoute) {
      return;
    }

    final meetingPoint = _meetingPoint;
    final position = _currentPosition;

    if (meetingPoint == null || position == null) {
      if (mounted) {
        setState(() {
          _meetingPointRoute = [];
        });
      }

      return;
    }

    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return;
    }

    final start = LatLng(position.latitude, position.longitude);

    final requestId = ++_meetingRouteRequestId;

    _isBuildingMeetingPointRoute = true;

    try {
      final route = await _routeService.getRoute(
        start: start,
        end: meetingPoint,
      );

      if (!mounted || requestId != _meetingRouteRequestId) {
        return;
      }

      final geometry = _cleanRoute(route.geometry);

      if (geometry.isEmpty) {
        setState(() {
          _meetingPointRoute = [];
        });

        return;
      }

      setState(() {
        _meetingPointRoute = geometry;
        _lastMeetingRouteStart = start;
      });
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Meeting point route failed: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted || requestId != _meetingRouteRequestId) {
        return;
      }

      setState(() {
        _meetingPointRoute = [];
      });
    } finally {
      if (requestId == _meetingRouteRequestId) {
        _isBuildingMeetingPointRoute = false;
      }
    }
  }

  Future<bool> _startNavigationOnly() async {
    final position = _currentPosition;
    final destination = _searchedLocation;

    if (position == null || destination == null) {
      return false;
    }

    if (_hasReachedDestination) {
      return false;
    }

    if (_currentRide?.status == RideStatus.ended) {
      return false;
    }

    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return false;
    }

    _arrivalHandled = false;
    _lastCameraFollowPosition = null;

    try {
      await _navigationService.startNavigation(
        start: LatLng(position.latitude, position.longitude),
        destination: destination,
      );

      return true;
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Failed to start navigation: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) {
        return false;
      }

      setState(() {
        _isNavigating = false;
      });

      _startGeneralPositionStream();

      return false;
    }
  }

  Future<void> startNavigation() async {
    if (_hasReachedDestination) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'You have reached the destination. '
            'End the ride to finish.',
          ),
        ),
      );

      return;
    }

    if (_currentRide?.status == RideStatus.ended) {
      return;
    }

    if (_searchedLocation == null || _currentPosition == null) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a destination first.')),
      );

      return;
    }

    if (_isCommunityRide && !_isLeader) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Waiting for the ride leader to start '
            'the expedition.',
          ),
        ),
      );

      return;
    }

    _arrivalHandled = false;

    final started = await _startNavigationOnly();

    if (!started) {
      return;
    }

    await WakelockPlus.enable();

    if (_isLeader && widget.rideDocumentId != null) {
      try {
        await _rideService.startRideNavigation(widget.rideDocumentId!);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not start ride navigation: $error')),
          );
        }

        await _navigationService.stopNavigation();

        if (!mounted) {
          return;
        }

        setState(() {
          _isNavigating = false;
        });

        _startGeneralPositionStream();
      }
    }
  }

  Future<void> stopNavigation() async {
    if (_hasReachedDestination) {
      return;
    }

    await _navigationService.stopNavigation();

    await WakelockPlus.disable();

    if (widget.rideDocumentId != null && _isLeader) {
      try {
        await _rideService.stopRideNavigation(widget.rideDocumentId!);
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not stop ride navigation: $error')),
          );
        }
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isNavigating = false;
      _hasReachedDestination = false;
    });

    _lastCameraFollowPosition = null;

    _startGeneralPositionStream();
  }

  void _handleNavigationStateChanged() {
    final navState = _navigationService.state;

    if (!mounted || navState == null) {
      return;
    }

    final previousStep = _currentStep;
    final wasNavigating = _isNavigating;

    if (navState.arrived && !_arrivalHandled) {
      _arrivalHandled = true;

      final finalRawRoute = _cleanRoute(navState.remainingRoute);

      final finalRoute = _anchorRouteToCurrentPosition(finalRawRoute);

      final finalCompletedRoute = _cleanRoute(navState.completedRoute);

      _lastNavigationRemainingRoute = List<LatLng>.of(finalRawRoute);

      _lastNavigationCompletedRoute = List<LatLng>.of(finalCompletedRoute);

      setState(() {
        _remainingRoute = finalRoute;
        _completedRoute = finalCompletedRoute;

        _remainingDistanceMeters = navState.remainingDistance;

        _remainingDurationSeconds = navState.remainingDuration;

        _routeDistanceMeters = navState.remainingDistance;

        _routeDurationSeconds = navState.remainingDuration;

        _steps = List<NavigationStep>.of(navState.steps);

        final stepIndex = navState.currentStepIndex;

        _currentStep = _steps.isEmpty
            ? 0
            : stepIndex.clamp(0, _steps.length - 1);

        _distanceToNextTurn = navState.distanceToNextStep;

        _isNavigating = false;
        _hasReachedDestination = true;
      });

      unawaited(_handleArrival());

      return;
    }

    if (_currentPosition != null &&
        navState.navigating &&
        !_hasReachedDestination) {
      _followNavigationCamera(
        LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
      );
    }

    final newRawRemainingRoute = _cleanRoute(navState.remainingRoute);

    final newRawCompletedRoute = _cleanRoute(navState.completedRoute);

    final routeChanged = !_sameRoute(
      _lastNavigationRemainingRoute,
      newRawRemainingRoute,
    );

    final completedRouteChanged = !_sameRoute(
      _lastNavigationCompletedRoute,
      newRawCompletedRoute,
    );

    final stepChanged = previousStep != navState.currentStepIndex;

    if (routeChanged) {
      final displayedRoute = _anchorRouteToCurrentPosition(
        newRawRemainingRoute,
      );

      _remainingRoute = displayedRoute;

      _lastNavigationRemainingRoute = List<LatLng>.of(newRawRemainingRoute);
    }

    if (completedRouteChanged) {
      _completedRoute = List<LatLng>.of(newRawCompletedRoute);

      _lastNavigationCompletedRoute = List<LatLng>.of(newRawCompletedRoute);
    }

    setState(() {
      _remainingDistanceMeters = navState.remainingDistance;

      _remainingDurationSeconds = navState.remainingDuration;

      _routeDistanceMeters = navState.remainingDistance;

      _routeDurationSeconds = navState.remainingDuration;

      _isNavigating = navState.navigating;

      if (_remainingRoute.isNotEmpty) {
        _routeReceived = true;
      }

      _steps = List<NavigationStep>.of(navState.steps);

      final stepIndex = navState.currentStepIndex;

      _currentStep = _steps.isEmpty ? 0 : stepIndex.clamp(0, _steps.length - 1);

      _distanceToNextTurn = navState.distanceToNextStep;
    });

    if (navState.navigating && !_hasReachedDestination) {
      _scheduleLeaderRouteRefresh();
    }

    if (navState.navigating &&
        !_hasReachedDestination &&
        (stepChanged ||
            (!wasNavigating && navState.steps.isNotEmpty) ||
            (_distanceToNextTurn < 200 && !_showTurnBanner))) {
      _showNavigationBanner();
    }
  }

  Future<void> _handleArrival() async {
    final rideId = widget.rideDocumentId;

    final uid = FirebaseAuth.instance.currentUser?.uid;

    final finalPosition = _currentPosition;

    if (rideId == null) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isNavigating = false;
        _hasReachedDestination = true;
      });

      _startGeneralPositionStream();

      return;
    }

    try {
      if (finalPosition != null && uid != null && _isLeader) {
        try {
          await _liveLocationService.recordRideLocation(
            rideId: rideId,
            uid: uid,
            position: finalPosition,
          );
        } catch (error, stackTrace) {
          debugPrint(
            '[OpenTrail] Failed to record final GPS point: '
            '$error',
          );

          debugPrintStack(stackTrace: stackTrace);
        }
      }

      await _navigationService.stopNavigation();

      if (_isLeader) {
        try {
          await _rideService.stopRideNavigation(rideId);
        } catch (error, stackTrace) {
          debugPrint(
            '[OpenTrail] Failed to update ride navigation state: '
            '$error',
          );

          debugPrintStack(stackTrace: stackTrace);
        }
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _isNavigating = false;
        _hasReachedDestination = true;
      });

      _lastCameraFollowPosition = null;

      _startGeneralPositionStream();
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Failed while handling arrival: $error');

      debugPrintStack(stackTrace: stackTrace);

      _startGeneralPositionStream();

      if (!mounted) {
        return;
      }

      setState(() {
        _isNavigating = false;
        _hasReachedDestination = true;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Destination reached. '
            'You can end the ride.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _endRide() async {
    final rideId = widget.rideDocumentId;

    if (rideId == null) {
      return;
    }

    if (!_isLeader) {
      return;
    }

    if (_currentRide?.status != RideStatus.active) {
      return;
    }

    try {
      await HapticFeedback.mediumImpact();

      await _rideService.endRide(rideId);

      if (!mounted) {
        return;
      }

      setState(() {
        _currentRide = _currentRide!.copyWith(
          status: RideStatus.ended,
          isNavigating: false,
        );

        _isNavigating = false;
        _hasReachedDestination = false;

        _remainingRoute = [];
        _completedRoute = [];

        _remainingDistanceMeters = null;
        _remainingDurationSeconds = null;

        _routeDistanceMeters = null;
        _routeDurationSeconds = null;

        _steps = [];
        _currentStep = 0;
        _distanceToNextTurn = 0;

        _routeReceived = false;

        _lastBuiltDestinationKey = null;

        _lastNavigationRemainingRoute = [];
        _lastNavigationCompletedRoute = [];
      });

      _resetMapFollowState();

      _startGeneralPositionStream();

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Ride completed')));
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Failed to end ride: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not end ride: $error'),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  void _showNavigationBanner() {
    _turnBannerTimer?.cancel();

    if (!mounted) {
      return;
    }

    setState(() {
      _showTurnBanner = !_isSearching;
    });

    _turnBannerTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) {
        return;
      }

      setState(() {
        _showTurnBanner = false;
      });
    });
  }

  int _rideListenerRequestId = 0;

  void _listenToRide() {
    if (widget.rideDocumentId == null) {
      return;
    }

    _rideSubscription = _rideService.watchRide(widget.rideDocumentId!).listen((
      ride,
    ) async {
      if (!mounted || ride == null) {
        return;
      }

      final requestId = ++_rideListenerRequestId;

      final previousRide = _currentRide;

      final wasRemoteNavigating = previousRide?.isNavigating == true;

      _applyRideData(ride);

      if (!mounted || requestId != _rideListenerRequestId) {
        return;
      }

      setState(() {});

      if (ride.status == RideStatus.ended) {
        if (_isNavigating) {
          await _navigationService.stopNavigation();
        }

        if (!mounted || requestId != _rideListenerRequestId) {
          return;
        }

        _arrivalHandled = true;

        _clearRideRouteState(clearDestinationKey: true);

        setState(() {
          _isNavigating = false;
          _hasReachedDestination = false;
        });

        _resetMapFollowState();

        _startGeneralPositionStream();

        return;
      }

      if (ride.isCommunityRide &&
          ride.meetingPointLatitude != null &&
          ride.meetingPointLongitude != null &&
          _currentPosition != null &&
          !_isNavigating) {
        unawaited(_buildMeetingPointRoute());
      }

      if (ride.destinationLatitude == null ||
          ride.destinationLongitude == null) {
        return;
      }

      if (_currentPosition == null) {
        return;
      }

      if (ride.isNavigating) {
        if (!_isNavigating && !_hasReachedDestination) {
          final destinationKey =
              '${ride.destinationLatitude},'
              '${ride.destinationLongitude}';

          final hasMatchingRoute =
              _routeReceived &&
              _remainingRoute.isNotEmpty &&
              _lastBuiltDestinationKey == destinationKey;

          if (hasMatchingRoute) {
            await _startNavigationOnly();
          } else {
            await _buildRideRoute(startNavigationAfterRoute: true);
          }
        }

        return;
      }

      if (ride.status == RideStatus.active &&
          !ride.isNavigating &&
          !_isNavigating &&
          !_hasReachedDestination &&
          !_routeReceived) {
        await _buildRideRoute(startNavigationAfterRoute: false);
      }

      if (!ride.isNavigating && (wasRemoteNavigating || _isNavigating)) {
        await _navigationService.stopNavigation();

        if (!mounted || requestId != _rideListenerRequestId) {
          return;
        }

        setState(() {
          _isNavigating = false;
        });

        _lastCameraFollowPosition = null;

        _startGeneralPositionStream();
      }
    });
  }

  Future<void> _initializeLocation() async {
    if (mounted) {
      setState(() {
        _isLoadingLocation = true;
        _isLocationServiceDisabled = false;
      });
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();

    if (!serviceEnabled) {
      if (mounted) {
        setState(() {
          _isLocationServiceDisabled = true;
          _isLoadingLocation = false;
        });
      }

      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      if (mounted) {
        setState(() {
          _isLoadingLocation = false;
        });
      }

      return;
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
        ),
      );

      if (!mounted) {
        return;
      }

      if (!position.latitude.isFinite || !position.longitude.isFinite) {
        setState(() {
          _isLoadingLocation = false;
        });

        return;
      }

      final user = FirebaseAuth.instance.currentUser;

      if (widget.rideDocumentId != null && user != null) {
        await _liveLocationService.enableDisconnectRemoval(
          rideId: widget.rideDocumentId!,
          uid: user.uid,
        );
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _currentPosition = position;

        _lastRenderedPosition = LatLng(position.latitude, position.longitude);

        _isLoadingLocation = false;
      });

      if (_meetingPoint != null) {
        unawaited(_buildMeetingPointRoute());
      }

      if (!_restoredFromCache && _searchedLocation != null) {
        _animatedMapController.animateTo(dest: _searchedLocation!, zoom: 13);
      } else if (!_restoredFromCache) {
        _animatedMapController.animateTo(
          dest: LatLng(position.latitude, position.longitude),
          zoom: 16,
        );
      }

      await _maybePushLocation(position);

      _scheduleLeaderRouteRefresh();

      _startGeneralPositionStream();

      if (_searchedLocation != null &&
          _currentRide?.status == RideStatus.active &&
          !_hasReachedDestination) {
        final rideIsNavigating = _currentRide?.isNavigating == true;

        if (rideIsNavigating) {
          final destinationKey =
              '${_currentRide!.destinationLatitude},'
              '${_currentRide!.destinationLongitude}';

          final hasMatchingRoute =
              _routeReceived &&
              _remainingRoute.isNotEmpty &&
              _lastBuiltDestinationKey == destinationKey;

          if (hasMatchingRoute) {
            await _startNavigationOnly();
          } else {
            await _buildRideRoute(startNavigationAfterRoute: true);
          }
        } else if (!_routeReceived || _remainingRoute.isEmpty) {
          await _buildRideRoute(startNavigationAfterRoute: false);
        }
      }
    } catch (error, stackTrace) {
      debugPrint(
        '[OpenTrail] Location initialization failed: '
        '$error',
      );

      debugPrintStack(stackTrace: stackTrace);

      if (mounted) {
        setState(() {
          _isLoadingLocation = false;
        });
      }
    }
  }

  void _startGeneralPositionStream() {
    _positionSubscription?.cancel();

    _positionSubscription =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 3,
          ),
        ).listen(
          (position) {
            if (!mounted) {
              return;
            }

            if (!position.latitude.isFinite ||
                !position.longitude.isFinite ||
                !position.speed.isFinite) {
              return;
            }

            if (position.latitude < -90 ||
                position.latitude > 90 ||
                position.longitude < -180 ||
                position.longitude > 180) {
              return;
            }

            _updateVisiblePosition(position);

            if (_currentRide?.status == RideStatus.active) {
              unawaited(_maybePushLocation(position));
            }

            _scheduleLeaderRouteRefresh();

            if (_meetingPoint != null && !_isNavigating) {
              final current = LatLng(position.latitude, position.longitude);

              final shouldRefresh =
                  _lastMeetingRouteStart == null ||
                  const Distance().as(
                        LengthUnit.Meter,
                        current,
                        _lastMeetingRouteStart!,
                      ) >
                      _meetingPointRouteRefreshDistanceMeters;

              if (shouldRefresh && !_isBuildingMeetingPointRoute) {
                unawaited(_buildMeetingPointRoute());
              }
            }

            if (_searchedLocation != null &&
                !_routeReceived &&
                !_isBuildingRideRoute &&
                _currentRide?.status == RideStatus.active &&
                _currentRide?.isNavigating != true &&
                !_hasReachedDestination) {
              unawaited(_buildRideRoute(startNavigationAfterRoute: false));
            }
          },
          onError: (error, stackTrace) {
            debugPrint('[OpenTrail] Position stream error: $error');

            debugPrintStack(stackTrace: stackTrace);
          },
        );
  }

  Future<void> _maybePushLocation(Position position) async {
    final rideId = widget.rideDocumentId;

    if (rideId == null) {
      return;
    }

    if (_currentRide?.status != RideStatus.active) {
      return;
    }

    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      return;
    }

    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        !position.speed.isFinite) {
      return;
    }

    if (position.latitude < -90 ||
        position.latitude > 90 ||
        position.longitude < -180 ||
        position.longitude > 180) {
      return;
    }

    final current = LatLng(position.latitude, position.longitude);

    final now = DateTime.now();

    final elapsedEnough =
        _lastLocationPushAt == null ||
        now.difference(_lastLocationPushAt!) >= _locationPushInterval;

    final movedEnough =
        _lastPushedLatLng == null ||
        const Distance().as(LengthUnit.Meter, current, _lastPushedLatLng!) >=
            _locationPushMinDistanceMeters;

    if (!elapsedEnough && !movedEnough) {
      return;
    }

    try {
      await _liveLocationService.updateLocation(
        rideId: rideId,
        uid: uid,
        displayName: _cachedUserName,
        role: _isLeader ? 'leader' : 'member',
        position: position,
      );

      if (_isLeader &&
          _currentRide?.status == RideStatus.active &&
          _isNavigating) {
        await _liveLocationService.recordRideLocation(
          rideId: rideId,
          uid: uid,
          position: position,
        );
      }

      _lastLocationPushAt = now;
      _lastPushedLatLng = current;
    } catch (error, stackTrace) {
      debugPrint(
        '[OpenTrail] Location telemetry write failed: '
        '$error',
      );

      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _performSearch(String query) async {
    _searchDebounce?.cancel();

    final requestId = ++_searchRequestId;

    if (query.trim().isEmpty) {
      if (!mounted || requestId != _searchRequestId) {
        return;
      }

      setState(() {
        _searchResults = [];
        _isSearching = false;
      });

      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted || requestId != _searchRequestId) {
        return;
      }

      setState(() {
        _isSearching = true;
      });

      try {
        final results = await _locationSearchService.searchPlaces(
          query,
          latitude: _currentPosition?.latitude,
          longitude: _currentPosition?.longitude,
        );

        if (!mounted || requestId != _searchRequestId) {
          return;
        }

        setState(() {
          _searchResults = results;
          _isSearching = false;
        });
      } catch (error) {
        debugPrint('[OpenTrail] Destination search failed: $error');

        if (!mounted || requestId != _searchRequestId) {
          return;
        }

        setState(() {
          _searchResults = [];
          _isSearching = false;
        });
      }
    });
  }

  Future<void> _onLocationSelected(LatLng destination, String label) async {
    if (_hasReachedDestination) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'End the current ride before '
            'changing the destination.',
          ),
        ),
      );

      return;
    }

    if (!_isLeader && _isCommunityRide) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Only the ride leader can change '
            'the expedition destination.',
          ),
        ),
      );

      return;
    }

    final position = _currentPosition;

    if (position == null) {
      return;
    }

    if (!position.latitude.isFinite || !position.longitude.isFinite) {
      return;
    }

    final shouldResumeNavigation =
        _isNavigating || (_currentRide?.isNavigating == true && _isLeader);

    final requestId = ++_destinationChangeRequestId;

    _closeSearch();

    try {
      await _navigationService.previewRoute(
        start: LatLng(position.latitude, position.longitude),
        destination: destination,
      );

      if (!mounted || requestId != _destinationChangeRequestId) {
        return;
      }

      if (widget.rideDocumentId != null) {
        await _rideService.updateDestination(
          widget.rideDocumentId!,
          destination: label,
          latitude: destination.latitude,
          longitude: destination.longitude,
        );
      }

      if (!mounted || requestId != _destinationChangeRequestId) {
        return;
      }

      final navigationState = _navigationService.state;

      var rawRoute = _cleanRoute(navigationState?.remainingRoute ?? const []);

      if (rawRoute.isEmpty) {
        rawRoute = [destination];
      } else {
        final lastPoint = rawRoute.last;

        final distance = const Distance().as(
          LengthUnit.Meter,
          lastPoint,
          destination,
        );

        if (distance > 5) {
          rawRoute.add(destination);
        }
      }

      final completedRoute = _cleanRoute(
        navigationState?.completedRoute ?? const [],
      );

      final displayedRoute = _anchorRouteToCurrentPosition(rawRoute);

      if (!mounted || requestId != _destinationChangeRequestId) {
        return;
      }

      setState(() {
        _searchedLocation = destination;
        _searchedLocationLabel = label;

        _searchResults = [];

        _hasReachedDestination = false;
        _arrivalHandled = false;

        _remainingRoute = displayedRoute;
        _completedRoute = completedRoute;

        _remainingDistanceMeters = navigationState?.remainingDistance;

        _remainingDurationSeconds = navigationState?.remainingDuration;

        _routeDistanceMeters = navigationState?.remainingDistance;

        _routeDurationSeconds = navigationState?.remainingDuration;

        _steps = List<NavigationStep>.from(navigationState?.steps ?? const []);

        final stepIndex = navigationState?.currentStepIndex ?? 0;

        _currentStep = _steps.isEmpty
            ? 0
            : stepIndex.clamp(0, _steps.length - 1);

        _distanceToNextTurn = navigationState?.distanceToNextStep ?? 0;

        _routeReceived = displayedRoute.isNotEmpty;
      });

      _lastNavigationRemainingRoute = List<LatLng>.of(rawRoute);

      _lastNavigationCompletedRoute = List<LatLng>.of(completedRoute);

      _lastBuiltDestinationKey =
          '${destination.latitude},'
          '${destination.longitude}';

      _lastCameraFollowPosition = null;

      if (displayedRoute.length > 1) {
        _animatedMapController.animatedFitCamera(
          cameraFit: CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(displayedRoute),
            padding: const EdgeInsets.all(60),
          ),
        );
      } else {
        _animatedMapController.animateTo(dest: destination, zoom: 16);
      }

      if (shouldResumeNavigation &&
          !_hasReachedDestination &&
          mounted &&
          requestId == _destinationChangeRequestId) {
        final started = await _startNavigationOnly();

        if (started &&
            _isLeader &&
            widget.rideDocumentId != null &&
            _currentRide?.isNavigating != true) {
          try {
            await _rideService.startRideNavigation(widget.rideDocumentId!);
          } catch (error) {
            debugPrint(
              '[OpenTrail] Failed to sync navigation after '
              'destination change: $error',
            );
          }
        }
      }
    } catch (error, stackTrace) {
      debugPrint('[OpenTrail] Unable to build route: $error');

      debugPrintStack(stackTrace: stackTrace);

      if (!mounted || requestId != _destinationChangeRequestId) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Unable to build route.')));
    }
  }

  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();

    _searchDebounce?.cancel();

    ++_searchRequestId;

    if (!mounted) {
      return;
    }

    setState(() {
      _showSearch = false;
      _isSearching = false;
      _searchQuery = "";
      _searchResults = [];
      _searchController.clear();
    });

    if (_isNavigating) {
      _showNavigationBanner();
    }
  }

  Future<void> _performWaypointSearch(String query) async {
    _waypointSearchDebounce?.cancel();

    final requestId = ++_waypointSearchRequestId;

    if (query.trim().isEmpty) {
      if (!mounted || requestId != _waypointSearchRequestId) {
        return;
      }

      setState(() {
        _waypointSearchResults = [];
        _isWaypointSearching = false;
      });

      return;
    }

    _waypointSearchDebounce = Timer(
      const Duration(milliseconds: 350),
      () async {
        if (!mounted || requestId != _waypointSearchRequestId) {
          return;
        }

        setState(() {
          _isWaypointSearching = true;
        });

        try {
          final results = await _locationSearchService.searchPlaces(
            query,
            latitude: _currentPosition?.latitude,
            longitude: _currentPosition?.longitude,
          );

          if (!mounted || requestId != _waypointSearchRequestId) {
            return;
          }

          setState(() {
            _waypointSearchResults = results;
            _isWaypointSearching = false;
          });
        } catch (error) {
          debugPrint('[OpenTrail] Waypoint search failed: $error');

          if (!mounted || requestId != _waypointSearchRequestId) {
            return;
          }

          setState(() {
            _waypointSearchResults = [];
            _isWaypointSearching = false;
          });
        }
      },
    );
  }

  void _closeWaypointSearch() {
    FocusManager.instance.primaryFocus?.unfocus();

    _waypointSearchDebounce?.cancel();

    ++_waypointSearchRequestId;

    _waypointSearchController.clear();

    if (!mounted) {
      return;
    }

    setState(() {
      _showWaypointSearch = false;
      _waypointSearchQuery = "";
      _waypointSearchResults = [];
      _isWaypointSearching = false;
    });
  }

  Future<void> _onAddWaypointPressed() async {
    await HapticFeedback.mediumImpact();

    if (!_isLeader || widget.rideDocumentId == null) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only the ride leader can add waypoints.'),
        ),
      );

      return;
    }

    if (_hasReachedDestination) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'End the ride before modifying '
            'the itinerary.',
          ),
        ),
      );

      return;
    }

    setState(() {
      _showWaypointSearch = true;
    });
  }

  Future<void> _onWaypointPlaceSelected(
    LatLng location,
    String locationName,
  ) async {
    _closeWaypointSearch();

    if (!mounted || widget.rideDocumentId == null) {
      return;
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddWaypointSheet(
        rideId: widget.rideDocumentId!,
        location: location,
        locationName: locationName,
      ),
    );
  }

  Future<void> _showWaypointInfo(WaypointModel waypoint) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WaypointInfoSheet(
        waypoint: waypoint,
        isLeader: _isLeader,
        onEdit: _isLeader ? () => _editWaypoint(waypoint) : null,
        onDelete: _isLeader ? () => _deleteWaypoint(waypoint) : null,
        onToggleCompleted: _isLeader
            ? () => _setWaypointCompleted(waypoint, !waypoint.completed)
            : null,
      ),
    );
  }

  Future<void> _editWaypoint(WaypointModel waypoint) async {
    Navigator.pop(context);

    if (widget.rideDocumentId == null) {
      return;
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddWaypointSheet(
        rideId: widget.rideDocumentId!,
        location: waypoint.location,
        locationName: waypoint.locationName,
        waypoint: waypoint,
      ),
    );
  }

  Future<void> _deleteWaypoint(WaypointModel waypoint) async {
    Navigator.pop(context);

    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: const Text("Delete waypoint?"),
          content: Text(
            "${waypoint.title} will be removed "
            "from this ride itinerary.",
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: const Text("Cancel"),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(context, true),
              child: const Text("Delete"),
            ),
          ],
        );
      },
    );

    if (confirmed != true || widget.rideDocumentId == null) {
      return;
    }

    try {
      await _waypointService.deleteWaypoint(
        rideId: widget.rideDocumentId!,
        waypointId: waypoint.id,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  Future<void> _setWaypointCompleted(
    WaypointModel waypoint,
    bool completed,
  ) async {
    Navigator.pop(context);

    if (widget.rideDocumentId == null) {
      return;
    }

    try {
      await _waypointService.setWaypointCompleted(
        rideId: widget.rideDocumentId!,
        waypointId: waypoint.id,
        completed: completed,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  void _listenToWaypoints() {
    if (widget.rideDocumentId == null) {
      return;
    }

    _waypointSubscription = _waypointsStream.listen((waypoints) {
      if (!mounted) {
        return;
      }

      setState(() {
        _waypoints = List<WaypointModel>.unmodifiable(waypoints);

        if (_currentRide != null) {
          _currentRide = _currentRide!.copyWith(
            waypoints: List<WaypointModel>.from(waypoints),
          );
        }
      });
    }, onError: (_) {});
  }

  void _listenToConvoy() {
    if (widget.rideDocumentId == null) {
      return;
    }

    _memberLocationsSubscription = _ridersStream.listen((riders) {
      if (!mounted) {
        return;
      }

      final selfId = _rideService.currentUserId;

      setState(() {
        _allRiders = riders;

        _otherRiders = riders
            .where((rider) => rider.userId != selfId && rider.hasLocation)
            .toList();
      });

      _scheduleLeaderRouteRefresh();
    }, onError: (_) {});
  }

  LatLng? get _leaderLatLng {
    final leaderId = _currentRide?.leaderId ?? widget.initialRide?.leaderId;

    final currentUserId = _rideService.currentUserId;

    if (leaderId != null &&
        leaderId == currentUserId &&
        _currentPosition != null) {
      return LatLng(_currentPosition!.latitude, _currentPosition!.longitude);
    }

    for (final rider in _otherRiders) {
      if ((leaderId != null && rider.userId == leaderId) ||
          rider.role == 'leader') {
        if (!rider.hasLocation) {
          continue;
        }

        return LatLng(rider.latitude!, rider.longitude!);
      }
    }

    return null;
  }

  List<MapEntry<String, LatLng>> get _convoyRouteTargets {
    final currentUserId = _rideService.currentUserId;

    final leaderId = _currentRide?.leaderId ?? widget.initialRide?.leaderId;

    final targets = <MapEntry<String, LatLng>>[];

    for (final rider in _otherRiders) {
      if (rider.role == 'leader' ||
          rider.userId == leaderId ||
          !rider.hasLocation) {
        continue;
      }

      targets.add(
        MapEntry(rider.userId, LatLng(rider.latitude!, rider.longitude!)),
      );
    }

    if (currentUserId != null &&
        currentUserId != leaderId &&
        _currentPosition != null) {
      targets.add(
        MapEntry(
          currentUserId,
          LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
        ),
      );
    }

    return targets;
  }

  bool _leaderRouteEndpointsChanged(
    LatLng leader,
    List<MapEntry<String, LatLng>> targets,
  ) {
    final lastLeader = _lastLeaderRouteLeader;

    final distance = const Distance();

    if (lastLeader == null ||
        distance.as(LengthUnit.Meter, leader, lastLeader) >
            _leaderRouteEndpointMinDistanceMeters) {
      return true;
    }

    if (targets.length != _lastLeaderRouteTargets.length) {
      return true;
    }

    for (final target in targets) {
      final lastTarget = _lastLeaderRouteTargets[target.key];

      if (lastTarget == null ||
          distance.as(LengthUnit.Meter, target.value, lastTarget) >
              _leaderRouteEndpointMinDistanceMeters) {
        return true;
      }
    }

    return false;
  }

  void _rememberLeaderRouteEndpoints(
    LatLng leader,
    List<MapEntry<String, LatLng>> targets,
  ) {
    _lastLeaderRouteLeader = leader;

    _lastLeaderRouteTargets
      ..clear()
      ..addEntries(targets);
  }

  void _clearLeaderRouteEndpoints() {
    _lastLeaderRouteLeader = null;
    _lastLeaderRouteTargets.clear();
  }

  void _scheduleLeaderRouteRefresh() {
    if (widget.rideDocumentId == null || !mounted) {
      return;
    }

    final now = DateTime.now();

    final lastRefresh = _lastLeaderRouteRefreshAt;

    final delay =
        lastRefresh == null ||
            now.difference(lastRefresh) >= _leaderRouteRefreshInterval
        ? Duration.zero
        : _leaderRouteRefreshInterval - now.difference(lastRefresh);

    _leaderRouteRefreshTimer?.cancel();

    _leaderRouteRefreshTimer = Timer(delay, () {
      _leaderRouteRefreshTimer = null;

      unawaited(_loadAllLeaderRoutes());
    });
  }

  Future<void> _loadAllLeaderRoutes() async {
    if (_isLoadingLeaderRoutes) {
      _needsLeaderRouteRefresh = true;
      return;
    }

    _isLoadingLeaderRoutes = true;

    final requestId = ++_leaderRouteRequestId;

    final leader = _leaderLatLng;
    final targets = _convoyRouteTargets;

    try {
      if (leader == null || targets.isEmpty) {
        _clearLeaderRouteEndpoints();

        if (!mounted) {
          return;
        }

        setState(() {
          _leaderRoutes.clear();
        });

        return;
      }

      if (_leaderRoutes.isNotEmpty &&
          !_leaderRouteEndpointsChanged(leader, targets)) {
        return;
      }

      _lastLeaderRouteRefreshAt = DateTime.now();

      final routes = <String, List<LatLng>>{};

      for (final target in targets) {
        try {
          final route = await _routeService.getRoute(
            start: leader,
            end: target.value,
          );

          final geometry = _cleanRoute(route.geometry);

          if (geometry.isNotEmpty) {
            routes[target.key] = geometry;
          }
        } catch (error) {
          debugPrint('[OpenTrail] Convoy route failed: $error');
        }

        if (!mounted || requestId != _leaderRouteRequestId) {
          return;
        }
      }

      if (!mounted || requestId != _leaderRouteRequestId) {
        return;
      }

      _rememberLeaderRouteEndpoints(leader, targets);

      setState(() {
        _leaderRoutes
          ..clear()
          ..addAll(routes);
      });
    } finally {
      _isLoadingLeaderRoutes = false;

      if (_needsLeaderRouteRefresh) {
        _needsLeaderRouteRefresh = false;

        _scheduleLeaderRouteRefresh();
      }
    }
  }

  bool get _isSOSActive {
    return _allRiders.any((rider) => rider.isSOS);
  }

  bool get _mySOSActive {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      return false;
    }

    return _allRiders.any((rider) => rider.userId == uid && rider.isSOS);
  }

  List<RiderLocationModel> get _activeSOSRiders {
    return _allRiders.where((rider) => rider.isSOS).toList();
  }

  Future<void> _toggleSOS() async {
    if (widget.rideDocumentId == null) {
      return;
    }

    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      return;
    }

    final newState = !_mySOSActive;

    try {
      await HapticFeedback.heavyImpact();

      if (mounted) {
        setState(() {
          _sosOverlayKey = UniqueKey();
        });
      }

      await _liveLocationService.setSOS(
        rideId: widget.rideDocumentId!,
        uid: uid,
        active: newState,
      );
    } catch (error) {
      debugPrint('[OpenTrail] SOS update failed: $error');

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Failed to update SOS.")));
    }
  }

  void _cacheUserProfile() {
    final user = FirebaseAuth.instance.currentUser;

    if (user?.displayName?.trim().isNotEmpty == true) {
      _cachedUserName = user!.displayName!;
    }
  }

  String get _stateCacheKey => widget.rideDocumentId ?? '__standalone_map__';

  void _restoreCachedState() {
    final snapshot = _stateCache[_stateCacheKey];

    if (snapshot == null) {
      return;
    }

    _restoredFromCache = true;

    _currentRide = snapshot.currentRide ?? widget.initialRide;

    _currentPosition = snapshot.currentPosition;

    _searchedLocation = snapshot.searchedLocation;

    _remainingRoute = List.of(snapshot.remainingRoute);

    _completedRoute = List.of(snapshot.completedRoute);

    _meetingPoint = snapshot.meetingPoint;

    _meetingPointRoute = List.of(snapshot.meetingPointRoute);

    _restoredMapCenter = snapshot.mapCenter;

    _restoredMapZoom = snapshot.mapZoom;

    _routeDistanceMeters = snapshot.routeDistanceMeters;

    _routeDurationSeconds = snapshot.routeDurationSeconds;

    _remainingDistanceMeters = snapshot.remainingDistanceMeters;

    _remainingDurationSeconds = snapshot.remainingDurationSeconds;

    _isNavigating = false;

    _hasReachedDestination = snapshot.hasReachedDestination;

    _routeReceived = snapshot.routeReceived;

    _steps = List.of(snapshot.steps);

    _currentStep = snapshot.currentStep;

    _distanceToNextTurn = snapshot.distanceToNextTurn;

    _showTurnBanner = snapshot.showTurnBanner;

    _isSearching = snapshot.isSearching;

    _searchQuery = snapshot.searchQuery;

    _searchController.text = snapshot.searchQuery;

    _leaderRoutes
      ..clear()
      ..addEntries(
        snapshot.leaderRoutes.entries.map(
          (entry) => MapEntry(entry.key, List<LatLng>.of(entry.value)),
        ),
      );

    _allRiders = List.of(snapshot.allRiders);

    _otherRiders = List.of(snapshot.otherRiders);

    _searchedLocationLabel = snapshot.searchedLocationLabel;

    _lastBuiltDestinationKey = snapshot.lastBuiltDestinationKey;

    _lastNavigationRemainingRoute = List<LatLng>.of(_remainingRoute);

    _lastNavigationCompletedRoute = List<LatLng>.of(_completedRoute);

    if (_currentPosition != null) {
      _lastRenderedPosition = LatLng(
        _currentPosition!.latitude,
        _currentPosition!.longitude,
      );
    }

    if (_currentRide?.status == RideStatus.ended) {
      _isNavigating = false;
      _hasReachedDestination = false;
    }
  }

  void _persistState() {
    LatLng? mapCenter = _restoredMapCenter;

    double? mapZoom = _restoredMapZoom;

    try {
      final camera = _animatedMapController.mapController.camera;

      mapCenter = camera.center;
      mapZoom = camera.zoom;
    } catch (_) {}

    _stateCache[_stateCacheKey] = _MapPageSnapshot(
      currentRide: _currentRide,
      currentPosition: _currentPosition,
      searchedLocation: _searchedLocation,
      remainingRoute: List.of(_remainingRoute),
      completedRoute: List.of(_completedRoute),
      meetingPoint: _meetingPoint,
      meetingPointRoute: List.of(_meetingPointRoute),
      mapCenter: mapCenter,
      mapZoom: mapZoom,
      routeDistanceMeters: _routeDistanceMeters,
      routeDurationSeconds: _routeDurationSeconds,
      remainingDistanceMeters: _remainingDistanceMeters,
      remainingDurationSeconds: _remainingDurationSeconds,
      hasReachedDestination: _hasReachedDestination,
      routeReceived: _routeReceived,
      steps: List.of(_steps),
      currentStep: _currentStep,
      distanceToNextTurn: _distanceToNextTurn,
      showTurnBanner: _showTurnBanner,
      isSearching: _isSearching,
      searchQuery: _searchQuery,
      otherRiders: List.of(_otherRiders),
      leaderRoutes: {
        for (final entry in _leaderRoutes.entries)
          entry.key: List<LatLng>.of(entry.value),
      },
      allRiders: List.of(_allRiders),
      searchedLocationLabel: _searchedLocationLabel,
      lastBuiltDestinationKey: _lastBuiltDestinationKey,
    );
  }

  LatLng get _initialMapCenter {
    if (_restoredMapCenter != null) {
      return _restoredMapCenter!;
    }

    if (_searchedLocation != null) {
      return _searchedLocation!;
    }

    if (_meetingPoint != null) {
      return _meetingPoint!;
    }

    if (_currentPosition != null) {
      return LatLng(_currentPosition!.latitude, _currentPosition!.longitude);
    }

    return const LatLng(9.9312, 76.2673);
  }

  double get _initialMapZoom => _restoredMapZoom ?? 16;

  String get _routeDistanceLabel {
    final meters = _remainingDistanceMeters ?? 0;

    if (meters >= 1000) {
      return "${(meters / 1000).toStringAsFixed(meters >= 10000 ? 0 : 1)} km";
    }

    return "${meters.round()} m";
  }

  String get _routeDurationLabel {
    final seconds = _remainingDurationSecondsSafe.round();

    if (seconds <= 0) {
      return "0 min";
    }

    final minutes = (seconds / 60).ceil();

    if (minutes < 60) {
      return "$minutes min";
    }

    final hours = minutes ~/ 60;

    final remainingMinutes = minutes % 60;

    if (remainingMinutes == 0) {
      return "$hours hr";
    }

    return "$hours hr "
        "$remainingMinutes min";
  }

  double get _remainingDurationSecondsSafe => _remainingDurationSeconds ?? 0;

  @override
  void dispose() {
    _persistState();

    ++_rideRouteRequestId;
    ++_meetingRouteRequestId;
    ++_destinationChangeRequestId;
    ++_searchRequestId;
    ++_waypointSearchRequestId;
    ++_leaderRouteRequestId;
    ++_rideListenerRequestId;

    _searchController.dispose();
    _waypointSearchController.dispose();

    _positionSubscription?.cancel();

    _navigationService.removeListener(_handleNavigationStateChanged);

    _navigationService.dispose();

    _memberLocationsSubscription?.cancel();
    _rideSubscription?.cancel();
    _waypointSubscription?.cancel();

    _turnBannerTimer?.cancel();
    _leaderRouteRefreshTimer?.cancel();

    _searchDebounce?.cancel();
    _waypointSearchDebounce?.cancel();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _rideService.currentUserId;

    if (currentUserId == null) {
      return const SizedBox.shrink();
    }

    return PopScope(
      canPop: !_showSearch && !_showWaypointSearch,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (_showSearch) {
            _closeSearch();
            return;
          }

          if (_showWaypointSearch) {
            _closeWaypointSearch();
            return;
          }
        }
      },
      child: GlassScaffold(
        body: Stack(
          children: [
            MapView(
              mapController: _animatedMapController.mapController,
              initialCenter: _initialMapCenter,
              initialZoom: _initialMapZoom,
              isSatelliteMode: isSatelliteMode,
              currentPosition: _currentPosition,
              navigationPosition: null,
              searchedLocation: _searchedLocation,
              completedRoute: _completedRoute,
              remainingRoute: _remainingRoute,
              otherRiders: _otherRiders,
              leaderRoutes: _leaderRoutes,
              waypoints: _waypoints,
              onWaypointTap: _showWaypointInfo,
              cachedUserName: _cachedUserName,
              isLeader: _isLeader,
              meetingPoint: _meetingPoint,
              meetingPointRoute: _meetingPointRoute,
            ),

            Positioned.fill(
              child: SOSOverlay(
                key: _sosOverlayKey,
                active: _isSOSActive,
                riders: _activeSOSRiders,
              ),
            ),

            if (!_isLoadingLocation && !_isLocationServiceDisabled)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      SizedBox(
                        height: 72,
                        child: Stack(
                          alignment: Alignment.topCenter,
                          children: [
                            AnimatedOpacity(
                              opacity: (!_showSearch && !_showWaypointSearch)
                                  ? 1
                                  : 0,
                              duration: const Duration(milliseconds: 200),
                              child: IgnorePointer(
                                ignoring: _showSearch || _showWaypointSearch,
                                child: RideInfoCard(
                                  ride: _currentRide,
                                  distance: _routeDistanceLabel,
                                  duration: _routeDurationLabel,
                                  navigationService: _navigationService,
                                  riders: _allRiders,
                                  currentUserName: _cachedUserName,
                                  currentUserId: currentUserId,
                                  isLeader: _isLeader,
                                  isNavigating: _isNavigating,
                                ),
                              ),
                            ),

                            AnimatedOpacity(
                              opacity: _showSearch ? 1 : 0,
                              duration: const Duration(milliseconds: 200),
                              child: IgnorePointer(
                                ignoring: !_showSearch,
                                child: InlineSearchBar(
                                  controller: _searchController,
                                  searchQuery: _searchQuery,
                                  onChanged: (value) {
                                    setState(() {
                                      _searchQuery = value;
                                    });

                                    _performSearch(value);
                                  },
                                  onCloseSearch: _closeSearch,
                                ),
                              ),
                            ),

                            AnimatedOpacity(
                              opacity: _showWaypointSearch ? 1 : 0,
                              duration: const Duration(milliseconds: 200),
                              child: IgnorePointer(
                                ignoring: !_showWaypointSearch,
                                child: WaypointSearchBar(
                                  controller: _waypointSearchController,
                                  searchQuery: _waypointSearchQuery,
                                  onChanged: (value) {
                                    setState(() {
                                      _waypointSearchQuery = value;
                                    });

                                    _performWaypointSearch(value);
                                  },
                                  onClose: _closeWaypointSearch,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      AnimatedSize(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.fastOutSlowIn,
                        child:
                            (_showWaypointSearch &&
                                _waypointSearchQuery.trim().length >= 2)
                            ? Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: WaypointSearchResults(
                                  places: _waypointSearchResults,
                                  isLoading: _isWaypointSearching,
                                  onPlaceSelected: _onWaypointPlaceSelected,
                                ),
                              )
                            : const SizedBox(width: double.infinity, height: 0),
                      ),

                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: NavigationBanner(
                          key: const ValueKey('navigation_banner'),
                          isVisible:
                              _isNavigating &&
                              !_isSearching &&
                              !_showSearch &&
                              !_showWaypointSearch &&
                              _steps.isNotEmpty &&
                              _showTurnBanner,
                          step: _steps.isEmpty ? null : _steps[_currentStep],
                          distanceToNextTurn: _distanceToNextTurn,
                        ),
                      ),

                      AnimatedSize(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.fastOutSlowIn,
                        child: (_showSearch && _searchQuery.trim().length >= 2)
                            ? Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: InlineSearchResults(
                                  places: _searchResults,
                                  isLoading: _isSearching,
                                  onPlaceSelected: _onLocationSelected,
                                ),
                              )
                            : const SizedBox(width: double.infinity, height: 0),
                      ),

                      const Spacer(),

                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child:
                            (_hasReachedDestination &&
                                _isLeader &&
                                !_showSearch &&
                                !_showWaypointSearch)
                            ? Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 52,
                                  child: GlassButton(
                                    icon: const Icon(Icons.flag_rounded),
                                    label: "End Ride",
                                    shape: LiquidRoundedRectangle(
                                      borderRadius: 12,
                                    ),
                                    onTap: _endRide,
                                  ),
                                ),
                              )
                            : const SizedBox(key: ValueKey('no_end_ride')),
                      ),

                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) {
                          return FadeTransition(
                            opacity: animation,
                            child: ScaleTransition(
                              scale: Tween<double>(
                                begin: 0.9,
                                end: 1.0,
                              ).animate(animation),
                              child: child,
                            ),
                          );
                        },
                        child: (!_showSearch && !_showWaypointSearch)
                            ? FloatingControlBar(
                                key: ValueKey(
                                  _isLeader
                                      ? 'leader_toolbar'
                                      : 'rider_toolbar',
                                ),
                                isLeader: _isLeader,
                                isSatelliteMode: isSatelliteMode,
                                isNavigating: _isNavigating,
                                onSearch: () async {
                                  if (!_isLeader) {
                                    return;
                                  }

                                  if (_hasReachedDestination) {
                                    return;
                                  }

                                  setState(() {
                                    _showSearch = true;
                                  });
                                },
                                onToggleSatellite: () {
                                  setState(() {
                                    isSatelliteMode = !isSatelliteMode;
                                  });
                                },
                                onNavigation: () async {
                                  if (_hasReachedDestination) {
                                    if (!mounted) {
                                      return;
                                    }

                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'You have reached the '
                                          'destination. End the ride '
                                          'to finish.',
                                        ),
                                      ),
                                    );

                                    return;
                                  }

                                  if (_isNavigating) {
                                    await stopNavigation();
                                  } else {
                                    await startNavigation();
                                  }
                                },
                                onCenterLocation: () {
                                  final position = _currentPosition;

                                  if (position == null) {
                                    return;
                                  }

                                  _animatedMapController.animateTo(
                                    dest: LatLng(
                                      position.latitude,
                                      position.longitude,
                                    ),
                                    zoom: 18,
                                  );
                                },
                                onAddWaypoint: () async {
                                  if (!_isLeader) {
                                    return;
                                  }

                                  await _onAddWaypointPressed();
                                },
                                onSos: _toggleSOS,
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('empty_toolbar'),
                              ),
                      ),
                    ],
                  ),
                ),
              ),

            if (_isLoadingLocation)
              GlassContainer(
                useOwnLayer: true,
                settings: const LiquidGlassSettings(
                  thickness: 15,
                  blur: 5,
                  refractiveIndex: 15.12,
                ),
                child: const Center(
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                ),
              ),

            if (_isLocationServiceDisabled)
              GlassCard(
                settings: const LiquidGlassSettings(
                  thickness: 15,
                  blur: 5,
                  refractiveIndex: 15.12,
                ),
                width: double.infinity,
                height: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      CupertinoIcons.location_slash,
                      color: Colors.white38,
                      size: 44,
                    ),

                    const SizedBox(height: 24),

                    const Text(
                      "Location Services Disabled",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),

                    const SizedBox(height: 8),

                    const Text(
                      "Open Trail requires device system GPS access to calculate real-time navigation streams and manage team telemetry.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),

                    const SizedBox(height: 32),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: GlassButton(
                        icon: const Icon(Icons.location_on_outlined),
                        label: "Turn on Location",
                        shape: LiquidRoundedRectangle(borderRadius: 50),
                        onTap: () async {
                          await HapticFeedback.heavyImpact();

                          await Geolocator.openLocationSettings();

                          if (mounted) {
                            unawaited(_initializeLocation());
                          }
                        },
                      ),
                    ),

                    const SizedBox(height: 16),

                    GlassButton(
                      icon: const Icon(Icons.replay_outlined),
                      onTap: () => unawaited(_initializeLocation()),
                      label: "Retry Connection",
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MapPageSnapshot {
  const _MapPageSnapshot({
    required this.currentRide,
    required this.currentPosition,
    required this.searchedLocation,
    required this.remainingRoute,
    required this.completedRoute,
    required this.meetingPoint,
    required this.meetingPointRoute,
    required this.mapCenter,
    required this.mapZoom,
    required this.routeDistanceMeters,
    required this.routeDurationSeconds,
    required this.remainingDistanceMeters,
    required this.remainingDurationSeconds,
    required this.hasReachedDestination,
    required this.routeReceived,
    required this.steps,
    required this.currentStep,
    required this.distanceToNextTurn,
    required this.showTurnBanner,
    required this.isSearching,
    required this.searchQuery,
    required this.otherRiders,
    required this.leaderRoutes,
    required this.allRiders,
    required this.searchedLocationLabel,
    required this.lastBuiltDestinationKey,
  });

  final RideModel? currentRide;

  final Position? currentPosition;

  final LatLng? searchedLocation;

  final List<LatLng> remainingRoute;

  final List<LatLng> completedRoute;

  final LatLng? meetingPoint;

  final List<LatLng> meetingPointRoute;

  final LatLng? mapCenter;

  final double? mapZoom;

  final double? routeDistanceMeters;

  final double? routeDurationSeconds;

  final double? remainingDistanceMeters;

  final double? remainingDurationSeconds;

  final bool hasReachedDestination;

  final bool routeReceived;

  final List<NavigationStep> steps;

  final int currentStep;

  final double distanceToNextTurn;

  final bool showTurnBanner;

  final bool isSearching;

  final String searchQuery;

  final List<RiderLocationModel> otherRiders;

  final Map<String, List<LatLng>> leaderRoutes;

  final List<RiderLocationModel> allRiders;

  final String? searchedLocationLabel;

  final String? lastBuiltDestinationKey;
}
