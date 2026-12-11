import 'package:flutter/material.dart';
import 'package:srimca_ai/api_service.dart';
import 'package:srimca_ai/push_notification_service.dart';

/// ================= FACULTY NOTIFICATIONS PAGE =================
/// Displays notices, events, and academic announcements for Faculty
class FacultyNotificationsPage extends StatefulWidget {
  const FacultyNotificationsPage({super.key});

  @override
  State<FacultyNotificationsPage> createState() => _FacultyNotificationsPageState();
}

class _FacultyNotificationsPageState extends State<FacultyNotificationsPage> {
  List<Map<String, dynamic>> notifications = [];
  bool isLoading = true;
  String selectedFilter = 'all'; // 'all', 'notice', 'event', 'exam'

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    setState(() => isLoading = true);
    try {
      // Fetch role-based notifications for faculty (includes notices, events, exams)
      final notifs = await ApiService.getMyNotifications(
        type: selectedFilter == 'all' ? null : selectedFilter,
      );

      if (mounted) {
        setState(() {
          notifications = notifs;
          isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error loading faculty notifications: $e');
      if (mounted) {
        final demo = _getDemoNotifications();
        final filtered = selectedFilter == 'all'
            ? demo
            : demo.where((n) => n["type"] == selectedFilter).toList();
        setState(() {
          notifications = filtered;
          isLoading = false;
        });
      }
    }
  }

  List<Map<String, dynamic>> _getDemoNotifications() {
    return [
      {
        "title": "Faculty Meeting: Semester Curriculum Review",
        "message": "All faculty members are requested to attend the upcoming syllabus review meeting in Conference Hall A.",
        "date": "2026-03-01",
        "type": "notice",
        "is_read": false,
      },
      {
        "title": "Annual Tech Fest 2026 - Faculty Coordinators",
        "message": "Faculty event convenors and judges for the hackathon and project expo are requested to register.",
        "date": "2026-02-28",
        "type": "event",
        "is_read": false,
      },
      {
        "title": "End-Term Practical Exam Schedule Released",
        "message": "Please review your allotted external and internal exam duty schedule on the university portal.",
        "date": "2026-02-25",
        "type": "exam",
        "is_read": true,
      },
    ];
  }

  void _showTestNotificationSheet() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Container(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E88E5).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.notifications_active, color: Color(0xFF1E88E5)),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'Test Heads-Up & Lock-Screen Alerts',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Trigger an instant Heads-Up overlay banner & lock-screen notification on this device to preview delivery.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 18),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: Colors.blue.shade50,
                leading: const Icon(Icons.campaign, color: Colors.blue),
                title: const Text('Test Notice Notification (Heads-Up)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                subtitle: const Text('Pops down on overlay screen + public lock screen', style: TextStyle(fontSize: 11)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await PushNotificationService.showTestNotification(category: 'notice', role: 'faculty');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('📢 Heads-Up & Lock-Screen Notice alert triggered!'),
                        behavior: SnackBarBehavior.floating,
                        backgroundColor: Colors.blue,
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: Colors.amber.shade50,
                leading: const Icon(Icons.event_available, color: Colors.amber),
                title: const Text('Test Event Notification (Heads-Up)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                subtitle: const Text('Pops down on overlay screen + public lock screen', style: TextStyle(fontSize: 11)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await PushNotificationService.showTestNotification(category: 'event', role: 'faculty');
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('🎉 Heads-Up & Lock-Screen Event alert triggered!'),
                        behavior: SnackBarBehavior.floating,
                        backgroundColor: Colors.amber,
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: Colors.deepPurple.shade50,
                leading: const Icon(Icons.cloud_upload_rounded, color: Colors.deepPurple),
                title: const Text('Live Server FCM Push Notification', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
                subtitle: const Text('Dispatches real FCM push from Firebase backend server', style: TextStyle(fontSize: 11)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final sent = await ApiService.sendTestPushNotification(
                    title: '🚀 SRIMCA Live Faculty FCM Test',
                    body: 'Faculty alert successfully broadcast via Firebase Cloud Messaging.',
                    targetRole: 'faculty',
                  );
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(sent
                            ? '🚀 Live FCM push notification dispatched from server!'
                            : '⚠️ Server push request completed.'),
                        behavior: SnackBarBehavior.floating,
                        backgroundColor: sent ? Colors.deepPurple : Colors.orange,
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Faculty Notifications",
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        backgroundColor: const Color(0xFF1A237E),
        actions: [
          IconButton(
            icon: const Icon(Icons.notification_add_outlined),
            tooltip: 'Test Heads-Up Alert',
            onPressed: _showTestNotificationSheet,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadNotifications,
          ),
        ],
      ),
      body: Column(
        children: [
          // Filter Chips Row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: Colors.grey.shade100,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildFilterChip('All', 'all'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Notices', 'notice'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Events', 'event'),
                  const SizedBox(width: 8),
                  _buildFilterChip('Exams', 'exam'),
                ],
              ),
            ),
          ),

          // Notification List
          Expanded(
            child: isLoading
                ? const Center(child: CircularProgressIndicator())
                : notifications.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.notifications_none, size: 64, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            Text(
                              "No $selectedFilter notifications available",
                              style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(16),
                        itemCount: notifications.length,
                        itemBuilder: (context, index) {
                          final notification = notifications[index];
                          Color typeColor;
                          IconData typeIcon;
                          
                          String notifType = (notification["type"] ?? notification["notification_type"] ?? "notice")
                              .toString()
                              .toLowerCase();
                          switch (notifType) {
                            case "exam":
                              typeColor = const Color(0xFFEF4444);
                              typeIcon = Icons.assignment_late_rounded;
                              break;
                            case "event":
                              typeColor = const Color(0xFFF59E0B);
                              typeIcon = Icons.event_available_rounded;
                              break;
                            case "assignment":
                              typeColor = Colors.purple;
                              typeIcon = Icons.assignment_turned_in;
                              break;
                            case "upload":
                            case "material":
                              typeColor = Colors.teal;
                              typeIcon = Icons.upload_file;
                              break;
                            default:
                              typeColor = const Color(0xFF0284C7);
                              typeIcon = Icons.campaign_rounded;
                          }
                          
                          // Format date
                          String dateStr = "Recent";
                          if (notification["created_at"] != null) {
                            try {
                              final date = notification["created_at"];
                              if (date is String) {
                                dateStr = date.substring(0, 10);
                              }
                            } catch (_) {}
                          } else if (notification["date"] != null) {
                            dateStr = notification["date"].toString();
                          }
                          
                          final isRead = notification["is_read"] ?? false;
                          
                          return Card(
                            margin: const EdgeInsets.only(bottom: 12),
                            elevation: isRead ? 1 : 3,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: isRead ? Colors.transparent : typeColor.withValues(alpha: 0.4),
                                width: 1,
                              ),
                            ),
                            color: isRead ? Colors.white : typeColor.withValues(alpha: 0.04),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: typeColor.withValues(alpha: 0.15),
                                child: Icon(typeIcon, color: typeColor),
                              ),
                              title: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: typeColor.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      notifType.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        color: typeColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      notification["title"] ?? "Notification",
                                      style: TextStyle(
                                        fontWeight: isRead ? FontWeight.w500 : FontWeight.bold,
                                        fontSize: 13.5,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 4),
                                  Text(
                                    notification["message"] ?? "",
                                    style: const TextStyle(fontSize: 12),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    dateStr,
                                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  ),
                                ],
                              ),
                              trailing: isRead 
                                  ? null 
                                  : Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: typeColor,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                              onTap: () async {
                                if (!isRead && notification["_id"] != null) {
                                  await ApiService.markNotificationAsRead(notification["_id"]);
                                  _loadNotifications();
                                }
                              },
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final isSelected = selectedFilter == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() => selectedFilter = value);
          _loadNotifications();
        }
      },
      selectedColor: const Color(0xFF1A237E),
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : Colors.black87,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        fontSize: 12,
      ),
    );
  }
}
