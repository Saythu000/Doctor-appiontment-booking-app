import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:phia_flutter/core/theme/app_tokens.dart';
import 'package:phia_flutter/features/booking/presentation/booking_viewmodel.dart';
import 'package:phia_flutter/features/consultation/data/transcript_service.dart';
import 'package:provider/provider.dart';

/// Live transcript sliding panel that renders SSE lines as "[HH:mm] Name — text"
/// and auto-scrolls to the newest item (guide §6).
class TranscriptPanel extends StatefulWidget {
  final String roomId;
  final String agentUrl;
  final VoidCallback onClose;
  final TranscriptService? customService;

  const TranscriptPanel({
    super.key,
    required this.roomId,
    required this.agentUrl,
    required this.onClose,
    this.customService,
  });

  @override
  State<TranscriptPanel> createState() => _TranscriptPanelState();
}

class _TranscriptPanelState extends State<TranscriptPanel> {
  late final TranscriptService _service;
  StreamSubscription<TranscriptLine>? _subscription;
  final List<TranscriptLine> _lines = [];
  final ScrollController _scrollController = ScrollController();

  bool _isConnecting = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _service = widget.customService ?? TranscriptService();
    _subscribeAndConnect();
  }

  Future<void> _subscribeAndConnect() async {
    setState(() {
      _isConnecting = true;
      _errorMessage = null;
    });

    try {
      // 1. Tell backend agent to attach to the room via POST /api/livekit-start-transcriber (guide §6.1)
      final vm = context.read<BookingViewModel>();
      await vm.startTranscriber(widget.roomId);

      if (!mounted) return;

      // 2. Listen to SSE events from agent stream
      _subscription?.cancel();
      _subscription = _service.stream.listen(
        (line) {
          if (!mounted) return;
          setState(() {
            _lines.add(line);
          });
          _scrollToBottom();
        },
        onError: (_) {
          if (!mounted) return;
          setState(() {
            _errorMessage = 'Transcript stream disconnected';
            _isConnecting = false;
          });
        },
      );

      // 3. Connect SSE HTTP stream
      await _service.connect(
        agentUrl: widget.agentUrl,
        roomId: widget.roomId,
      );

      if (mounted) {
        setState(() {
          _isConnecting = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Transcript stream disconnected';
        _isConnecting = false;
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    if (widget.customService == null) {
      _service.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 320, minHeight: 200),
      decoration: BoxDecoration(
        color: const Color(0xF00F172A), // Dark slate consultation backdrop
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.15),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header Drag Handle & Title
          _buildHeader(),
          const Divider(color: Colors.white12, height: 1),
          // Content
          Expanded(
            child: _buildBody(),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          // Subtitles icon + Title
          const Icon(Icons.subtitles_rounded, color: Color(0xFF14B8A6), size: 20),
          const SizedBox(width: 8),
          Text(
            'Live Transcript',
            style: GoogleFonts.inter(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          // Connecting / Live indicator
          if (_isConnecting) ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF14B8A6),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Connecting...',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12,
              ),
            ),
          ] else if (_errorMessage != null) ...[
            const Icon(Icons.error_outline_rounded, color: Color(0xFFE5484D), size: 16),
            const SizedBox(width: 6),
            const Text(
              'Disconnected',
              style: TextStyle(color: Color(0xFFE5484D), fontSize: 12),
            ),
          ] else ...[
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: Color(0xFF10B981),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            const Text(
              'Live',
              style: TextStyle(
                color: Color(0xFF10B981),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(width: 12),
          // Close button
          IconButton(
            icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Close transcript',
            onPressed: widget.onClose,
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isConnecting && _lines.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Color(0xFF14B8A6),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Starting transcript stream...',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 13,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null && _lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, color: Color(0xFFE5484D), size: 36),
              const SizedBox(height: 10),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _subscribeAndConnect,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF14B8A6),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_lines.isEmpty) {
      // Guide §6.2: "show 'Waiting for speech…' while empty"
      return Center(
        child: Text(
          'Waiting for speech…',
          style: GoogleFonts.inter(
            color: Colors.white.withValues(alpha: 0.5),
            fontSize: 14,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }

    return Stack(
      children: [
        ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          itemCount: _lines.length,
          itemBuilder: (context, index) {
            final line = _lines[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SelectableText.rich(
                TextSpan(
                  children: [
                    // [HH:mm] in muted secondary color
                    TextSpan(
                      text: '[${line.formattedTime}] ',
                      style: GoogleFonts.inter(
                        color: Colors.white.withValues(alpha: 0.5),
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    // Speaker name
                    TextSpan(
                      text: '${line.participantName} — ',
                      style: GoogleFonts.inter(
                        color: const Color(0xFF14B8A6),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    // Speech text
                    TextSpan(
                      text: line.text,
                      style: GoogleFonts.inter(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        // If disconnected with cached lines, show small retry pill at bottom
        if (_errorMessage != null)
          Positioned(
            bottom: 8,
            left: 16,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFE5484D).withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 16),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Stream disconnected',
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                  InkWell(
                    onTap: _subscribeAndConnect,
                    child: const Text(
                      'Retry',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
