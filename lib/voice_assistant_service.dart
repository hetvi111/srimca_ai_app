import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// State of speech recognition
enum VoiceListeningState {
  idle,
  initializing,
  listening,
  processing,
  error,
  unavailable,
  permissionDenied,
}

/// Service managing Speech-to-Text (STT) and Text-to-Speech (TTS)
/// for the SRIMCA AI Assistant.
class VoiceAssistantService {
  static const String _autoSpeakPrefKey = 'srimca_ai_auto_speak_voice';

  final SpeechToText _speechToText;
  final FlutterTts _flutterTts;

  bool _isSpeechInitialized = false;
  bool _isTtsInitialized = false;
  bool _isInitializingSpeech = false;

  final ValueNotifier<VoiceListeningState> listeningStateNotifier =
      ValueNotifier<VoiceListeningState>(VoiceListeningState.idle);

  final ValueNotifier<double> soundLevelNotifier = ValueNotifier<double>(0.0);

  final ValueNotifier<String?> activeSpeakingIdNotifier =
      ValueNotifier<String?>(null);

  final ValueNotifier<bool> autoSpeakNotifier = ValueNotifier<bool>(false);

  VoiceAssistantService({
    SpeechToText? speechToText,
    FlutterTts? flutterTts,
  })  : _speechToText = speechToText ?? SpeechToText(),
        _flutterTts = flutterTts ?? FlutterTts() {
    _loadAutoSpeakPref();
  }

  bool get isListening => _speechToText.isListening;
  bool get isSpeaking => activeSpeakingIdNotifier.value != null;
  bool get isSpeechAvailable => _speechToText.isAvailable;
  Future<bool> get hasSpeechPermission => _speechToText.hasPermission;

  /// Load persisted auto-speak preference
  Future<void> _loadAutoSpeakPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      autoSpeakNotifier.value = prefs.getBool(_autoSpeakPrefKey) ?? false;
    } catch (e) {
      debugPrint('Error loading auto-speak preference: $e');
    }
  }

  /// Toggle or set auto-speak preference
  Future<bool> setAutoSpeak(bool enable) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoSpeakPrefKey, enable);
      autoSpeakNotifier.value = enable;
      return true;
    } catch (e) {
      debugPrint('Error saving auto-speak preference: $e');
      return false;
    }
  }

  /// Initialize Speech-to-Text engine
  Future<bool> initializeSpeech({
    void Function(String status)? onStatus,
    void Function(String error)? onError,
  }) async {
    if (_isSpeechInitialized) return true;
    if (_isInitializingSpeech) return false;

    _isInitializingSpeech = true;
    listeningStateNotifier.value = VoiceListeningState.initializing;

    try {
      final available = await _speechToText.initialize(
        onStatus: (status) {
          debugPrint('STT Status: $status');
          if (status == 'listening') {
            listeningStateNotifier.value = VoiceListeningState.listening;
          } else if (status == 'notListening' || status == 'done') {
            if (listeningStateNotifier.value == VoiceListeningState.listening) {
              listeningStateNotifier.value = VoiceListeningState.idle;
            }
            soundLevelNotifier.value = 0.0;
          }
          onStatus?.call(status);
        },
        onError: (SpeechRecognitionError error) {
          debugPrint('STT Error: ${error.errorMsg} (permanent: ${error.permanent})');
          if (error.errorMsg.toLowerCase().contains('permission') ||
              error.errorMsg.toLowerCase().contains('denied')) {
            listeningStateNotifier.value = VoiceListeningState.permissionDenied;
          } else {
            listeningStateNotifier.value = VoiceListeningState.error;
          }
          soundLevelNotifier.value = 0.0;
          onError?.call(error.errorMsg);
        },
        debugLogging: kDebugMode,
      );

      _isSpeechInitialized = available;
      _isInitializingSpeech = false;

      if (!available) {
        final hasPerm = await _speechToText.hasPermission;
        if (!hasPerm) {
          listeningStateNotifier.value = VoiceListeningState.permissionDenied;
        } else {
          listeningStateNotifier.value = VoiceListeningState.unavailable;
        }
      } else {
        listeningStateNotifier.value = VoiceListeningState.idle;
      }

      return available;
    } catch (e) {
      debugPrint('Exception initializing speech recognition: $e');
      _isInitializingSpeech = false;
      listeningStateNotifier.value = VoiceListeningState.error;
      onError?.call(e.toString());
      return false;
    }
  }

  /// Start listening to user voice and stream recognized text.
  /// Prevents starting duplicate or conflicting listening sessions.
  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
    void Function(String error)? onError,
    void Function(String status)? onStatus,
  }) async {
    // If currently speaking, stop TTS so it doesn't feed into microphone
    if (isSpeaking) {
      await stopSpeaking();
    }

    if (_speechToText.isListening) {
      debugPrint('STT already listening; ignoring start request');
      return true;
    }

    if (!_isSpeechInitialized) {
      final initOk = await initializeSpeech(onStatus: onStatus, onError: onError);
      if (!initOk) {
        final hasPerm = await _speechToText.hasPermission;
        if (!hasPerm) {
          onError?.call('Microphone permission was denied.');
        } else {
          onError?.call('Speech recognition is not available on this device.');
        }
        return false;
      }
    }

    listeningStateNotifier.value = VoiceListeningState.listening;

    try {
      await _speechToText.listen(
        onResult: (SpeechRecognitionResult result) {
          debugPrint('STT Result: ${result.recognizedWords} (final: ${result.finalResult})');
          if (result.finalResult) {
            listeningStateNotifier.value = VoiceListeningState.processing;
          }
          onResult(result.recognizedWords, result.finalResult);
          if (result.finalResult) {
            listeningStateNotifier.value = VoiceListeningState.idle;
          }
        },
        onSoundLevelChange: (level) {
          // Normalize sound level between 0.0 and 1.0 if needed
          soundLevelNotifier.value = level;
        },
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.confirmation,
      );
      return true;
    } catch (e) {
      debugPrint('Error starting speech recognition: $e');
      listeningStateNotifier.value = VoiceListeningState.error;
      onError?.call(e.toString());
      return false;
    }
  }

  /// Stop listening and finalize results
  Future<void> stopListening() async {
    try {
      if (_speechToText.isListening) {
        await _speechToText.stop();
      }
    } catch (e) {
      debugPrint('Error stopping speech recognition: $e');
    } finally {
      listeningStateNotifier.value = VoiceListeningState.idle;
      soundLevelNotifier.value = 0.0;
    }
  }

  /// Cancel listening immediately
  Future<void> cancelListening() async {
    try {
      if (_speechToText.isListening) {
        await _speechToText.cancel();
      }
    } catch (e) {
      debugPrint('Error canceling speech recognition: $e');
    } finally {
      listeningStateNotifier.value = VoiceListeningState.idle;
      soundLevelNotifier.value = 0.0;
    }
  }

  /// Initialize Text-to-Speech engine
  Future<void> initializeTts() async {
    if (_isTtsInitialized) return;

    try {
      await _flutterTts.setLanguage('en-US');
      await _flutterTts.setSpeechRate(0.48); // Natural, clear conversational pace
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);

      _flutterTts.setStartHandler(() {
        debugPrint('TTS started playback');
      });

      _flutterTts.setCompletionHandler(() {
        debugPrint('TTS playback completed');
        activeSpeakingIdNotifier.value = null;
      });

      _flutterTts.setCancelHandler(() {
        debugPrint('TTS playback cancelled');
        activeSpeakingIdNotifier.value = null;
      });

      _flutterTts.setErrorHandler((dynamic msg) {
        debugPrint('TTS Error: $msg');
        activeSpeakingIdNotifier.value = null;
      });

      _isTtsInitialized = true;
    } catch (e) {
      debugPrint('Error initializing TTS: $e');
    }
  }

  /// Speak the given text aloud.
  /// If another message is already being spoken, stops it immediately first.
  /// Cleans markdown and formatting from the text so it sounds natural.
  Future<void> speak(
    String text, {
    String? messageId,
    void Function()? onStart,
    void Function()? onComplete,
    void Function(String error)? onError,
  }) async {
    final cleanText = cleanMarkdownForSpeech(text);
    if (cleanText.isEmpty) return;

    // If microphone is listening, stop listening so TTS audio is not recognized
    if (isListening) {
      await stopListening();
    }

    // Stop current speech before starting new speech to prevent overlapping
    if (isSpeaking) {
      await stopSpeaking();
    }

    await initializeTts();

    final speakingId = messageId ?? DateTime.now().millisecondsSinceEpoch.toString();
    activeSpeakingIdNotifier.value = speakingId;

    _flutterTts.setCompletionHandler(() {
      if (activeSpeakingIdNotifier.value == speakingId) {
        activeSpeakingIdNotifier.value = null;
      }
      onComplete?.call();
    });

    _flutterTts.setErrorHandler((dynamic msg) {
      if (activeSpeakingIdNotifier.value == speakingId) {
        activeSpeakingIdNotifier.value = null;
      }
      onError?.call(msg.toString());
    });

    try {
      onStart?.call();
      await _flutterTts.speak(cleanText);
    } catch (e) {
      debugPrint('Error in speak: $e');
      activeSpeakingIdNotifier.value = null;
      onError?.call(e.toString());
    }
  }

  /// Stop any active text-to-speech playback
  Future<void> stopSpeaking() async {
    try {
      await _flutterTts.stop();
    } catch (e) {
      debugPrint('Error stopping TTS: $e');
    } finally {
      activeSpeakingIdNotifier.value = null;
    }
  }

  /// Cleans raw Markdown, URLs, and code blocks for natural spoken output.
  static String cleanMarkdownForSpeech(String text) {
    if (text.isEmpty) return '';

    String cleaned = text;

    // 1. Remove fenced code blocks ```code```
    cleaned = cleaned.replaceAll(RegExp(r'```[\s\S]*?```'), ' ');

    // 2. Remove inline code `code` -> code
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'`([^`]+)`'),
      (match) => match.group(1) ?? '',
    );

    // 3. Convert markdown links [title](url) -> title
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^\)]+\)'),
      (match) => match.group(1) ?? '',
    );

    // 4. Remove raw URLs
    cleaned = cleaned.replaceAll(RegExp(r'https?:\/\/[^\s]+'), ' ');

    // 5. Remove markdown headers (# Title -> Title.)
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'^\s*#{1,6}\s*(.+)$', multiLine: true),
      (match) => '${match.group(1)?.trim()}. ',
    );

    // 6. Remove bold and italic formatting (**bold** -> bold, *italic* -> italic)
    cleaned = cleaned.replaceAll(RegExp(r'\*\*([^*]+)\*\*'), r'$1');
    cleaned = cleaned.replaceAll(RegExp(r'\*([^*]+)\*'), r'$1');
    cleaned = cleaned.replaceAll(RegExp(r'__([^_]+)__'), r'$1');
    cleaned = cleaned.replaceAll(RegExp(r'_([^_]+)_'), r'$1');

    // 7. Remove bullet points (- Item -> Item.)
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'^\s*[-*+]\s+(.+)$', multiLine: true),
      (match) => '${match.group(1)?.trim()}. ',
    );

    // 8. Remove numbered list prefixes (1. Item -> Item.)
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'^\s*\d+\.\s+(.+)$', multiLine: true),
      (match) => '${match.group(1)?.trim()}. ',
    );

    // 9. Remove blockquotes (> Quote -> Quote.)
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'^\s*>\s*(.+)$', multiLine: true),
      (match) => '${match.group(1)?.trim()}. ',
    );

    // 10. Remove horizontal dividers
    cleaned = cleaned.replaceAll(RegExp(r'^\s*[-*_]{3,}\s*$', multiLine: true), ' ');

    // 11. Remove HTML tags if any
    cleaned = cleaned.replaceAll(RegExp(r'<[^>]*>'), ' ');

    // 12. Normalize multiple spaces and extra line breaks
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();

    return cleaned;
  }

  /// Clean up and dispose resources
  void dispose() {
    stopListening();
    stopSpeaking();
    listeningStateNotifier.dispose();
    soundLevelNotifier.dispose();
    activeSpeakingIdNotifier.dispose();
    autoSpeakNotifier.dispose();
  }
}

