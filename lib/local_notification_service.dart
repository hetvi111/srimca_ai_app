import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:srimca_ai/api_service.dart';
import 'package:srimca_ai/push_notification_service.dart' show navigatorKey;
import 'package:srimca_ai/widgets/heads_up_overlay.dart';

/// Local Notification Service - Pure Local Notifications, Heads-Up Banners, Lock-Screen & Polling
class LocalNotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();
  
  static Timer? _pollingTimer;
  static const String _notifiedIdsKey = 'notified_notice_ids';
  static bool _isChecking = false;

  // Dedicated Heads-Up & Lock-Screen High Importance Channel
  static const AndroidNotificationChannel headsUpChannel = AndroidNotificationChannel(
    'srimca_heads_up_channel',
    'SRIMCA Heads-Up & Lock-Screen Alerts',
    description: 'High-priority overlay screen banners and public lock-screen notifications for notices, events, and exams.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  // Fallback Android Notification Channels
  static const AndroidNotificationChannel highChannel = AndroidNotificationChannel(
    'srimca_high_priority',
    'High Priority Notifications',
    description: 'Emergency alerts and important exam schedules',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  static const AndroidNotificationChannel defaultChannel = AndroidNotificationChannel(
    'srimca_default',
    'Default Notifications',
    description: 'General notices, assignments, and campus events',
    importance: Importance.defaultImportance,
  );

  static const AndroidNotificationChannel lowChannel = AndroidNotificationChannel(
    'srimca_low',
    'Low Priority Notifications',
    description: 'General informational updates and circulars',
    importance: Importance.low,
  );

  /// Initialize local notifications plugin & channels
  static Future<void> initialize() async {
    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosSettings = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );

      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _notificationsPlugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _onNotificationTapped,
      );

      if (!kIsWeb) {
        final androidPlugin = _notificationsPlugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        if (androidPlugin != null) {
          // Register the high-priority Heads-Up & Lock-Screen channel first
          await androidPlugin.createNotificationChannel(headsUpChannel);
          await androidPlugin.createNotificationChannel(highChannel);
          await androidPlugin.createNotificationChannel(defaultChannel);
          await androidPlugin.createNotificationChannel(lowChannel);
          await androidPlugin.requestNotificationsPermission();
          debugPrint('LocalNotificationService: Heads-Up & Lock-Screen channels initialized.');
        }
      }
    } catch (e) {
      debugPrint('LocalNotificationService initialize error: $e');
    }
  }

  /// Handle notification tap action - routes user based on role and payload
  static void _onNotificationTapped(NotificationResponse response) async {
    debugPrint('Notification tapped with payload: ${response.payload}');
    try {
      final user = await AuthService.getUser();
      final role = (user?['role'] as String? ?? '').toLowerCase();

      final nav = navigatorKey.currentState;
      if (nav == null) return;

      if (role == 'admin') {
        nav.pushNamed('/admin');
      } else if (role == 'faculty') {
        nav.pushNamed('/faculty');
      } else {
        nav.pushNamed('/student-notifications');
      }
    } catch (e) {
      debugPrint('Error navigating on notification tap: $e');
      navigatorKey.currentState?.pushNamed('/student-notifications');
    }
  }

  /// Check for new notices/events from API and trigger Heads-Up & Lock-Screen notifications
  static Future<void> checkAndNotifyNewNotices() async {
    if (_isChecking) return;
    _isChecking = true;

    try {
      final user = await AuthService.getUser();
      final role = (user?['role'] as String? ?? 'student').toLowerCase();

      // Fetch role-specific notifications (for admin this returns ALL notifications)
      List<dynamic> items = [];
      try {
        final myNotifs = await ApiService.getMyNotifications();
        if (myNotifs.isNotEmpty) {
          items = myNotifs;
        }
      } catch (_) {}

      // Fallback to public notices if no authenticated notifications found
      if (items.isEmpty) {
        final notices = await ApiService.getNotices();
        items = notices;
      }

      if (items.isEmpty) {
        _isChecking = false;
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      final List<String>? storedIds = prefs.getStringList(_notifiedIdsKey);

      // Guard: On first launch/check, store existing notice IDs without showing spam notifications
      if (storedIds == null) {
        final initialIds = items
            .map((n) => _extractId(n))
            .where((id) => id.isNotEmpty)
            .toList();
        await prefs.setStringList(_notifiedIdsKey, initialIds);
        debugPrint('LocalNotificationService: Initialized with ${initialIds.length} existing items.');
        _isChecking = false;
        return;
      }

      final notifiedSet = Set<String>.from(storedIds);
      bool hasNewItems = false;

      for (final item in items) {
        final String itemId = _extractId(item);
        if (itemId.isEmpty) continue;

        if (!notifiedSet.contains(itemId)) {
          final String title = item['title']?.toString() ?? 'SRIMCA Campus Update';
          final String body = item['message']?.toString() ??
              item['content']?.toString() ??
              item['description']?.toString() ??
              'A new announcement has been posted.';
          final String category = (item['type'] ?? item['category'] ?? 'notice').toString();
          final String targetRole = (item['target_role'] ?? 'all').toString();
          final String priority = item['priority']?.toString().toLowerCase() ?? 'high';

          // Trigger both system Heads-Up & Lock-Screen notification, and In-App overlay banner
          await showNotification(
            id: itemId.hashCode.abs(),
            title: title,
            body: body,
            payload: itemId,
            priorityTag: priority,
            category: category,
            targetRole: role == 'admin' ? 'admin' : targetRole,
          );

          notifiedSet.add(itemId);
          hasNewItems = true;
          debugPrint('LocalNotificationService: Notified new item ID: $itemId for role: $role');
        }
      }

      if (hasNewItems) {
        await prefs.setStringList(_notifiedIdsKey, notifiedSet.toList());
      }
    } catch (e) {
      debugPrint('Error during checkAndNotifyNewNotices: $e');
    } finally {
      _isChecking = false;
    }
  }

  /// Display a local notification with Heads-Up Banner, Lock-Screen Public Visibility, and In-App Overlay
  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
    String priorityTag = 'high',
    String category = 'notice',
    String targetRole = 'all',
  }) async {
    try {
      // 1. Trigger the In-App Heads-Up Overlay Banner (for floating peek on active screen)
      try {
        HeadsUpOverlay.show(
          title: title,
          message: body,
          category: category,
          targetRole: targetRole,
          payload: payload,
        );
      } catch (overlayErr) {
        debugPrint('In-app heads up banner presentation error: $overlayErr');
      }

      // 2. Build Android System Notification Details configured for Heads-Up peek & Lock-Screen
      final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        headsUpChannel.id,
        headsUpChannel.name,
        channelDescription: headsUpChannel.description,
        importance: Importance.max,
        priority: Priority.max,
        // CRITICAL FOR LOCK-SCREEN: NotificationVisibility.public displays full content on Lock Screen
        visibility: NotificationVisibility.public,
        playSound: true,
        enableVibration: true,
        showWhen: true,
        ticker: title,
        category: category.toLowerCase() == 'event'
            ? AndroidNotificationCategory.event
            : AndroidNotificationCategory.reminder,
        styleInformation: BigTextStyleInformation(
          body,
          contentTitle: title,
          summaryText: '${category.toUpperCase()} • $targetRole',
        ),
      );

      const iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );

      await _notificationsPlugin.show(
        id,
        title,
        body,
        details,
        payload: payload,
      );
    } catch (e) {
      debugPrint('Error displaying local notification: $e');
    }
  }

  /// Start periodic foreground polling for new notices/events
  static void startPolling({Duration interval = const Duration(minutes: 3)}) {
    stopPolling();
    debugPrint('LocalNotificationService: Starting polling every ${interval.inMinutes} minutes.');
    checkAndNotifyNewNotices();
    _pollingTimer = Timer.periodic(interval, (_) {
      checkAndNotifyNewNotices();
    });
  }

  /// Stop polling timer
  static void stopPolling() {
    if (_pollingTimer != null) {
      _pollingTimer!.cancel();
      _pollingTimer = null;
      debugPrint('LocalNotificationService: Polling stopped.');
    }
  }

  /// Helper to extract notice/notification string identifier
  static String _extractId(Map<String, dynamic> item) {
    if (item['id'] != null) return item['id'].toString();
    if (item['_id'] != null) return item['_id'].toString();
    if (item['title'] != null && item['created_at'] != null) {
      return '${item['title']}_${item['created_at']}';
    }
    if (item['title'] != null) return item['title'].toString();
    return '';
  }
}
