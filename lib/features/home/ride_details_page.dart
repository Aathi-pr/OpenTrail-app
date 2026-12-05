import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:open_trail/features/maps/map_page.dart';
import 'package:open_trail/models/ride_model.dart';
import 'package:open_trail/models/waypoint_model.dart';
import 'package:open_trail/models/wikimedia_photo.dart';
import 'package:open_trail/services/ride_service.dart';
import 'package:open_trail/services/wikimedia_photo_service.dart';

const Color _black = Color(0xFF050505);
const Color _surface = Color(0xFF0C0C0C);
const Color _surfaceRaised = Color(0xFF111111);
const Color _white = Color(0xFFF5F5F2);
const Color _secondary = Color(0xFFA1A1A1);
const Color _muted = Color(0xFF656565);
const Color _border = Color(0xFF242424);

const double _radius = 8;

class RideDetailsPage extends StatefulWidget {
  const RideDetailsPage({
    super.key,
    required this.rideDocumentId,
    required this.ride,
  });

  final String rideDocumentId;
  final RideModel ride;

  @override
  State<RideDetailsPage> createState() => _RideDetailsPageState();
}

class _RideDetailsPageState extends State<RideDetailsPage> {
  final RideService _rideService = RideService();
  final WikimediaPhotoService _photoService = WikimediaPhotoService();

  late RideModel _ride;

  StreamSubscription<RideModel?>? _rideSubscription;

  Future<WikimediaPhoto?>? _photoFuture;
  String? _photoKey;

  Map<String, dynamic>? _analytics;
  bool _analyticsLoading = false;

  @override
  void initState() {
    super.initState();

    _ride = widget.ride;

    _loadDestinationPhoto(_ride);

    if (!_isActive) {
      _loadAnalytics();
    }

    _rideSubscription = _rideService
        .watchRide(widget.rideDocumentId)
        .listen(
          _onRideUpdate,
          onError: (Object error) {
            debugPrint('RideDetailsPage ride stream error: $error');
          },
        );
  }

  void _onRideUpdate(RideModel? updatedRide) {
    if (!mounted || updatedRide == null) {
      return;
    }

    final previousPhotoKey = _destinationPhotoKey(_ride);
    final nextPhotoKey = _destinationPhotoKey(updatedRide);

    final becameCompleted =
        _ride.status == RideStatus.active &&
        updatedRide.status != RideStatus.active;

    setState(() {
      _ride = updatedRide;
    });

    if (previousPhotoKey != nextPhotoKey) {
      _loadDestinationPhoto(updatedRide);
    }

    if (becameCompleted) {
      _loadAnalytics();
    }
  }

  Future<void> _loadAnalytics() async {
    if (_ride.status == RideStatus.active) {
      return;
    }

    if (_analyticsLoading) {
      return;
    }

    setState(() {
      _analyticsLoading = true;
    });

    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('rides')
          .doc(widget.rideDocumentId)
          .get();

      if (!mounted) {
        return;
      }

      final data = snapshot.data();

      final rawAnalytics = data?['analytics'];

      if (rawAnalytics is Map) {
        setState(() {
          _analytics = Map<String, dynamic>.from(rawAnalytics);
          _analyticsLoading = false;
        });
      } else {
        setState(() {
          _analytics = null;
          _analyticsLoading = false;
        });
      }
    } catch (error) {
      debugPrint('RideDetailsPage analytics error: $error');

      if (!mounted) {
        return;
      }

      setState(() {
        _analytics = null;
        _analyticsLoading = false;
      });
    }
  }

  void _loadDestinationPhoto(RideModel ride) {
    final key = _destinationPhotoKey(ride);

    if (_photoKey == key) {
      return;
    }

    _photoKey = key;

    final latitude = ride.destinationLatitude;
    final longitude = ride.destinationLongitude;
    final destination = ride.destination?.trim();

    if (latitude != null &&
        longitude != null &&
        _validCoordinate(latitude, longitude)) {
      _photoFuture = _photoService.findDestinationPhoto(
        latitude: latitude,
        longitude: longitude,
        destinationName: destination,
      );

      return;
    }

    if (destination != null && destination.isNotEmpty) {
      _photoFuture = _photoService.findDestinationPhotoByName(destination);

      return;
    }

    _photoFuture = Future<WikimediaPhoto?>.value(null);
  }

  String _destinationPhotoKey(RideModel ride) {
    return [
      ride.destinationLatitude,
      ride.destinationLongitude,
      ride.destination?.trim(),
    ].join('|');
  }

  bool _validCoordinate(double latitude, double longitude) {
    if (latitude == 0 && longitude == 0) {
      return false;
    }

    return latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;
  }

  @override
  void dispose() {
    _rideSubscription?.cancel();
    super.dispose();
  }

  bool get _isActive {
    return _ride.status == RideStatus.active;
  }

  List<WaypointModel> get _waypoints {
    final points = List<WaypointModel>.from(
      _ride.waypoints ?? const <WaypointModel>[],
    );

    points.sort((a, b) {
      final order = a.order.compareTo(b.order);

      if (order != 0) {
        return order;
      }

      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return points;
  }

  int get _completedStops {
    return _waypoints.where((waypoint) => waypoint.completed).length;
  }

  WaypointModel? get _nextWaypoint {
    for (final waypoint in _waypoints) {
      if (!waypoint.completed) {
        return waypoint;
      }
    }

    return null;
  }

  String get _destination {
    final value = _ride.destination?.trim();

    if (value == null || value.isEmpty) {
      return 'Destination not set';
    }

    return value;
  }

  String get _title {
    final communityTitle = _ride.communityRideTitle?.trim();

    if (communityTitle != null && communityTitle.isNotEmpty) {
      return communityTitle;
    }

    final destination = _ride.destination?.trim();

    if (destination != null && destination.isNotEmpty) {
      return 'Ride to $_destination';
    }

    return 'Open Ride';
  }

  String get _leader {
    final value = _ride.leaderName.trim();

    if (value.isEmpty) {
      return 'Unknown rider';
    }

    return value;
  }

  String get _start {
    final value = _ride.meetingPoint?.trim();

    if (value == null || value.isEmpty) {
      return 'Starting point';
    }

    return value;
  }

  int get _riderCount {
    return _ride.memberCount < 0 ? 0 : _ride.memberCount;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _black,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: _DestinationHero(
              photoFuture: _photoFuture,
              destination: _destination,
              title: _title,
              active: _isActive,
            ),
          ),

          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 40),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildRiders(),

                const SizedBox(height: 32),

                _buildProgress(),

                if (_isActive && _waypoints.isNotEmpty) ...[
                  const SizedBox(height: 34),
                  _buildRouteTimeline(),
                ],

                if (_nextWaypoint != null && _isActive) ...[
                  const SizedBox(height: 38),
                  _buildNextStop(),
                ],

                const SizedBox(height: 44),

                _buildRideMetadata(),

                if (_isActive) ...[
                  const SizedBox(height: 58),
                  _buildPrimaryAction(),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRiders() {
    return _RiderStack(
      riderCount: _riderCount,
      leader: _leader,
      onTap: _showRidersSheet,
    );
  }

  void _showRidersSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(.78),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) {
        return _RidersBottomSheet(leader: _leader, memberCount: _riderCount);
      },
    );
  }

  Widget _buildProgress() {
    if (!_isActive) {
      return _buildAnalytics();
    }

    if (_waypoints.isEmpty) {
      return const _ProgressBlock(
        label: 'RIDE STATUS',
        value: 'ACTIVE',
        description: 'RIDE IN PROGRESS',
      );
    }

    final total = _waypoints.length;

    final progress = total == 0 ? 0.0 : _completedStops / total;

    return _ProgressBlock(
      label: 'WAYPOINT PROGRESS',
      value: '$_completedStops OF $total',
      description: 'STOPS COMPLETED',
      progress: progress,
    );
  }

  Widget _buildAnalytics() {
    if (_analyticsLoading) {
      return const _AnalyticsLoading();
    }

    final analytics = _analytics;

    if (analytics == null) {
      return const _AnalyticsUnavailable();
    }

    final distanceMeters = _number(analytics['distanceMeters']);

    final durationSeconds = _number(analytics['durationSeconds']);

    final movingTimeSeconds = _number(analytics['movingTimeSeconds']);

    final stoppedTimeSeconds = _number(analytics['stoppedTimeSeconds']);

    final averageSpeedKmh = _number(analytics['averageSpeedKmh']);

    final maxSpeedKmh = _number(analytics['maxSpeedKmh']);

    final completedWaypoints = _int(analytics['completedWaypoints']);

    final totalWaypoints = _int(analytics['totalWaypoints']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'RIDE ANALYTICS',
          style: TextStyle(
            color: _muted,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),

        const SizedBox(height: 10),

        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              _formatDistance(distanceMeters),
              style: GoogleFonts.instrumentSerif(
                color: _white,
                fontSize: 46,
                height: .95,
                fontWeight: FontWeight.w400,
                fontStyle: FontStyle.italic,
              ),
            ),

            const SizedBox(width: 9),

            const Padding(
              padding: EdgeInsets.only(bottom: 5),
              child: Text(
                'KM',
                style: TextStyle(
                  color: _muted,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 24),

        const Divider(height: 1, thickness: 1, color: _border),

        _AnalyticsRow(
          label: 'DURATION',
          value: _formatDuration(durationSeconds),
        ),

        _AnalyticsRow(
          label: 'MOVING',
          value: _formatDuration(movingTimeSeconds),
        ),

        _AnalyticsRow(
          label: 'STOPPED',
          value: _formatDuration(stoppedTimeSeconds),
        ),

        _AnalyticsRow(
          label: 'AVERAGE SPEED',
          value: '${averageSpeedKmh.toStringAsFixed(1)} KM/H',
        ),

        _AnalyticsRow(
          label: 'TOP SPEED',
          value: '${maxSpeedKmh.toStringAsFixed(1)} KM/H',
        ),

        if (totalWaypoints > 0)
          _AnalyticsRow(
            label: 'WAYPOINTS',
            value: '$completedWaypoints / $totalWaypoints',
          ),
      ],
    );
  }

  double _number(dynamic value) {
    if (value is num) {
      return value.toDouble();
    }

    return double.tryParse(value?.toString() ?? '') ?? 0;
  }

  int _int(dynamic value) {
    if (value is num) {
      return value.toInt();
    }

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  String _formatDistance(double meters) {
    if (meters < 1000) {
      return meters.toStringAsFixed(0);
    }

    return (meters / 1000).toStringAsFixed(1);
  }

  String _formatDuration(double seconds) {
    final totalSeconds = seconds.round();

    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;

    if (hours > 0) {
      return '${hours}h '
          '${minutes.toString().padLeft(2, '0')}m';
    }

    return '${minutes}m';
  }

  Widget _buildRouteTimeline() {
    return _RouteTimeline(
      start: _start,
      destination: _destination,
      waypoints: _waypoints,
      active: _isActive,
    );
  }

  Widget _buildNextStop() {
    final waypoint = _nextWaypoint!;

    final title = waypoint.title.trim().isEmpty
        ? waypoint.categoryLabel
        : waypoint.title.trim();

    final location = waypoint.locationName.trim();

    return _NextStop(
      title: title,
      location: location,
      icon: waypoint.categoryIcon,
      onTap: _continueRide,
    );
  }

  Widget _buildRideMetadata() {
    return Column(
      children: [
        const Divider(height: 1, thickness: 1, color: _border),

        _MetadataRow(label: 'LEADER', value: _leader),

        _MetadataRow(
          label: 'RIDE ID',
          value: _ride.rideId.trim().isEmpty
              ? widget.rideDocumentId
              : _ride.rideId,
          copyable: true,
          onCopy: _copyRideId,
        ),

        _MetadataRow(
          label: 'TYPE',
          value: _ride.isCommunityRide ? 'Community ride' : 'Private ride',
        ),

        if (_ride.createdAt != null)
          _MetadataRow(label: 'CREATED', value: _formatDate(_ride.createdAt!)),
      ],
    );
  }

  Future<void> _copyRideId() async {
    final value = _ride.rideId.trim().isEmpty
        ? widget.rideDocumentId
        : _ride.rideId;

    await Clipboard.setData(ClipboardData(text: value));

    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Ride ID copied'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();

    final day = local.day.toString().padLeft(2, '0');

    final month = local.month.toString().padLeft(2, '0');

    return '$day/$month/${local.year}';
  }

  Widget _buildPrimaryAction() {
    return _PrimaryRideAction(active: _isActive, onTap: _continueRide);
  }

  Future<void> _continueRide() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            MapPage(rideDocumentId: widget.rideDocumentId, initialRide: _ride),
      ),
    );
  }
}

class _DestinationHero extends StatelessWidget {
  const _DestinationHero({
    required this.photoFuture,
    required this.destination,
    required this.title,
    required this.active,
  });

  final Future<WikimediaPhoto?>? photoFuture;

  final String destination;
  final String title;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _heroHeight(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _HeroImage(photoFuture: photoFuture),

          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    _black.withOpacity(.30),
                    Colors.transparent,
                    _black.withOpacity(.92),
                  ],
                  stops: const [0.0, 0.42, 1.0],
                ),
              ),
            ),
          ),

          Positioned(
            left: 20,
            right: 20,
            bottom: 26,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  active ? 'CURRENT RIDE' : 'RIDE COMPLETED',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.6,
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  destination,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.instrumentSerif(
                    color: _white,
                    fontStyle: FontStyle.italic,
                    fontSize: 42,
                    height: 1.0,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -.5,
                  ),
                ),

                const SizedBox(height: 9),

                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.instrumentSerif(
                    color: Colors.white.withOpacity(.76),
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),

          Positioned(
            right: 16,
            bottom: 16,
            child: FutureBuilder<WikimediaPhoto?>(
              future: photoFuture,
              builder: (context, snapshot) {
                final photo = snapshot.data;

                if (photo == null || !photo.hasAttribution) {
                  return const SizedBox.shrink();
                }

                return _AttributionButton(photo: photo);
              },
            ),
          ),
        ],
      ),
    );
  }

  double _heroHeight(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;

    return (height * .42).clamp(280.0, 390.0);
  }
}

class _HeroImage extends StatelessWidget {
  const _HeroImage({required this.photoFuture});

  final Future<WikimediaPhoto?>? photoFuture;

  @override
  Widget build(BuildContext context) {
    if (photoFuture == null) {
      return const _HeroFallback();
    }

    return FutureBuilder<WikimediaPhoto?>(
      future: photoFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _HeroPlaceholder();
        }

        final photo = snapshot.data;

        if (photo == null) {
          return const _HeroFallback();
        }

        final imageUrl = photo.thumbnailUrl ?? photo.imageUrl;

        if (imageUrl.trim().isEmpty) {
          return const _HeroFallback();
        }

        return _FadeInImage(imageUrl: imageUrl);
      },
    );
  }
}

class _FadeInImage extends StatefulWidget {
  const _FadeInImage({required this.imageUrl});

  final String imageUrl;

  @override
  State<_FadeInImage> createState() => _FadeInImageState();
}

class _FadeInImageState extends State<_FadeInImage> {
  bool _loaded = false;
  bool _failed = false;

  @override
  void didUpdateWidget(covariant _FadeInImage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.imageUrl != widget.imageUrl) {
      _loaded = false;
      _failed = false;
    }
  }

  void _markLoaded() {
    if (_loaded || !mounted) {
      return;
    }

    setState(() {
      _loaded = true;
    });
  }

  void _markFailed() {
    if (_failed || !mounted) {
      return;
    }

    setState(() {
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const _HeroFallback();
    }

    return AnimatedOpacity(
      opacity: _loaded ? 1 : 0,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOut,
      child: Image.network(
        widget.imageUrl,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded) {
            if (!_loaded) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _markLoaded(),
              );
            }
          } else if (frame != null && !_loaded) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _markLoaded());
          }

          return child;
        },
        errorBuilder: (context, error, stackTrace) {
          debugPrint(
            '[Wikimedia] IMAGE LOAD FAILED: '
            '${widget.imageUrl}',
          );

          debugPrint('[Wikimedia] error: $error');

          WidgetsBinding.instance.addPostFrameCallback((_) => _markFailed());

          return const SizedBox.expand();
        },
      ),
    );
  }
}

class _HeroPlaceholder extends StatelessWidget {
  const _HeroPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _surfaceRaised,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.center,
            child: Container(width: 80, height: 1, color: _border),
          ),

          Align(
            alignment: const Alignment(0, .08),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: _border, width: 1),
              ),
              child: const Icon(
                Icons.landscape_outlined,
                color: _muted,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroFallback extends StatelessWidget {
  const _HeroFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _surfaceRaised,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -30,
            bottom: -40,
            child: Icon(
              Icons.terrain_rounded,
              size: 230,
              color: Colors.white.withOpacity(.025),
            ),
          ),

          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: _border, width: 1),
                  ),
                  child: const Icon(
                    Icons.terrain_outlined,
                    color: _secondary,
                    size: 23,
                  ),
                ),

                const SizedBox(height: 12),

                const Text(
                  'DESTINATION',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AttributionButton extends StatelessWidget {
  const _AttributionButton({required this.photo});

  final WikimediaPhoto photo;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _showAttribution(context, photo);
      },
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(.68),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.white.withOpacity(.18)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.info_outline_rounded, color: Colors.white70, size: 12),

            SizedBox(width: 5),

            Text(
              'PHOTO',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 7,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAttribution(BuildContext context, WikimediaPhoto photo) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (_) {
        return _AttributionSheet(photo: photo);
      },
    );
  }
}

class _AttributionSheet extends StatelessWidget {
  const _AttributionSheet({required this.photo});

  final WikimediaPhoto photo;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: const BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        border: Border(top: BorderSide(color: _border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 32,
                height: 3,
                decoration: BoxDecoration(
                  color: _muted,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            const SizedBox(height: 20),

            const Text(
              'PHOTO CREDIT',
              style: TextStyle(
                color: _muted,
                fontSize: 8,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.5,
              ),
            ),

            const SizedBox(height: 9),

            Text(
              photo.title ?? 'Wikimedia Commons image',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _white,
                fontSize: 15,
                height: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),

            if (photo.author != null) ...[
              const SizedBox(height: 12),
              _CreditRow(label: 'AUTHOR', value: photo.author!),
            ],

            if (photo.license != null) ...[
              const SizedBox(height: 8),
              _CreditRow(label: 'LICENSE', value: photo.license!),
            ],

            if (photo.sourcePageUrl != null) ...[
              const SizedBox(height: 14),

              GestureDetector(
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(text: photo.sourcePageUrl!),
                  );

                  if (!context.mounted) {
                    return;
                  }

                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Source link copied')),
                  );
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _surfaceRaised,
                    borderRadius: BorderRadius.circular(_radius),
                    border: Border.all(color: _border),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.link_rounded, color: _secondary, size: 16),

                      SizedBox(width: 9),

                      Expanded(
                        child: Text(
                          'COPY WIKIMEDIA SOURCE',
                          style: TextStyle(
                            color: _secondary,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),
                      ),

                      Icon(Icons.copy_rounded, color: _muted, size: 15),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  const _CreditRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 58,
          child: Text(
            label,
            style: const TextStyle(
              color: _muted,
              fontSize: 7,
              fontWeight: FontWeight.w800,
              letterSpacing: .9,
            ),
          ),
        ),

        Expanded(
          child: Text(
            value,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _secondary,
              fontSize: 11,
              height: 1.25,
            ),
          ),
        ),
      ],
    );
  }
}

class _RiderStack extends StatelessWidget {
  const _RiderStack({
    required this.riderCount,
    required this.leader,
    required this.onTap,
  });

  final int riderCount;
  final String leader;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final otherCount = riderCount > 1 ? riderCount - 1 : 0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _RiderAvatars(riderCount: riderCount),

          const SizedBox(width: 14),

          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'RIDERS',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),

                const SizedBox(height: 5),

                Text(
                  riderCount == 0
                      ? 'Member details unavailable'
                      : riderCount == 1
                      ? leader
                      : '$leader + $otherCount others',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _white,
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          const Icon(Icons.chevron_right_rounded, color: _muted, size: 19),
        ],
      ),
    );
  }
}

class _RiderAvatars extends StatelessWidget {
  const _RiderAvatars({required this.riderCount});

  final int riderCount;

  @override
  Widget build(BuildContext context) {
    if (riderCount <= 0) {
      return Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: _surface,
          shape: BoxShape.circle,
          border: Border.all(color: _border),
        ),
        child: const Icon(Icons.person_off_outlined, color: _muted, size: 18),
      );
    }

    final others = riderCount > 1 ? riderCount - 1 : 0;

    return SizedBox(
      width: others > 0 ? 76 : 40,
      height: 40,
      child: Stack(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _white,
              shape: BoxShape.circle,
              border: Border.all(color: _black, width: 2),
            ),
            child: const Icon(
              Icons.person_outline_rounded,
              color: _black,
              size: 19,
            ),
          ),

          if (others > 0)
            Positioned(
              left: 27,
              top: 4,
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: _surfaceRaised,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _black, width: 2),
                ),
                child: Center(
                  child: Text(
                    '+$others',
                    style: const TextStyle(
                      color: _white,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RidersBottomSheet extends StatelessWidget {
  const _RidersBottomSheet({required this.leader, required this.memberCount});

  final String leader;
  final int memberCount;

  @override
  Widget build(BuildContext context) {
    final others = memberCount > 1 ? memberCount - 1 : 0;

    return Container(
      constraints: const BoxConstraints(maxHeight: 520),
      decoration: const BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        border: Border(top: BorderSide(color: _border)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),

            Container(
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: _muted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 16, 16),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'RIDERS',
                      style: TextStyle(
                        color: _white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),

                  GestureDetector(
                    onTap: () {
                      Navigator.of(context).pop();
                    },
                    child: const Icon(
                      Icons.close_rounded,
                      color: _secondary,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1, color: _border),

            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _RiderSheetRow(name: leader, role: 'LEADER', primary: true),

                  if (others > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
                      child: Text(
                        '$others OTHER '
                        '${others == 1 ? 'RIDER' : 'RIDERS'}',
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 8,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),

                  if (others > 0)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 20),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _surfaceRaised,
                        borderRadius: BorderRadius.circular(_radius),
                        border: Border.all(color: _border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: _surface,
                              shape: BoxShape.circle,
                              border: Border.all(color: _border),
                            ),
                            child: const Icon(
                              Icons.groups_outlined,
                              color: _secondary,
                              size: 18,
                            ),
                          ),

                          const SizedBox(width: 12),

                          Expanded(
                            child: Text(
                              '$others other '
                              '${others == 1 ? 'rider' : 'riders'}',
                              style: const TextStyle(
                                color: _secondary,
                                fontSize: 13,
                              ),
                            ),
                          ),

                          const Text(
                            'DETAILS UNAVAILABLE',
                            style: TextStyle(
                              color: _muted,
                              fontSize: 7,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .8,
                            ),
                          ),
                        ],
                      ),
                    ),

                  if (memberCount == 0)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 22, 20, 12),
                      child: Text(
                        'No rider membership data is available.',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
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

class _RiderSheetRow extends StatelessWidget {
  const _RiderSheetRow({
    required this.name,
    required this.role,
    required this.primary,
  });

  final String name;
  final String role;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: primary ? _white : _surfaceRaised,
              shape: BoxShape.circle,
              border: Border.all(color: _border),
            ),
            child: Icon(
              Icons.person_outline_rounded,
              color: primary ? _black : _secondary,
              size: 19,
            ),
          ),

          const SizedBox(width: 13),

          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          Text(
            role,
            style: const TextStyle(
              color: _muted,
              fontSize: 8,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressBlock extends StatelessWidget {
  const _ProgressBlock({
    required this.label,
    required this.value,
    required this.description,
    this.progress,
  });

  final String label;
  final String value;
  final String description;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),

                  const SizedBox(height: 7),

                  Text(
                    value,
                    style: const TextStyle(
                      color: _white,
                      fontSize: 28,
                      height: .95,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.9,
                    ),
                  ),
                ],
              ),
            ),

            Text(
              description,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: _secondary,
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: .8,
              ),
            ),
          ],
        ),

        if (progress != null) ...[
          const SizedBox(height: 15),

          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: progress!.clamp(0.0, 1.0),
              minHeight: 3,
              backgroundColor: _border,
              valueColor: const AlwaysStoppedAnimation<Color>(_white),
            ),
          ),
        ],
      ],
    );
  }
}

class _AnalyticsRow extends StatelessWidget {
  const _AnalyticsRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: _muted,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ),

          Text(
            value,
            style: const TextStyle(
              color: _white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: .1,
            ),
          ),
        ],
      ),
    );
  }
}

class _AnalyticsLoading extends StatelessWidget {
  const _AnalyticsLoading();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'RIDE ANALYTICS',
          style: TextStyle(
            color: _muted,
            fontSize: 8,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),

        const SizedBox(height: 18),

        Container(
          height: 3,
          decoration: BoxDecoration(
            color: _border,
            borderRadius: BorderRadius.circular(2),
          ),
          child: const LinearProgressIndicator(
            minHeight: 3,
            backgroundColor: Colors.transparent,
            valueColor: AlwaysStoppedAnimation<Color>(_white),
          ),
        ),
      ],
    );
  }
}

class _AnalyticsUnavailable extends StatelessWidget {
  const _AnalyticsUnavailable();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'RIDE ANALYTICS',
          style: TextStyle(
            color: _muted,
            fontSize: 8,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),

        const SizedBox(height: 12),

        const Text(
          'No ride data was recorded.',
          style: TextStyle(color: _secondary, fontSize: 13),
        ),
      ],
    );
  }
}

class _RouteTimeline extends StatelessWidget {
  const _RouteTimeline({
    required this.start,
    required this.destination,
    required this.waypoints,
    required this.active,
  });

  final String start;
  final String destination;
  final List<WaypointModel> waypoints;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'JOURNEY',
          style: TextStyle(
            color: _muted,
            fontSize: 8,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),

        const SizedBox(height: 16),

        _RouteNode(
          label: 'START',
          title: start,
          state: _RouteNodeState.completed,
          isLast: false,
        ),

        for (int index = 0; index < waypoints.length; index++)
          _RouteNode(
            label: waypoints[index].categoryLabel.toUpperCase(),
            title: waypoints[index].title.trim().isEmpty
                ? waypoints[index].categoryLabel
                : waypoints[index].title.trim(),
            state: _stateForWaypoint(index),
            isLast: false,
          ),

        _RouteNode(
          label: 'DESTINATION',
          title: destination,
          state: _destinationState,
          isLast: true,
          destination: true,
        ),
      ],
    );
  }

  _RouteNodeState _stateForWaypoint(int index) {
    final waypoint = waypoints[index];

    if (waypoint.completed) {
      return _RouteNodeState.completed;
    }

    final firstIncomplete = waypoints.indexWhere((point) => !point.completed);

    if (active && firstIncomplete == index) {
      return _RouteNodeState.current;
    }

    return _RouteNodeState.upcoming;
  }

  _RouteNodeState get _destinationState {
    if (!active) {
      return _RouteNodeState.completed;
    }

    return _RouteNodeState.upcoming;
  }
}

enum _RouteNodeState { completed, current, upcoming }

class _RouteNode extends StatelessWidget {
  const _RouteNode({
    required this.label,
    required this.title,
    required this.state,
    required this.isLast,
    this.destination = false,
  });

  final String label;
  final String title;
  final _RouteNodeState state;
  final bool isLast;
  final bool destination;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 16,
            child: Column(
              children: [
                _RouteDot(state: state, destination: destination),

                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 1,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: _border,
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(width: 13),

          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 18),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(
                            color: state == _RouteNodeState.current
                                ? _white
                                : _muted,
                            fontSize: 7,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1,
                          ),
                        ),

                        const SizedBox(height: 4),

                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: state == _RouteNodeState.upcoming
                                ? _secondary
                                : _white,
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: state == _RouteNodeState.current
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (state == _RouteNodeState.completed)
                    const Icon(Icons.check_rounded, color: _muted, size: 15),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteDot extends StatelessWidget {
  const _RouteDot({required this.state, required this.destination});

  final _RouteNodeState state;
  final bool destination;

  @override
  Widget build(BuildContext context) {
    if (destination) {
      final completed = state == _RouteNodeState.completed;

      return Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: completed ? _white : Colors.transparent,
          border: Border.all(color: completed ? _white : _muted, width: 1.3),
        ),
        child: completed
            ? const Icon(Icons.check, color: _black, size: 8)
            : null,
      );
    }

    final completed = state == _RouteNodeState.completed;

    final current = state == _RouteNodeState.current;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: current ? 11 : 9,
      height: current ? 11 : 9,
      decoration: BoxDecoration(
        color: completed || current ? _white : Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(
          color: completed || current ? _white : _muted,
          width: 1.2,
        ),
      ),
    );
  }
}

class _NextStop extends StatelessWidget {
  const _NextStop({
    required this.title,
    required this.location,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String location;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(_radius),
          border: Border.all(color: _border),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _white,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, color: _black, size: 18),
            ),

            const SizedBox(width: 13),

            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'NEXT STOP',
                    style: TextStyle(
                      color: _muted,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.3,
                    ),
                  ),

                  const SizedBox(height: 5),

                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _white,
                      fontSize: 14,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),

                  if (location.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      location,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 11,
                        height: 1.2,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(width: 10),

            const Icon(
              Icons.arrow_forward_rounded,
              color: _secondary,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  const _MetadataRow({
    required this.label,
    required this.value,
    this.copyable = false,
    this.onCopy,
  });

  final String label;
  final String value;
  final bool copyable;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: const TextStyle(
                color: _muted,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _secondary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          if (copyable && onCopy != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onCopy,
              child: const Padding(
                padding: EdgeInsets.only(left: 10, right: 2),
                child: Icon(Icons.copy_rounded, color: _muted, size: 14),
              ),
            ),
        ],
      ),
    );
  }
}

class _PrimaryRideAction extends StatelessWidget {
  const _PrimaryRideAction({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      height: 56,
      shape: const LiquidRoundedRectangle(borderRadius: 6),
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Center(
            child: Text(
              'CONTINUE RIDE',
              style: const TextStyle(
                color: _white,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
