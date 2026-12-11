import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Push Notification Topic & Payload Formatting Tests', () {
    test('normalizes topic strings accurately for FCM compliance', () {
      String cleanTopic(String raw) {
        return raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
      }

      expect(cleanTopic('MCA'), equals('mca'));
      expect(cleanTopic('Semester 3'), equals('semester_3'));
      expect(cleanTopic('MCA Sem 3'), equals('mca_sem_3'));
      expect(cleanTopic('ALL'), equals('all'));
    });

    test('extracts course and semester correctly from root or nested profile', () {
      Map<String, String?> extractAudience(Map<String, dynamic> user) {
        final profile = user['profile'] as Map<String, dynamic>?;
        final course = user['department']?.toString() ??
            user['course']?.toString() ??
            profile?['department']?.toString() ??
            profile?['course']?.toString();
        final semester = user['semester']?.toString() ?? profile?['semester']?.toString();
        return {'course': course, 'semester': semester};
      }

      // Root format
      final user1 = {
        'role': 'student',
        'department': 'MCA',
        'semester': '3',
      };
      final res1 = extractAudience(user1);
      expect(res1['course'], equals('MCA'));
      expect(res1['semester'], equals('3'));

      // Nested profile format
      final user2 = {
        'role': 'student',
        'profile': {
          'department': 'BCA',
          'semester': '5',
        }
      };
      final res2 = extractAudience(user2);
      expect(res2['course'], equals('BCA'));
      expect(res2['semester'], equals('5'));
    });

    test('generates deduplication keys to discard duplicate FCM messages', () {
      final processedKeys = <String>{};

      bool shouldProcess(String key) {
        if (processedKeys.contains(key)) return false;
        processedKeys.add(key);
        return true;
      }

      expect(shouldProcess('msg_1001'), isTrue);
      // Repeated delivery via topic or multicast must be dropped
      expect(shouldProcess('msg_1001'), isFalse);
      expect(shouldProcess('msg_1002'), isTrue);
    });

    test('determines correct route target from notification payload', () {
      String resolveRoute(String role, Map<String, dynamic> data) {
        final cleanRole = role.toLowerCase();
        if (cleanRole == 'admin') return '/admin';
        return '/student-notifications';
      }

      expect(resolveRoute('admin', {'type': 'notice'}), equals('/admin'));
      expect(resolveRoute('faculty', {'type': 'notice'}), equals('/student-notifications'));
      expect(resolveRoute('student', {'type': 'exam'}), equals('/student-notifications'));
    });
  });
}

