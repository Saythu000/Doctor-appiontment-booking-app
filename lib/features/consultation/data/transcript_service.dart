import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A single transcribed speech segment from the LiveKit transcriber agent (guide §6.2).
class TranscriptLine {
  final String text;
  final String participantName;
  final DateTime timestamp;

  const TranscriptLine({
    required this.text,
    required this.participantName,
    required this.timestamp,
  });

  factory TranscriptLine.fromJson(Map<String, dynamic> json) {
    DateTime ts;
    try {
      ts = DateTime.parse(json['timestamp']?.toString() ?? '').toLocal();
    } catch (_) {
      ts = DateTime.now();
    }

    final rawName = json['participantName']?.toString().trim();
    final name = (rawName != null && rawName.isNotEmpty) ? rawName : 'Unknown';

    return TranscriptLine(
      text: json['text']?.toString().trim() ?? '',
      participantName: name,
      timestamp: ts,
    );
  }

  /// Formatted time in user's local timezone: "[HH:mm]"
  String get formattedTime {
    final hour = timestamp.hour.toString().padLeft(2, '0');
    final minute = timestamp.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  /// Complete formatted display line: "[HH:mm] Name — text" (guide §6.2)
  String get displayText => '[$formattedTime] $participantName — $text';

  @override
  String toString() => displayText;
}

/// Service that connects to GET {livekitAgentUrl}/transcript-stream?roomId={roomId}
/// and parses Server-Sent Events (SSE).
class TranscriptService {
  HttpClient? _client;
  StreamSubscription<String>? _subscription;
  final _controller = StreamController<TranscriptLine>.broadcast();
  bool _isDisposed = false;

  Stream<TranscriptLine> get stream => _controller.stream;

  /// Parse an SSE line starting with "data:"
  /// Returns a [TranscriptLine] if valid and text is not empty, otherwise null.
  static TranscriptLine? parseDataLine(String rawLine) {
    var line = rawLine.trim();
    if (!line.startsWith('data:')) return null;

    line = line.substring(5).trim();
    if (line.isEmpty) return null;

    try {
      final decoded = jsonDecode(line);
      if (decoded is Map<String, dynamic>) {
        final text = decoded['text']?.toString().trim() ?? '';
        if (text.isEmpty) return null; // guide §6.2: ignore messages without text
        return TranscriptLine.fromJson(decoded);
      }
    } catch (_) {
      // Ignore invalid JSON chunks
    }
    return null;
  }

  /// Connect to the SSE endpoint using an unbuffered HTTP streaming client.
  Future<void> connect({
    required String agentUrl,
    required String roomId,
    HttpClient? customClient,
  }) async {
    await disconnect();
    if (_isDisposed) return;

    try {
      final cleanBaseUrl = agentUrl.endsWith('/')
          ? agentUrl.substring(0, agentUrl.length - 1)
          : agentUrl;
      final uri = Uri.parse('$cleanBaseUrl/transcript-stream?roomId=$roomId');

      _client = customClient ?? HttpClient();
      _client!.connectionTimeout = const Duration(seconds: 10);

      final request = await _client!.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');

      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException(
          'Transcript stream failed with status ${response.statusCode}',
          uri: uri,
        );
      }

      _subscription = response
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          final parsed = parseDataLine(line);
          if (parsed != null && !_controller.isClosed) {
            _controller.add(parsed);
          }
        },
        onError: (e) {
          if (!_controller.isClosed) {
            _controller.addError(e);
          }
        },
        onDone: () {},
        cancelOnError: false,
      );
    } catch (e) {
      if (!_controller.isClosed) {
        _controller.addError(e);
      }
      rethrow;
    }
  }

  /// Disconnect the active SSE stream
  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;
    try {
      _client?.close(force: true);
    } catch (_) {}
    _client = null;
  }

  /// Dispose the service and all controllers
  Future<void> dispose() async {
    _isDisposed = true;
    await disconnect();
    await _controller.close();
  }
}
