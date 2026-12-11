import 'package:flutter_test/flutter_test.dart';
import 'package:srimca_ai/voice_assistant_service.dart';

void main() {
  group('VoiceAssistantService Markdown Cleaner Tests', () {
    test('cleans bold, italic and code formatting', () {
      const input = 'Welcome to **SRIMCA AI**! Check `MCA` and *BCA* courses.';
      final cleaned = VoiceAssistantService.cleanMarkdownForSpeech(input);
      expect(cleaned, equals('Welcome to SRIMCA AI! Check MCA and BCA courses.'));
    });

    test('converts links to text and removes URLs', () {
      const input = 'Visit our [Official Portal](https://srimca.edu.in) or https://srimca.edu.in/about';
      final cleaned = VoiceAssistantService.cleanMarkdownForSpeech(input);
      expect(cleaned, equals('Visit our Official Portal or'));
    });

    test('cleans headers, lists and quotes into clean spoken sentences', () {
      const input = '''
# SRIMCA Campus Facilities
- State-of-the-art computer labs
- Central library with 50000+ books
> Ranked top in south Gujarat
''';
      final cleaned = VoiceAssistantService.cleanMarkdownForSpeech(input);
      expect(cleaned.contains('SRIMCA Campus Facilities.'), isTrue);
      expect(cleaned.contains('State-of-the-art computer labs.'), isTrue);
      expect(cleaned.contains('Central library with 50000+ books.'), isTrue);
      expect(cleaned.contains('Ranked top in south Gujarat.'), isTrue);
    });

    test('handles empty and null-safe strings', () {
      expect(VoiceAssistantService.cleanMarkdownForSpeech(''), equals(''));
      expect(VoiceAssistantService.cleanMarkdownForSpeech('   '), equals(''));
    });
  });
}

