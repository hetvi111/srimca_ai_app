import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:srimca_ai/api_service.dart';

/// Full-Screen Campus Navigation Screen for SRIMCA AI Assistant.
/// Features:
/// - Interactive OpenStreetMap rendering via flutter_map
/// - Live GPS location tracking with blue pulsing marker
/// - Destination selection from MongoDB / Flask backend
/// - Dynamic route polyline with OSRM foot routing & geodesic fallback
/// - Distance & estimated walking time calculation
/// - Recenter & fit route camera controls
/// - Graceful GPS permission & offline error handling
class CampusNavigationScreen extends StatefulWidget {
  final Map<String, dynamic>? initialDestination;

  const CampusNavigationScreen({
    super.key,
    this.initialDestination,
  });

  @override
  State<CampusNavigationScreen> createState() => _CampusNavigationScreenState();
}

class _CampusNavigationScreenState extends State<CampusNavigationScreen>
    with SingleTickerProviderStateMixin {
  // Map Controller
  final MapController _mapController = MapController();

  // Animation controller for live GPS pulsing marker
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  // Campus Default Center: SRIMCA, Maliba Campus, UTU, Gujarat
  static const LatLng _defaultCampusCenter = LatLng(21.06769, 73.13118);

  // State Variables
  List<Map<String, dynamic>> _destinations = [];
  Map<String, dynamic>? _selectedDestination;
  bool _isLoadingDestinations = true;

  // GPS & Live Location
  Position? _currentPosition;
  StreamSubscription<Position>? _positionStreamSubscription;
  bool _isLocating = true;
  String? _locationErrorMessage;
  bool _isPermissionDeniedForever = false;

  // Route & Directions
  List<LatLng> _routePoints = [];
  double _routeDistanceMeters = 0.0;
  int _routeDurationSeconds = 0;
  bool _isLoadingRoute = false;

  // UI state
  bool _showDestinationSheet = false;
  String _searchFilter = '';
  String _selectedCategory = 'all';

  // Constants
  static const Color _primaryNavy = Color(0xFF001F3F);
  static const Color _accentBlue = Color(0xFF1E88E5);
  static const Color _gpsBlue = Color(0xFF0284C7);

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.85, end: 1.25).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _initializeNavigation();
  }

  @override
  void dispose() {
    _positionStreamSubscription?.cancel();
    _pulseController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  /// Initial setup: Fetch destinations & initialize GPS tracking
  Future<void> _initializeNavigation() async {
    await _loadDestinations();
    await _initLocationTracking();
  }

  /// Fetch campus destinations from Flask backend / MongoDB
  Future<void> _loadDestinations() async {
    setState(() => _isLoadingDestinations = true);
    try {
      final locs = await ApiService.getPublicCampusLocations();
      if (!mounted) return;

      setState(() {
        _destinations = locs.where((l) {
          final lat = (l['latitude'] as num?)?.toDouble() ?? 0.0;
          final lon = (l['longitude'] as num?)?.toDouble() ?? 0.0;
          return lat != 0.0 && lon != 0.0;
        }).toList();

        _isLoadingDestinations = false;

        // Set initial destination if provided or choose default
        if (widget.initialDestination != null) {
          final initName = widget.initialDestination!['name']?.toString().toLowerCase() ?? '';
          final matched = _destinations.firstWhere(
            (d) => d['name']?.toString().toLowerCase() == initName,
            orElse: () => widget.initialDestination!,
          );
          _selectedDestination = matched;
        } else if (_destinations.isNotEmpty) {
          _selectedDestination = _destinations.first;
        }
      });

      _calculateRoute();
    } catch (e) {
      debugPrint('[CampusNav] Error loading destinations: $e');
      if (mounted) {
        setState(() => _isLoadingDestinations = false);
      }
    }
  }

  /// Check GPS permissions and start live continuous tracking
  Future<void> _initLocationTracking() async {
    setState(() {
      _isLocating = true;
      _locationErrorMessage = null;
      _isPermissionDeniedForever = false;
    });

    try {
      // 1. Check if location services are enabled on device
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (!mounted) return;
        setState(() {
          _isLocating = false;
          _locationErrorMessage =
              'Location services are disabled. Please enable GPS on your device.';
        });
        return;
      }

      // 2. Check and request permissions
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (!mounted) return;
          setState(() {
            _isLocating = false;
            _locationErrorMessage =
                'Location permission was denied. Tap below to grant permission for live navigation.';
          });
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        setState(() {
          _isLocating = false;
          _isPermissionDeniedForever = true;
          _locationErrorMessage =
              'Location permissions are permanently denied. Please enable them in app settings.';
        });
        return;
      }

      // 3. Get initial position
      final initialPos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      ).catchError((_) async {
        return await Geolocator.getLastKnownPosition() ??
            Position(
              longitude: _defaultCampusCenter.longitude,
              latitude: _defaultCampusCenter.latitude,
              timestamp: DateTime.now(),
              accuracy: 0.0,
              altitude: 0.0,
              altitudeAccuracy: 0.0,
              heading: 0.0,
              headingAccuracy: 0.0,
              speed: 0.0,
              speedAccuracy: 0.0,
            );
      });

      if (!mounted) return;
      setState(() {
        _currentPosition = initialPos;
        _isLocating = false;
        _locationErrorMessage = null;
      });

      _calculateRoute();
      _fitRouteBounds();

      // 4. Start continuous live GPS position stream
      await _positionStreamSubscription?.cancel();
      _positionStreamSubscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 3, // Update every 3 meters moved
        ),
      ).listen(
        (Position updatedPos) {
          if (!mounted) return;
          final prevPos = _currentPosition;
          setState(() {
            _currentPosition = updatedPos;
          });

          // If position moved significantly or route not calculated yet, recalculate
          if (prevPos == null ||
              Geolocator.distanceBetween(
                    prevPos.latitude,
                    prevPos.longitude,
                    updatedPos.latitude,
                    updatedPos.longitude,
                  ) >
                  5.0) {
            _calculateRoute();
          }
        },
        onError: (err) {
          debugPrint('[CampusNav] GPS stream notice: $err');
        },
      );
    } catch (e) {
      debugPrint('[CampusNav] Location init error: $e');
      if (mounted) {
        setState(() {
          _isLocating = false;
          _locationErrorMessage = 'Unable to acquire GPS location: $e';
        });
      }
    }
  }

  /// Calculate route between user current position and selected destination
  /// Uses OSRM foot routing with intelligent geodesic fallback
  Future<void> _calculateRoute() async {
    if (_selectedDestination == null) return;

    final destLat = (_selectedDestination!['latitude'] as num?)?.toDouble() ?? 0.0;
    final destLon = (_selectedDestination!['longitude'] as num?)?.toDouble() ?? 0.0;

    if (destLat == 0.0 || destLon == 0.0) {
      setState(() {
        _routePoints = [];
        _routeDistanceMeters = 0.0;
        _routeDurationSeconds = 0;
      });
      return;
    }

    final destPoint = LatLng(destLat, destLon);

    // If user position is not acquired yet, set route to campus center or destination only
    final startPoint = _currentPosition != null
        ? LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
        : _defaultCampusCenter;

    // Direct geodesic distance calculation
    final directDistance = Geolocator.distanceBetween(
      startPoint.latitude,
      startPoint.longitude,
      destPoint.latitude,
      destPoint.longitude,
    );

    // Default walking speed: 4.5 km/h ≈ 1.25 m/s
    final fallbackDurationSec = (directDistance / 1.25).round();

    setState(() => _isLoadingRoute = true);

    try {
      // Query OSRM Foot Routing service
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/foot/'
        '${startPoint.longitude},${startPoint.latitude};'
        '${destPoint.longitude},${destPoint.latitude}'
        '?overview=full&geometries=geojson',
      );

      final response = await http
          .get(url, headers: {'User-Agent': 'SRIMCA-AI-Campus-Navigation/1.0'})
          .timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (data['code'] == 'Ok' && (data['routes'] as List).isNotEmpty) {
          final route = data['routes'][0] as Map<String, dynamic>;
          final osrmDistance = (route['distance'] as num?)?.toDouble() ?? 0.0;
          final osrmDuration = (route['duration'] as num?)?.toInt() ?? 0;
          final coords = (route['geometry']?['coordinates'] as List?) ?? [];

          // Only use OSRM path if it computed a valid walking distance (> 10m)
          if (osrmDistance > 10.0 && coords.length >= 2) {
            final polyPoints = <LatLng>[startPoint];
            for (final c in coords) {
              if (c is List && c.length >= 2) {
                final lon = (c[0] as num).toDouble();
                final lat = (c[1] as num).toDouble();
                polyPoints.add(LatLng(lat, lon));
              }
            }
            polyPoints.add(destPoint);

            if (!mounted) return;
            setState(() {
              _routePoints = polyPoints;
              _routeDistanceMeters = osrmDistance;
              _routeDurationSeconds = osrmDuration > 0 ? osrmDuration : fallbackDurationSec;
              _isLoadingRoute = false;
            });
            return;
          }
        }
      }
    } catch (e) {
      debugPrint('[CampusNav] OSRM query notice: $e. Falling back to high-precision geodesic path.');
    }

    // Geodesic Fallback: Direct clear line with accurate Haversine distance
    if (!mounted) return;
    setState(() {
      _routePoints = [startPoint, destPoint];
      _routeDistanceMeters = directDistance;
      _routeDurationSeconds = fallbackDurationSec;
      _isLoadingRoute = false;
    });
  }

  /// Recenter the camera to the user's current GPS location
  void _recenterUser() {
    if (_currentPosition != null) {
      _mapController.move(
        LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
        18.0,
      );
    } else {
      _initLocationTracking();
    }
  }

  /// Recenter the camera to the selected destination
  void _recenterDestination() {
    if (_selectedDestination != null) {
      final lat = (_selectedDestination!['latitude'] as num?)?.toDouble() ?? 0.0;
      final lon = (_selectedDestination!['longitude'] as num?)?.toDouble() ?? 0.0;
      if (lat != 0.0 && lon != 0.0) {
        _mapController.move(LatLng(lat, lon), 18.0);
      }
    }
  }

  /// Fit both the user position and destination within the viewport
  void _fitRouteBounds() {
    if (_selectedDestination == null) return;
    final destLat = (_selectedDestination!['latitude'] as num?)?.toDouble() ?? 0.0;
    final destLon = (_selectedDestination!['longitude'] as num?)?.toDouble() ?? 0.0;
    if (destLat == 0.0 || destLon == 0.0) return;

    final destPoint = LatLng(destLat, destLon);
    final userPoint = _currentPosition != null
        ? LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
        : _defaultCampusCenter;

    // Check if points are far away (e.g. testing off campus > 20 km)
    final distKm = Geolocator.distanceBetween(
          userPoint.latitude,
          userPoint.longitude,
          destPoint.latitude,
          destPoint.longitude,
        ) /
        1000.0;

    if (distKm > 15.0) {
      // Focus on campus destination with contextual zoom
      _mapController.move(destPoint, 17.5);
      return;
    }

    final minLat = math.min(userPoint.latitude, destPoint.latitude);
    final maxLat = math.max(userPoint.latitude, destPoint.latitude);
    final minLon = math.min(userPoint.longitude, destPoint.longitude);
    final maxLon = math.max(userPoint.longitude, destPoint.longitude);

    final centerLat = (minLat + maxLat) / 2;
    final centerLon = (minLon + maxLon) / 2;

    _mapController.move(LatLng(centerLat, centerLon), 17.0);
  }

  void _zoomIn() {
    final zoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, zoom + 1);
  }

  void _zoomOut() {
    final zoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, zoom - 1);
  }

  /// Launch external directions in Google Maps if desired
  Future<void> _openExternalMaps() async {
    if (_selectedDestination == null) return;
    final lat = (_selectedDestination!['latitude'] as num?)?.toDouble() ?? 0.0;
    final lon = (_selectedDestination!['longitude'] as num?)?.toDouble() ?? 0.0;
    final name = Uri.encodeComponent(_selectedDestination!['name'] ?? 'SRIMCA Campus Location');

    final uri = Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lon&destination_place_id=$name');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[CampusNav] External map launch error: $e');
    }
  }

  /// Format distance into readable meters or kilometers
  String _formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  /// Format duration into readable minutes
  String _formatDuration(int seconds) {
    final mins = (seconds / 60).ceil();
    if (mins <= 1) {
      return '< 1 min walk';
    }
    return '~$mins min walk';
  }

  @override
  Widget build(BuildContext context) {
    final destLat = (_selectedDestination?['latitude'] as num?)?.toDouble() ?? 0.0;
    final destLon = (_selectedDestination?['longitude'] as num?)?.toDouble() ?? 0.0;
    final hasValidDest = destLat != 0.0 && destLon != 0.0;
    final destPoint = hasValidDest ? LatLng(destLat, destLon) : _defaultCampusCenter;

    final userPoint = _currentPosition != null
        ? LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
        : null;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          // 1. Full-Screen Interactive OpenStreetMap Layer
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: destPoint,
              initialZoom: 17.5,
              minZoom: 13.0,
              maxZoom: 19.5,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              // OpenStreetMap Standard Tiles
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.srimca.ai',
                maxZoom: 19,
              ),

              // Route Polyline Layer
              if (_routePoints.length >= 2)
                PolylineLayer(
                  polylines: [
                    // Outer border / glow line
                    Polyline(
                      points: _routePoints,
                      strokeWidth: 7.0,
                      color: _primaryNavy.withValues(alpha: 0.35),
                      strokeCap: StrokeCap.round,
                      strokeJoin: StrokeJoin.round,
                    ),
                    // Inner vibrant route line
                    Polyline(
                      points: _routePoints,
                      strokeWidth: 4.5,
                      color: _accentBlue,
                      strokeCap: StrokeCap.round,
                      strokeJoin: StrokeJoin.round,
                    ),
                  ],
                ),

              // Markers Layer: Current User & Campus Destination
              MarkerLayer(
                markers: [
                  // Other campus landmarks as subtle reference markers
                  ..._destinations
                      .where((d) => d['name'] != _selectedDestination?['name'])
                      .map((d) {
                    final lat = (d['latitude'] as num?)?.toDouble() ?? 0.0;
                    final lon = (d['longitude'] as num?)?.toDouble() ?? 0.0;
                    return Marker(
                      point: LatLng(lat, lon),
                      width: 28,
                      height: 28,
                      child: GestureDetector(
                        onTap: () {
                          setState(() => _selectedDestination = d);
                          _calculateRoute();
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.15),
                                blurRadius: 4,
                              ),
                            ],
                            border: Border.all(color: Colors.grey.shade400, width: 1.5),
                          ),
                          child: Icon(
                            _getCategoryIcon(d['category']),
                            size: 15,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ),
                    );
                  }),

                  // Destination Marker (Red pin with labeled tag)
                  if (hasValidDest)
                    Marker(
                      point: destPoint,
                      width: 140,
                      height: 68,
                      alignment: Alignment.bottomCenter,
                      child: GestureDetector(
                        onTap: _recenterDestination,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: _primaryNavy,
                                borderRadius: BorderRadius.circular(8),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Text(
                                _selectedDestination?['name'] ?? 'Destination',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(
                              Icons.location_on_rounded,
                              color: Color(0xFFDC2626),
                              size: 34,
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Current User Location Marker (Blue pulsing dot)
                  if (userPoint != null)
                    Marker(
                      point: userPoint,
                      width: 60,
                      height: 60,
                      child: AnimatedBuilder(
                        animation: _pulseAnimation,
                        builder: (context, child) {
                          return Center(
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                // Pulsing accuracy aura
                                Container(
                                  width: 48 * _pulseAnimation.value,
                                  height: 48 * _pulseAnimation.value,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _gpsBlue.withValues(alpha: 0.22),
                                  ),
                                ),
                                // Outer white ring
                                Container(
                                  width: 22,
                                  height: 22,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.white,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black26,
                                        blurRadius: 4,
                                        offset: Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                ),
                                // Core GPS blue dot
                                Container(
                                  width: 16,
                                  height: 16,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _gpsBlue,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),

          // 2. Top Header Bar (Safe Area)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  // Back button
                  _buildCircleButton(
                    icon: Icons.arrow_back,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),

                  // Destination Selector Chip / Title
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _showDestinationSheet = true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.search, size: 20, color: _primaryNavy),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'Navigating to:',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  Text(
                                    _selectedDestination?['name'] ?? 'Select Campus Place',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black87,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down, color: Colors.black54),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // Live GPS Tracking Status Badge
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: _isLocating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _gpsBlue,
                            ),
                          )
                        : Icon(
                            _currentPosition != null
                                ? Icons.gps_fixed
                                : Icons.gps_not_fixed,
                            size: 20,
                            color: _currentPosition != null
                                ? _gpsBlue
                                : Colors.orange,
                          ),
                  ),
                ],
              ),
            ),
          ),

          // 3. Permission / Service Error Banner (if any)
          if (_locationErrorMessage != null)
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.only(top: 60, left: 16, right: 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade400),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: Colors.amber.shade900),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _locationErrorMessage!,
                          style: TextStyle(fontSize: 12, color: Colors.amber.shade900),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          if (_isPermissionDeniedForever) {
                            Geolocator.openAppSettings();
                          } else {
                            _initLocationTracking();
                          }
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          _isPermissionDeniedForever ? 'Settings' : 'Retry',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // 4. Map Action Controls (Right side floating buttons)
          Positioned(
            right: 14,
            bottom: 220,
            child: Column(
              children: [
                _buildCircleButton(
                  icon: Icons.my_location,
                  tooltip: 'My Location',
                  iconColor: _gpsBlue,
                  onTap: _recenterUser,
                ),
                const SizedBox(height: 8),
                _buildCircleButton(
                  icon: Icons.place,
                  tooltip: 'Destination',
                  iconColor: const Color(0xFFDC2626),
                  onTap: _recenterDestination,
                ),
                const SizedBox(height: 8),
                _buildCircleButton(
                  icon: Icons.fit_screen_rounded,
                  tooltip: 'Fit Route',
                  iconColor: _primaryNavy,
                  onTap: _fitRouteBounds,
                ),
                const SizedBox(height: 14),
                _buildCircleButton(
                  icon: Icons.add,
                  tooltip: 'Zoom in',
                  onTap: _zoomIn,
                ),
                const SizedBox(height: 8),
                _buildCircleButton(
                  icon: Icons.remove,
                  tooltip: 'Zoom out',
                  onTap: _zoomOut,
                ),
              ],
            ),
          ),

          // 5. OpenStreetMap Attribution (Compliance)
          Positioned(
            right: 8,
            bottom: 180,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text(
                '© OpenStreetMap contributors',
                style: TextStyle(fontSize: 9, color: Colors.black54),
              ),
            ),
          ),

          // 6. Bottom Navigation & Directions Sheet
          Align(
            alignment: Alignment.bottomCenter,
            child: _buildBottomDirectionsCard(),
          ),

          // 7. Destination Selection Modal Sheet (when opened)
          if (_showDestinationSheet)
            _buildDestinationPickerModal(),
        ],
      ),
    );
  }

  /// Floating directions card at the bottom of the map
  Widget _buildBottomDirectionsCard() {
    final destName = _selectedDestination?['name'] ?? 'SRIMCA Campus';
    final building = _selectedDestination?['building'] ?? '';
    final floor = _selectedDestination?['floor'] ?? '';
    final room = _selectedDestination?['room'] ?? '';
    final subdetails = [building, floor, room].where((s) => s.isNotEmpty).join(' • ');

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 1: Destination Title & Category Icon
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _primaryNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  _getCategoryIcon(_selectedDestination?['category']),
                  color: _primaryNavy,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      destName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subdetails.isNotEmpty)
                      Text(
                        subdetails,
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              // Change Destination Button
              OutlinedButton.icon(
                onPressed: () => setState(() => _showDestinationSheet = true),
                icon: const Icon(Icons.swap_horiz, size: 16),
                label: const Text('Change'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _primaryNavy,
                  side: BorderSide(color: Colors.grey.shade300),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Row 2: Distance, Duration, and Live GPS status
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                // Route Distance
                Row(
                  children: [
                    const Icon(Icons.straighten_rounded, size: 18, color: _accentBlue),
                    const SizedBox(width: 6),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Distance', style: TextStyle(fontSize: 10, color: Colors.black54)),
                        Text(
                          _isLoadingRoute ? 'Calculating...' : _formatDistance(_routeDistanceMeters),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ),
                Container(height: 24, width: 1, color: Colors.grey.shade300),

                // Estimated Travel Time
                Row(
                  children: [
                    const Icon(Icons.directions_walk_rounded, size: 18, color: Color(0xFF10B981)),
                    const SizedBox(width: 6),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Est. Walk Time', style: TextStyle(fontSize: 10, color: Colors.black54)),
                        Text(
                          _isLoadingRoute ? 'Calculating...' : _formatDuration(_routeDurationSeconds),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Row 3: Action Buttons (Recenter / External Google Maps)
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _fitRouteBounds,
                  icon: const Icon(Icons.navigation_rounded, size: 18),
                  label: const Text('Fit Route in View'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _primaryNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _openExternalMaps,
                icon: const Icon(Icons.open_in_new_rounded),
                tooltip: 'Open in external maps',
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  foregroundColor: Colors.black87,
                  padding: const EdgeInsets.all(12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Full destination selection bottom sheet with instant search and category filters
  Widget _buildDestinationPickerModal() {
    final filtered = _destinations.where((d) {
      final name = (d['name'] ?? '').toString().toLowerCase();
      final desc = (d['description'] ?? '').toString().toLowerCase();
      final aliases = (d['aliases'] as List?)?.map((a) => a.toString().toLowerCase()).join(' ') ?? '';
      final category = (d['category'] ?? '').toString().toLowerCase();

      final matchesQuery = _searchFilter.isEmpty ||
          name.contains(_searchFilter.toLowerCase()) ||
          desc.contains(_searchFilter.toLowerCase()) ||
          aliases.contains(_searchFilter.toLowerCase());

      final matchesCategory = _selectedCategory == 'all' || category == _selectedCategory;

      return matchesQuery && matchesCategory;
    }).toList();

    return GestureDetector(
      onTap: () => setState(() => _showDestinationSheet = false),
      child: Container(
        color: Colors.black54,
        alignment: Alignment.bottomCenter,
        child: GestureDetector(
          onTap: () {}, // Prevent taps inside sheet from dismissing
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.75,
            ),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Drag handle
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Select Campus Destination',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: _primaryNavy,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _showDestinationSheet = false),
                      ),
                    ],
                  ),
                ),

                // Search Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    onChanged: (val) => setState(() => _searchFilter = val),
                    decoration: InputDecoration(
                      hintText: 'Search Library, Computer Lab, College Building...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      filled: true,
                      fillColor: const Color(0xFFF1F5F9),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Category Chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      _buildFilterChip('all', 'All Places'),
                      _buildFilterChip('academic', 'Academic'),
                      _buildFilterChip('administrative', 'Administrative'),
                      _buildFilterChip('amenity', 'Amenities'),
                      _buildFilterChip('landmark', 'Landmarks'),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),

                // Destination list
                Expanded(
                  child: _isLoadingDestinations
                      ? const Center(child: CircularProgressIndicator(color: _accentBlue))
                      : filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'No campus locations found matching "$_searchFilter"',
                                  style: TextStyle(color: Colors.grey.shade600),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              itemCount: filtered.length,
                              separatorBuilder: (context, index) => const Divider(height: 1, indent: 64),
                              itemBuilder: (context, index) {
                                final loc = filtered[index];
                                final isSelected = loc['name'] == _selectedDestination?['name'];
                                final building = loc['building'] as String? ?? '';
                                final floor = loc['floor'] as String? ?? '';
                                final room = loc['room'] as String? ?? '';
                                final sub = [building, floor, room].where((s) => s.isNotEmpty).join(' • ');

                                return ListTile(
                                  leading: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: isSelected ? _accentBlue : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      _getCategoryIcon(loc['category']),
                                      color: isSelected ? Colors.white : _primaryNavy,
                                      size: 20,
                                    ),
                                  ),
                                  title: Text(
                                    loc['name'] ?? '',
                                    style: TextStyle(
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                                      color: isSelected ? _accentBlue : Colors.black87,
                                    ),
                                  ),
                                  subtitle: sub.isNotEmpty
                                      ? Text(
                                          sub,
                                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                        )
                                      : null,
                                  trailing: isSelected
                                      ? const Icon(Icons.check_circle, color: _accentBlue, size: 20)
                                      : const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.black26),
                                  onTap: () {
                                    setState(() {
                                      _selectedDestination = loc;
                                      _showDestinationSheet = false;
                                    });
                                    _calculateRoute();
                                    _fitRouteBounds();
                                  },
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip(String categoryId, String label) {
    final isSelected = _selectedCategory == categoryId;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: isSelected,
        onSelected: (val) {
          if (val) setState(() => _selectedCategory = categoryId);
        },
        selectedColor: _primaryNavy,
        labelStyle: TextStyle(
          color: isSelected ? Colors.white : Colors.black87,
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
        backgroundColor: const Color(0xFFF1F5F9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        side: BorderSide.none,
      ),
    );
  }

  Widget _buildCircleButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    return Material(
      color: Colors.white,
      elevation: 4,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          child: Icon(icon, size: 22, color: iconColor ?? Colors.black87),
        ),
      ),
    );
  }

  IconData _getCategoryIcon(dynamic category) {
    switch (category?.toString().toLowerCase()) {
      case 'academic':
        return Icons.school_rounded;
      case 'administrative':
        return Icons.account_balance_rounded;
      case 'amenity':
        return Icons.restaurant_rounded;
      case 'events':
        return Icons.theater_comedy_rounded;
      case 'sports':
        return Icons.sports_tennis_rounded;
      case 'landmark':
        return Icons.flag_rounded;
      default:
        return Icons.location_on_rounded;
    }
  }
}

