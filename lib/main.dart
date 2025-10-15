// lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:http/http.dart' as http;

// ---------------- CONFIG ----------------
const bool DEMO_MODE = true; // set false to call real API
const String OPENAI_API_KEY = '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';
const String GOOGLE_SAFE_BROWSING_API_KEY = '';
const EventChannel _notifChannel = EventChannel('ai_firewall/notifications');
// ----------------------------------------

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VoiceScamDetectorApp());
}

class VoiceScamDetectorApp extends StatelessWidget {
  const VoiceScamDetectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI Firewall — Prototype',
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepOrange),
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _controller = TextEditingController();
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;
  bool _loading = false;
  Map<String, dynamic>? _lastResult;
  String _statusMessage = 'Paste/share a message, or wait for notifications (Android).';

  StreamSubscription? _notifStreamSub;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _initNotificationListener();
  }

  void _initNotificationListener() {
    if (Platform.isAndroid) {
      _notifStreamSub = _notifChannel.receiveBroadcastStream().listen((event) {
        try {
          final Map casted = event as Map;
          final String title = (casted['title'] ?? '').toString();
          final String text = (casted['text'] ?? '').toString();
          final String pkg = (casted['package'] ?? '').toString();
          final combined = ((title.isNotEmpty ? '$title\n' : '') + text).trim();
          if (combined.isNotEmpty) {
            final lower = (title + ' ' + text + ' ' + pkg).toLowerCase();
            final bool looksRelevant = lower.contains('otp') ||
                lower.contains('bank') ||
                lower.contains('account') ||
                lower.contains('upi') ||
                lower.contains('payment') ||
                lower.contains('transfer') ||
                lower.contains('urgent') ||
                lower.contains('blocked');

            if (looksRelevant) {
              _controller.text = combined;
              _debounceScan();
            }
          }
        } catch (_) {}
      });
    }
  }

  void _debounceScan() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 700), () {
      _scanText();
    });
  }

  Future<void> _scanText() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _loading = true;
      _lastResult = null;
      _statusMessage = 'Scanning...';
    });

    final urlRegex = RegExp(r'https?://[^\s]+', caseSensitive: false);
    final urls = urlRegex.allMatches(text).map((m) => m.group(0)).whereType<String>().toList();
    if (urls.isNotEmpty) {
      final safe = await checkUrlSafe(urls.first);
      if (!safe) {
        setState(() {
          _loading = false;
          _lastResult = {'scam': true, 'confidence': 1.0, 'reason': '🚨 Malicious link detected: ${urls.first}'};
          _statusMessage = _lastResult!['reason'];
        });
        return;
      }
    }

    Map<String, dynamic> result;
    if (DEMO_MODE) {
      await Future.delayed(const Duration(milliseconds: 400));
      result = _fakeClassifier(text);
    } else {
      try {
        result = await detectScam(text);
      } catch (e) {
        result = {'scam': false, 'confidence': 0.0, 'reason': 'API error: $e'};
      }
    }

    setState(() {
      _lastResult = result;
      _loading = false;
      _statusMessage = result['scam'] == true
          ? '🚨 Scam: ${result['reason'] ?? ''}'
          : '✅ Looks safe: ${result['reason'] ?? ''}';
    });
  }

  Map<String, dynamic> _fakeClassifier(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('otp') || lower.contains('transfer') || lower.contains('upi') || lower.contains('blocked')) {
      return {'scam': true, 'confidence': 0.95, 'reason': 'Requests OTP/transfer or threatens account block.'};
    }
    if (lower.contains('win') || lower.contains('prize') || lower.contains('congrat')) {
      return {'scam': true, 'confidence': 0.9, 'reason': 'Prize/lottery style language.'};
    }
    return {'scam': false, 'confidence': 0.1, 'reason': 'No scam-like signals detected.'};
  }

  // ---------------- Voice Recording ----------------
  Future<void> _startRecording() async {
    if (!await _recorder.hasPermission()) {
      setState(() => _statusMessage = 'Microphone permission denied.');
      return;
    }
    try {
      final path =
          '/storage/emulated/0/Download/temp_audio_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );
      setState(() {
        _isRecording = true;
        _statusMessage = 'Recording...';
      });
    } catch (e) {
      setState(() => _statusMessage = 'Recording failed: $e');
    }
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _recorder.stop();
      setState(() => _isRecording = false);
      if (path != null) {
        _controller.text = '[voice clip: $path]';
        _scanText();
      }
    } catch (e) {
      setState(() => _statusMessage = 'Stop failed: $e');
    }
  }

  // ---------------- UI ----------------
  @override
  Widget build(BuildContext context) {
    final bool isScam = (_lastResult?['scam'] == true);
    final double conf = ((_lastResult?['confidence'] ?? 0) is num)
        ? (_lastResult!['confidence'] as num).toDouble()
        : 0.0;
    final Color borderColor = isScam ? Colors.red : Colors.green;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Firewall — Prototype'),
        actions: [
          if (Platform.isAndroid)
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Notification Access Settings',
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('Enable Notification Access'),
                    content: const Text(
                        'To allow automatic scanning of notifications, enable Notification Access for this app in Android Settings → Apps → Special app access → Notification access.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('OK'))
                    ],
                  ),
                );
              },
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          TextField(
            controller: _controller,
            minLines: 2,
            maxLines: 6,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Message / notification text',
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            ElevatedButton.icon(
              onPressed: _loading ? null : _scanText,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.search),
              label: Text(_loading ? 'Scanning...' : 'Scan'),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: () {
                _controller.clear();
                setState(() {
                  _lastResult = null;
                  _statusMessage =
                      'Paste/share a message or wait for notifications.';
                });
              },
              icon: const Icon(Icons.clear),
              label: const Text('Clear'),
              style:
                  ElevatedButton.styleFrom(backgroundColor: Colors.grey[800]),
            ),
            const Spacer(),
            ElevatedButton.icon(
              onPressed: _isRecording ? _stopRecording : _startRecording,
              icon: Icon(_isRecording ? Icons.stop : Icons.mic),
              label: Text(_isRecording ? 'Stop (voice)' : 'Record (voice)'),
              style: ElevatedButton.styleFrom(
                  backgroundColor:
                      _isRecording ? Colors.red : Colors.green),
            ),
          ]),
          const SizedBox(height: 16),
          if (_lastResult != null)
            Card(
              shape: RoundedRectangleBorder(
                  side: BorderSide(color: borderColor, width: 2),
                  borderRadius: BorderRadius.circular(12)),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child:
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(isScam ? '⚠️ Scam detected' : '✅ Looks Safe',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: borderColor)),
                        Text('Conf: ${(conf * 100).toStringAsFixed(0)}%',
                            style: TextStyle(color: borderColor)),
                      ]),
                  const SizedBox(height: 8),
                  Text(_lastResult?['reason']?.toString() ?? '',
                      style: const TextStyle(fontSize: 14)),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          Text(_statusMessage, textAlign: TextAlign.center),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    _notifStreamSub?.cancel();
    _debounceTimer?.cancel();
    super.dispose();
  }

  // ---------------- API Helpers ----------------
  Future<Map<String, dynamic>> detectScam(String message) async {
    final uri = Uri.parse('https://api.openai.com/v1/chat/completions');
    final body = {
      'model': 'gpt-4o-mini',
      'messages': [
        {
          'role': 'system',
          'content':
              'You are a scam detection assistant. Reply ONLY with a JSON object: {"scam": true/false, "confidence": 0-1, "reason": "short reason"}.'
        },
        {'role': 'user', 'content': message}
      ],
      'temperature': 0,
      'max_tokens': 150
    };

    final resp = await http.post(uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $OPENAI_API_KEY'
        },
        body: jsonEncode(body));

    if (resp.statusCode != 200) {
      throw Exception('OpenAI API ${resp.statusCode}: ${resp.body}');
    }

    final json = jsonDecode(resp.body);
    final content = json['choices']?[0]?['message']?['content'] ?? '{}';
    try {
      return jsonDecode(content);
    } catch (_) {
      return {'scam': false, 'confidence': 0.0, 'reason': 'Invalid API reply'};
    }
  }

  Future<bool> checkUrlSafe(String url) async {
    if (GOOGLE_SAFE_BROWSING_API_KEY.isEmpty) return true;
    final uri = Uri.parse(
        'https://safebrowsing.googleapis.com/v4/threatMatches:find?key=$GOOGLE_SAFE_BROWSING_API_KEY');
    final body = {
      'client': {'clientId': 'ai-firewall', 'clientVersion': '1.0'},
      'threatInfo': {
        'threatTypes': ['MALWARE', 'SOCIAL_ENGINEERING', 'UNWANTED_SOFTWARE'],
        'platformTypes': ['ANY_PLATFORM'],
        'threatEntryTypes': ['URL'],
        'threatEntries': [
          {'url': url}
        ]
      }
    };

    final resp = await http.post(uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body));

    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      return data.isEmpty;
    }
    return true;
  }
}
