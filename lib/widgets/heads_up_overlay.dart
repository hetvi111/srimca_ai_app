import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:srimca_ai/push_notification_service.dart' show navigatorKey;

/// In-App Heads-Up Notification Overlay Banner
/// Pops down from the top overlay screen when an alert, notice, or event arrives.
class HeadsUpOverlay {
  static OverlayEntry? _currentEntry;
  static Timer? _autoDismissTimer;

  /// Show a heads-up floating notification banner on the active overlay screen
  static void show({
    required String title,
    required String message,
    String category = 'notice', // 'notice', 'event', 'exam', 'urgent'
    String targetRole = 'all', // 'all', 'student', 'faculty', 'admin'
    String? payload,
    VoidCallback? onTap,
    Duration duration = const Duration(seconds: 6),
  }) {
    try {
      final overlayState = navigatorKey.currentState?.overlay;
      if (overlayState == null) {
        debugPrint('HeadsUpOverlay: OverlayState not available yet.');
        return;
      }

      // Dismiss any currently displayed overlay
      dismiss();

      // Trigger subtle tactile feedback
      try {
        HapticFeedback.mediumImpact();
      } catch (_) {}

      late OverlayEntry entry;
      entry = OverlayEntry(
        builder: (context) => _HeadsUpBannerWidget(
          title: title,
          message: message,
          category: category,
          targetRole: targetRole,
          duration: duration,
          onDismiss: () => dismiss(),
          onTap: () {
            dismiss();
            if (onTap != null) {
              onTap();
            } else {
              _defaultNavigate(category, targetRole, payload);
            }
          },
        ),
      );

      _currentEntry = entry;
      overlayState.insert(entry);

      _autoDismissTimer = Timer(duration, () {
        dismiss();
      });
    } catch (e) {
      debugPrint('HeadsUpOverlay show error: $e');
    }
  }

  /// Default navigation helper when user taps the heads-up notification banner
  static void _defaultNavigate(String category, String targetRole, String? payload) {
    try {
      final nav = navigatorKey.currentState;
      if (nav == null) return;

      if (targetRole.toLowerCase() == 'faculty') {
        nav.pushNamed('/faculty');
      } else if (targetRole.toLowerCase() == 'admin') {
        nav.pushNamed('/admin');
      } else {
        nav.pushNamed('/student-notifications');
      }
    } catch (e) {
      debugPrint('HeadsUpOverlay default navigation error: $e');
    }
  }

  /// Dismiss the active heads-up overlay banner
  static void dismiss() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;

    if (_currentEntry != null) {
      try {
        _currentEntry!.remove();
      } catch (_) {}
      _currentEntry = null;
    }
  }

  /// Quick helper to trigger a test heads-up banner on screen
  static void showTestAlert({
    String category = 'notice',
    String role = 'student',
  }) {
    if (category == 'event') {
      show(
        title: '🎉 Campus Tech Symposium 2026',
        message: 'Annual Tech Fest registrations are now officially open for students and faculty!',
        category: 'event',
        targetRole: role == 'admin' ? 'admin' : 'all',
      );
    } else {
      show(
        title: '📢 Urgent Notice: Semester Schedule Released',
        message: 'The official revised semester exam and holiday schedule has been published.',
        category: 'notice',
        targetRole: role == 'admin' ? 'admin' : (role == 'faculty' ? 'faculty' : 'student'),
      );
    }
  }
}

/// Internal Widget that handles smooth slide-in, progress countdown, and swipe-up dismiss
class _HeadsUpBannerWidget extends StatefulWidget {
  final String title;
  final String message;
  final String category;
  final String targetRole;
  final Duration duration;
  final VoidCallback onDismiss;
  final VoidCallback onTap;

  const _HeadsUpBannerWidget({
    required this.title,
    required this.message,
    required this.category,
    required this.targetRole,
    required this.duration,
    required this.onDismiss,
    required this.onTap,
  });

  @override
  State<_HeadsUpBannerWidget> createState() => _HeadsUpBannerWidgetState();
}

class _HeadsUpBannerWidgetState extends State<_HeadsUpBannerWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;
  double _dragOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0.0, -1.0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutBack,
    ));

    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeIn,
    );

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDismissWithAnimation() async {
    await _controller.reverse();
    widget.onDismiss();
  }

  Color _getCategoryColor() {
    final cat = widget.category.toLowerCase();
    if (cat == 'event') return const Color(0xFFF59E0B); // Amber
    if (cat == 'exam') return const Color(0xFF10B981); // Emerald
    if (cat == 'urgent' || cat == 'emergency') return const Color(0xFFEF4444); // Crimson
    return const Color(0xFF38BDF8); // Vibrant Cyan for notices
  }

  IconData _getCategoryIcon() {
    final cat = widget.category.toLowerCase();
    if (cat == 'event') return Icons.event_available_rounded;
    if (cat == 'exam') return Icons.school_rounded;
    if (cat == 'urgent' || cat == 'emergency') return Icons.priority_high_rounded;
    return Icons.campaign_rounded;
  }

  String _getCategoryLabel() {
    final cat = widget.category.toLowerCase();
    if (cat == 'event') return 'CAMPUS EVENT';
    if (cat == 'exam') return 'EXAM UPDATE';
    if (cat == 'urgent' || cat == 'emergency') return 'URGENT ALERT';
    return 'CAMPUS NOTICE';
  }

  String _getTargetAudienceLabel() {
    final role = widget.targetRole.toLowerCase();
    if (role == 'admin') return '👑 Admin (All)';
    if (role == 'faculty') return '👨‍🏫 Faculty';
    if (role == 'student') return '🎓 Students';
    return '👥 All Campus';
  }

  @override
  Widget build(BuildContext context) {
    final categoryColor = _getCategoryColor();
    final topPadding = MediaQuery.of(context).padding.top + 10;

    return Positioned(
      top: 0,
      left: 12,
      right: 12,
      child: SlideTransition(
        position: _slideAnimation,
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: Padding(
            padding: EdgeInsets.only(top: topPadding),
            child: GestureDetector(
              onVerticalDragUpdate: (details) {
                if (details.primaryDelta != null && details.primaryDelta! < 0) {
                  setState(() {
                    _dragOffset += details.primaryDelta!;
                  });
                }
              },
              onVerticalDragEnd: (details) {
                if (_dragOffset < -20 || (details.primaryVelocity ?? 0) < -200) {
                  _handleDismissWithAnimation();
                } else {
                  setState(() => _dragOffset = 0.0);
                }
              },
              onTap: widget.onTap,
              child: Transform.translate(
                offset: Offset(0, _dragOffset),
                child: Material(
                  color: Colors.transparent,
                  elevation: 12,
                  shadowColor: Colors.black.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF001F3F), // Navy Blue
                          Color(0xFF0F172A), // Slate 900
                          Color(0xFF1A237E), // Deep Indigo
                        ],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: categoryColor.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: categoryColor.withValues(alpha: 0.25),
                          blurRadius: 16,
                          spreadRadius: 1,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Icon container with glowing accent
                              Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: categoryColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: categoryColor.withValues(alpha: 0.35),
                                    width: 1,
                                  ),
                                ),
                                child: Icon(
                                  _getCategoryIcon(),
                                  color: categoryColor,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Text content
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Badges row
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: categoryColor.withValues(alpha: 0.25),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            _getCategoryLabel(),
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.5,
                                              color: categoryColor,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            _getTargetAudienceLabel(),
                                            style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white70,
                                            ),
                                          ),
                                        ),
                                        const Spacer(),
                                        const Text(
                                          'Just now',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.white38,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),

                                    // Notification Title
                                    Text(
                                      widget.title,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white,
                                        height: 1.2,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 3),

                                    // Notification Message
                                    Text(
                                      widget.message,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.white70,
                                        height: 1.3,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),

                              // Close button
                              GestureDetector(
                                onTap: _handleDismissWithAnimation,
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: Colors.white60,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Action Banner Bar at bottom
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.25),
                            border: Border(
                              top: BorderSide(
                                color: Colors.white.withValues(alpha: 0.08),
                                width: 0.5,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Tap to open details  •  Swipe up to dismiss',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.white54,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                              Row(
                                children: [
                                  Text(
                                    'VIEW',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: categoryColor,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.arrow_forward_ios_rounded,
                                    size: 10,
                                    color: categoryColor,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        // Auto-dismiss indicator line
                        _CountdownProgressBar(duration: widget.duration, color: categoryColor),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Countdown progress bar at bottom of Heads-Up Banner
class _CountdownProgressBar extends StatefulWidget {
  final Duration duration;
  final Color color;

  const _CountdownProgressBar({
    required this.duration,
    required this.color,
  });

  @override
  State<_CountdownProgressBar> createState() => _CountdownProgressBarState();
}

class _CountdownProgressBarState extends State<_CountdownProgressBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _progressController;

  @override
  void initState() {
    super.initState();
    _progressController = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _progressController.reverse(from: 1.0);
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _progressController,
      builder: (context, child) {
        return LinearProgressIndicator(
          value: _progressController.value,
          backgroundColor: Colors.transparent,
          valueColor: AlwaysStoppedAnimation<Color>(widget.color.withValues(alpha: 0.7)),
          minHeight: 2.5,
        );
      },
    );
  }
}
