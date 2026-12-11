import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:srimca_ai/api_service.dart';
import 'package:srimca_ai/local_notification_service.dart';
import 'package:srimca_ai/widgets/heads_up_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

/// Global navigator key for notification click navigation
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Top-level FCM Background Message Handler
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint("Handling background FCM message: ${message.messageId} - ${message.data}");
}

/// Push Notification Service - Handles Firebase Cloud Messaging, Heads-Up Banners & Lock-Screen Notifications
class PushNotificationService {
  static final FirebaseMessaging _firebaseMessaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications = FlutterLocalNotificationsPlugin();
  
  static RemoteMessage? _pendingInitialMessage;
  static bool _isNavigating = false;
  static final Set<String> _processedMessageKeys = {};

  // Dedicated Heads-Up & Lock-Screen Channel
  static const AndroidNotificationChannel headsUpChannel = AndroidNotificationChannel(
    'srimca_heads_up_channel',
    'SRIMCA Heads-Up & Lock-Screen Alerts',
    description: 'High-priority overlay screen banners and public lock-screen notifications for notices, events, and exams.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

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

  /// Initialize push notifications
  static Future<void> initialize() async {
    try {
      // Connect logout callback for automatic FCM cleanup
      AuthService.onLogoutCallback = handleLogout;

      // Request permission for iOS/Android
      if (!kIsWeb) {
        final settings = await _firebaseMessaging.requestPermission(
          alert: true,
          badge: true,
          sound: true,
          provisional: false,
        );
        debugPrint('FCM Notification permission status: ${settings.authorizationStatus}');

        await _firebaseMessaging.setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      }
      
      // Get FCM token
      final token = await _firebaseMessaging.getToken();
      debugPrint('FCM Token acquired: $token');
      
      // Save token to backend for push notifications
      if (token != null) {
        await _saveTokenToBackend(token);
      }

      // Auto-sync token when Firebase refreshes it
      _firebaseMessaging.onTokenRefresh.listen((newToken) async {
        debugPrint('FCM Token refreshed: $newToken');
        await _saveTokenToBackend(newToken);
      });
      
      // Initialize local notifications - mobile only
      if (!kIsWeb) {
        await _initializeLocalNotifications();

        // 1. Foreground message handler
        FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

        // 2. Background tap handler (when app was minimized in background)
        FirebaseMessaging.onMessageOpenedApp.listen((message) {
          debugPrint('FCM onMessageOpenedApp: ${message.data}');
          navigateFromData(message.data);
        });
        
        // 3. Terminated launch handler (when app was closed/terminated)
        final initialMessage = await _firebaseMessaging.getInitialMessage();
        if (initialMessage != null) {
          debugPrint('FCM getInitialMessage found: ${initialMessage.data}');
          _pendingInitialMessage = initialMessage;
          _schedulePendingNotificationCheck();
        }
      }
    } catch (e) {
      debugPrint('PushNotificationService init error: $e');
    }
  }

  /// Schedule checking and delivering pending initial notification once navigator is mounted
  static void _schedulePendingNotificationCheck() {
    Future.delayed(const Duration(milliseconds: 800), () {
      checkPendingNotification();
    });
  }

  /// Check if an initial notification launched the app and navigate to it
  static void checkPendingNotification() {
    if (_pendingInitialMessage != null && navigatorKey.currentState != null) {
      final data = _pendingInitialMessage!.data;
      _pendingInitialMessage = null;
      debugPrint('Processing pending launch notification: $data');
      navigateFromData(data);
    }
  }
  
  /// Initialize local notifications & register Android Channels
  static Future<void> _initializeLocalNotifications() async {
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
    
    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    // Create Android Notification Channels
    final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(headsUpChannel);
      await androidPlugin.createNotificationChannel(highChannel);
      await androidPlugin.createNotificationChannel(defaultChannel);
      await androidPlugin.createNotificationChannel(lowChannel);
      await androidPlugin.requestNotificationsPermission();
      debugPrint('Registered Android Notification Channels including Heads-Up & Lock-Screen channel');
    }
  }
  
  /// Save FCM token to backend
  static Future<void> _saveTokenToBackend(String token) async {
    try {
      final isLoggedIn = await AuthService.isLoggedIn();
      if (!isLoggedIn) {
        debugPrint('User not logged in yet. Token stored locally for post-login registration.');
        return;
      }
      final success = await ApiService.saveFcmToken(token, deviceType: 'android');
      if (success) {
        debugPrint('FCM token registered with backend successfully.');
      } else {
        debugPrint('FCM token save request completed.');
      }
    } catch (e) {
      debugPrint('Error saving FCM token: $e');
    }
  }

  /// Sync token with backend upon user login
  static Future<void> syncTokenWithBackend() async {
    try {
      final token = await _firebaseMessaging.getToken();
      if (token != null) {
        await ApiService.saveFcmToken(token, deviceType: 'android');
        debugPrint('Synced device FCM token with authenticated user.');
      }
    } catch (e) {
      debugPrint('Error syncing token on login: $e');
    }
  }

  /// Clean up FCM token from backend and topics upon user logout
  static Future<void> handleLogout() async {
    try {
      final token = await _firebaseMessaging.getToken();
      if (token != null) {
        await ApiService.removeFcmToken(token);
        debugPrint('Removed device FCM token from backend.');
      }
      // Unsubscribe from general topics
      await unsubscribeFromTopic('student');
      await unsubscribeFromTopic('faculty');
      await unsubscribeFromTopic('admin');
      await unsubscribeFromTopic('mca');
      await unsubscribeFromTopic('bca');
      await unsubscribeFromTopic('mca_sem3');
      await unsubscribeFromTopic('notice');
      await unsubscribeFromTopic('exam');
      await unsubscribeFromTopic('event');
    } catch (e) {
      debugPrint('Error during push notification logout cleanup: $e');
    }
  }

  /// Handle foreground messages: triggers In-App Heads-Up Overlay Banner & Lock-Screen system alert
  static void _handleForegroundMessage(RemoteMessage message) {
    debugPrint('Received foreground FCM message: ${message.notification?.title}');
    
    // Deduplication check: prevent showing duplicate banners when message arrives via both token & topic
    final msgId = message.messageId;
    final notifId = message.data['notification_id'] ?? message.data['notice_id'] ?? message.data['related_id'];
    final dedupeKey = msgId ?? (notifId != null ? 'id_$notifId' : '${message.data['title']}_${message.data['message']}');
    if (dedupeKey.isNotEmpty) {
      if (_processedMessageKeys.contains(dedupeKey)) {
        debugPrint('Duplicate foreground FCM message ignored: $dedupeKey');
        return;
      }
      _processedMessageKeys.add(dedupeKey);
      Future.delayed(const Duration(seconds: 30), () {
        _processedMessageKeys.remove(dedupeKey);
      });
    }

    final title = message.notification?.title ?? message.data['title'] ?? 'SRIMCA Campus Update';
    final body = message.notification?.body ?? message.data['message'] ?? message.data['content'] ?? '';
    final priority = message.data['priority'] ?? 'high';
    final category = message.data['category'] ?? message.data['type'] ?? 'notice';
    final targetRole = message.data['target_role'] ?? 'all';

    final payloadString = jsonEncode(message.data);

    // 1. Show the In-App Floating Heads-Up Banner on the overlay screen
    try {
      HeadsUpOverlay.show(
        title: title,
        message: body,
        category: category,
        targetRole: targetRole,
        payload: payloadString,
        onTap: () => navigateFromData(message.data),
      );
    } catch (overlayErr) {
      debugPrint('Heads-Up overlay banner error: $overlayErr');
    }

    // 2. Post native system Heads-Up & Lock-Screen notification
    _showLocalNotification(
      title: title,
      body: body,
      payload: payloadString,
      priorityTag: priority,
      category: category,
      targetRole: targetRole,
    );
  }
  
  /// Handle notification tap when app is opened via local notification
  static void _onNotificationTapped(NotificationResponse response) async {
    debugPrint('Local notification tapped response payload: ${response.payload}');
    Map<String, dynamic> data = {};
    if (response.payload != null && response.payload!.isNotEmpty) {
      try {
        data = jsonDecode(response.payload!) as Map<String, dynamic>;
      } catch (e) {
        debugPrint('Failed to jsonDecode notification payload: $e');
        data = {'notice_id': response.payload};
      }
    }
    navigateFromData(data);
  }

  /// Perform navigation based on notification data payload
  static void navigateFromData(Map<String, dynamic> data) async {
    if (_isNavigating) return;
    _isNavigating = true;

    try {
      final noticeId = data['notice_id'] ?? data['related_id'] ?? data['notification_id'] ?? '';
      final title = data['title'] ?? '';
      final content = data['message'] ?? data['content'] ?? '';
      final type = data['type'] ?? data['category'] ?? 'notice';

      debugPrint('Navigating to notice: noticeId=$noticeId, title=$title');

      final user = await AuthService.getUser();
      final role = (user?['role'] as String? ?? 'student').toLowerCase();

      final nav = navigatorKey.currentState;
      if (nav == null) {
        debugPrint('Navigator state not ready yet; storing pending data.');
        _pendingInitialMessage = RemoteMessage(data: data);
        _schedulePendingNotificationCheck();
        return;
      }

      final navArgs = {
        'noticeId': noticeId.toString(),
        'notice_id': noticeId.toString(),
        'title': title.toString(),
        'message': content.toString(),
        'content': content.toString(),
        'type': type.toString(),
        'category': type.toString(),
      };

      if (role == 'admin') {
        nav.pushNamed('/admin', arguments: navArgs);
      } else if (role == 'faculty') {
        nav.pushNamed('/student-notifications', arguments: navArgs);
      } else {
        // Students navigate directly to Student Notifications with the notice payload
        nav.pushNamed('/student-notifications', arguments: navArgs);
      }
    } catch (e) {
      debugPrint('Error in navigateFromData: $e');
      navigatorKey.currentState?.pushNamed('/student-notifications', arguments: data);
    } finally {
      Future.delayed(const Duration(milliseconds: 500), () {
        _isNavigating = false;
      });
    }
  }
  
  /// Show local notification with Heads-Up max importance and Lock-Screen public visibility
  static Future<void> _showLocalNotification({
    required String title,
    required String body,
    String? payload,
    String priorityTag = 'high',
    String category = 'notice',
    String targetRole = 'all',
  }) async {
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
    
    // Deterministic ID prevents duplicate notifications stacking in Android shade
    final int notifId = (payload != null && payload.isNotEmpty)
        ? payload.hashCode.abs() % 100000
        : DateTime.now().millisecondsSinceEpoch.remainder(100000);

    await _localNotifications.show(
      notifId,
      title,
      body,
      details,
      payload: payload,
    );
  }
  
  /// Subscribe to topic (for role/course/sem notifications)
  static Future<void> subscribeToTopic(String topic) async {
    final cleanTopic = topic.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
    if (cleanTopic.isNotEmpty) {
      await _firebaseMessaging.subscribeToTopic(cleanTopic);
      debugPrint('Subscribed to FCM topic: $cleanTopic');
    }
  }
  
  /// Unsubscribe from topic
  static Future<void> unsubscribeFromTopic(String topic) async {
    final cleanTopic = topic.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
    if (cleanTopic.isNotEmpty) {
      await _firebaseMessaging.unsubscribeFromTopic(cleanTopic);
      debugPrint('Unsubscribed from FCM topic: $cleanTopic');
    }
  }
  
  /// Subscribe user to role-based and course/semester topics
  static Future<void> subscribeToRoleAndCourseTopics({
    required String role,
    String? course,
    String? semester,
  }) async {
    try {
      final cleanRole = role.trim().toLowerCase();
      
      // All users receive 'all'
      await subscribeToTopic('all');

      if (cleanRole == 'admin') {
        // ADMIN RECEIVES ALL NOTIFICATIONS!
        await subscribeToTopic('admin');
        await subscribeToTopic('student');
        await subscribeToTopic('faculty');
        await subscribeToTopic('notice');
        await subscribeToTopic('event');
        await subscribeToTopic('exam');
        await subscribeToTopic('assignment');
        debugPrint('Admin successfully subscribed to ALL notification topics!');
        return;
      }

      if (cleanRole == 'faculty') {
        // Faculty receives faculty, notice, event, exam notifications
        await subscribeToTopic('faculty');
        await subscribeToTopic('notice');
        await subscribeToTopic('event');
        await subscribeToTopic('exam');
        debugPrint('Faculty successfully subscribed to faculty, notice, event, exam topics');
        return;
      }

      // Student receives student topics, course, and semester topics
      await subscribeToTopic('student');
      await subscribeToTopic('notice');
      await subscribeToTopic('event');
      await subscribeToTopic('exam');
      await subscribeToTopic('assignment');
      
      if (course != null && course.isNotEmpty) {
        final courseClean = course.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        await subscribeToTopic(courseClean);
        
        if (semester != null && semester.isNotEmpty) {
          // Extract semester digits (e.g. 'Semester 3', 'Sem 3', '3' -> 'sem3')
          final digits = semester.replaceAll(RegExp(r'[^0-9]'), '');
          final semCode = digits.isNotEmpty ? 'sem$digits' : semester.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          await subscribeToTopic('${courseClean}_$semCode');
          debugPrint('Student subscribed to course/sem topic: ${courseClean}_$semCode');
        }
      }
    } catch (e) {
      debugPrint('Error subscribing to topics: $e');
    }
  }
  
  /// Legacy wrapper for backwards compatibility
  static Future<void> subscribeToRoleTopics(String role) async {
    await subscribeToRoleAndCourseTopics(role: role);
  }

  /// Check whether notification permission is allowed by the user in Android OS Settings
  static Future<bool> areNotificationsEnabled() async {
    if (kIsWeb) return true;
    try {
      final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        return await androidPlugin.areNotificationsEnabled() ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('Error checking notification permission: $e');
      return true;
    }
  }

  /// Request Android 13+ POST_NOTIFICATIONS permission explicitly
  static Future<bool> requestNotificationPermission() async {
    if (kIsWeb) return true;
    try {
      final androidPlugin = _localNotifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        final granted = await androidPlugin.requestNotificationsPermission();
        return granted ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('Error requesting notification permission: $e');
      return false;
    }
  }

  /// Send an instant test Heads-Up and Lock-Screen notification on device
  static Future<bool> showTestNotification({
    String category = 'notice',
    String role = 'student',
  }) async {
    try {
      final enabled = await areNotificationsEnabled();

      if (!enabled) {
        debugPrint(
          'Warning: Notification permission is blocked in OS Settings.',
        );

        final granted = await requestNotificationPermission();
        if (!granted) {
          debugPrint('Notification permission was not granted.');
          return false;
        }
      }

      final isEvent = category.toLowerCase() == 'event';

      final title = isEvent
          ? 'SRIMCA Annual Tech Fest & Cultural Event 2026'
          : 'Campus Notice: Revised Academic & Exam Calendar';

      final body = isEvent
          ? 'Registrations open for students and faculty. Exciting hackathons, coding contests, and guest workshops!'
          : 'All students and faculty are requested to review the updated examination guidelines and holiday schedules.';

      await LocalNotificationService.showNotification(
        id: 99999,
        title: title,
        body: body,
        category: isEvent ? 'event' : 'notice',
        targetRole: role.toLowerCase() == 'admin'
            ? 'admin'
            : (role.toLowerCase() == 'faculty' ? 'faculty' : 'student'),
        priorityTag: 'high',
      );

      debugPrint('Test notification sent successfully.');
      return true;
    } catch (e, stackTrace) {
      debugPrint('Test notification error: $e');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  /// Comprehensive post-login sync: registers token & subscribes to role, course, and semester topics
  static Future<void> onUserAuthenticated(Map<String, dynamic> user) async {
    if (kIsWeb) return;
    try {
      await syncTokenWithBackend();
      final role = (user['role'] as String? ?? '').toLowerCase();
      if (role.isNotEmpty) {
        final profile = user['profile'] as Map<String, dynamic>?;
        final course = user['department']?.toString() ??
            user['course']?.toString() ??
            profile?['department']?.toString() ??
            profile?['course']?.toString();
        final semester = user['semester']?.toString() ?? profile?['semester']?.toString();
        await subscribeToRoleAndCourseTopics(
          role: role,
          course: course,
          semester: semester,
        );
      }
    } catch (e) {
      debugPrint('PushNotificationService onUserAuthenticated error: $e');
    }
  }

  /// Comprehensive post-logout cleanup
  static Future<void> onUserLoggedOut() async {
    if (kIsWeb) return;
    try {
      await handleLogout();
    } catch (e) {
      debugPrint('PushNotificationService onUserLoggedOut error: $e');
    }
  }

  /// Get FCM token
  static Future<String?> getToken() async {
    return await _firebaseMessaging.getToken();
  }
}
