import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_trail/features/home/ride_details_page.dart';
import 'package:open_trail/models/ride_model.dart';

class RideCard extends StatefulWidget {
  final RideModel ride;

  const RideCard({
    super.key,
    required this.ride,
  });

  @override
  State<RideCard> createState() => RideCardState();
}

class RideCardState extends State<RideCard> {
  bool _pressed = false;

  bool get isActive =>
      widget.ride.status == RideStatus.active;

  String get destination {
    final value = widget.ride.destination?.trim();

    if (value == null || value.isEmpty) {
      return 'No destination';
    }

    return value;
  }

  String get meetingPoint {
    final value = widget.ride.meetingPoint?.trim();

    if (value == null || value.isEmpty) {
      return 'Meeting point not set';
    }

    return value;
  }

  String get leader {
    final value = widget.ride.leaderName.trim();

    if (value.isEmpty) {
      return 'Unknown leader';
    }

    return value;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        onTapDown: (_) {
          setState(() => _pressed = true);
        },
        onTapCancel: () {
          setState(() => _pressed = false);
        },
        onTapUp: (_) {
          setState(() => _pressed = false);
        },
        onTap: _openDetails,
        child: AnimatedScale(
          scale: _pressed ? 0.985 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF111111),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFF222222),
              ),
            ),
            padding: const EdgeInsets.fromLTRB(
              18,
              17,
              16,
              17,
            ),
            child: Column(
              crossAxisAlignment:
                  CrossAxisAlignment.start,
              children: [

                Row(
                  children: [
                    Text(
                      widget.ride.rideId.isEmpty
                          ? 'RIDE'
                          : widget.ride.rideId,
                      style: const TextStyle(
                        color: Color(0xFF858585),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.6,
                      ),
                    ),

                    const Spacer(),

                    _Status(
                      active: isActive,
                    ),
                  ],
                ),

                const SizedBox(height: 24),


                const Text(
                  'DESTINATION',
                  style: TextStyle(
                    color: Color(0xFF666666),
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                  ),
                ),

                const SizedBox(height: 6),

                Text(
                  destination,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.instrumentSerif(
                    color: Color(0xFFF2F2F2),
                    fontSize: 24,
                    height: 1.08,
                    fontStyle: FontStyle.italic,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1,
                  ),
                ),

                const SizedBox(height: 20),


                Row(
                  children: [
                    _RouteDot(
                      active: false,
                    ),

                    Expanded(
                      child: Container(
                        height: 1,
                        margin: const EdgeInsets.symmetric(
                          horizontal: 8,
                        ),
                        color: const Color(0xFF353535),
                      ),
                    ),

                    _RouteDot(
                      active: true,
                    ),
                  ],
                ),

                const SizedBox(height: 7),

                Row(
                  children: [
                    Expanded(
                      child: Text(
                        meetingPoint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF777777),
                          fontSize: 11,
                        ),
                      ),
                    ),

                    const SizedBox(width: 10),

                    Text(
                      destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF777777),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),


                Container(
                  height: 1,
                  color: const Color(0xFF222222),
                ),

                const SizedBox(height: 14),

                Row(
                  children: [
                    _Meta(
                      icon: Icons.person_outline_rounded,
                      text: leader,
                    ),

                    const SizedBox(width: 20),

                    _Meta(
                      icon: Icons.group_outlined,
                      text:
                          '${widget.ride.memberCount} riders',
                    ),

                    const Spacer(),

                    Container(
                      width: 32,
                      height: 32,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF1D1D1D),
                      ),
                      child: const Icon(
                        Icons.arrow_forward_rounded,
                        size: 16,
                        color: Color(0xFFDDDDDD),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openDetails() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RideDetailsPage(
          rideDocumentId: widget.ride.documentId,
          ride: widget.ride,
        ),
      ),
    );
  }
}


class _Status extends StatelessWidget {
  final bool active;

  const _Status({
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active
                ? const Color(0xFF57D982)
                : const Color(0xFF666666),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          active ? 'LIVE' : 'ENDED',
          style: TextStyle(
            color: active
                ? const Color(0xFF57D982)
                : const Color(0xFF666666),
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}


class _RouteDot extends StatelessWidget {
  final bool active;

  const _RouteDot({
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: active ? 8 : 7,
      height: active ? 8 : 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active
            ? const Color(0xFFF2F2F2)
            : const Color(0xFF555555),
      ),
    );
  }
}


class _Meta extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Meta({
    required this.icon,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 14,
          color: const Color(0xFF666666),
        ),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: 120,
          ),
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF777777),
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }
}
