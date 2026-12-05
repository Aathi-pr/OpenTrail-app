import 'package:flutter/material.dart';
import 'package:open_trail/models/rider_location_model.dart';

class RiderMarker extends StatefulWidget {
  const RiderMarker({super.key, required this.rider});

  final RiderLocationModel rider;

  @override
  State<RiderMarker> createState() => _RiderMarkerState();
}

class _RiderMarkerState extends State<RiderMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  RiderLocationModel get rider => widget.rider;

  @override
  void initState() {
    super.initState();

    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );

    if (rider.isSOS) {
      _shimmerController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant RiderMarker oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (rider.isSOS && !oldWidget.rider.isSOS) {
      _shimmerController.repeat();
    } else if (!rider.isSOS && oldWidget.rider.isSOS) {
      _shimmerController
        ..stop()
        ..reset();
    }
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  Color get _color {
    if (!rider.isOnline) {
      return Colors.grey;
    }

    return rider.role == 'leader'
        ? Colors.orangeAccent
        : Colors.lightBlueAccent;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: _shimmerController,
          builder: (context, child) {
            final progress = _shimmerController.value;

            return Container(
              decoration: BoxDecoration(
                color: rider.isSOS ? const Color(0xFF26080D) : Colors.black,
                borderRadius: BorderRadius.circular(50),
                border: Border.all(
                  color: rider.isSOS
                      ? Color.lerp(
                          const Color(0xFFFF1744),
                          const Color(0xFFFF8A80),
                          (1 - (progress - 0.5).abs() * 2).clamp(0.0, 1.0),
                        )!
                      : Colors.white30,
                  width: rider.isSOS ? 1.5 : 1,
                ),
                boxShadow: rider.isSOS
                    ? [
                        BoxShadow(
                          color: const Color(
                            0xFFFF1744,
                          ).withValues(alpha: 0.15 + (progress * 0.25)),
                          blurRadius: 12,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Stack(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        rider.displayName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      if (!rider.isOnline) ...[
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.cloud_off,
                          color: Colors.redAccent,
                          size: 14,
                        ),
                      ],
                      if (rider.isSOS) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.redAccent,
                          
                          ),

                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: rider.isSOS ? Colors.redAccent : _color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                color: (rider.isSOS ? Colors.redAccent : _color).withValues(
                  alpha: 0.45,
                ),
                blurRadius: 10,
                spreadRadius: 2,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
