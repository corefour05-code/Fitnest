import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/network/api_client.dart';
import '../../core/network/api_exception.dart';
import '../../core/providers.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/widgets.dart';

final assistantStatusProvider = FutureProvider.autoDispose<Json>(
    (ref) => ref.watch(apiProvider).get<Json>('/assistant/status'));

class ChatTurn {
  ChatTurn(this.role, this.text,
      {this.audioPath, this.error = false, this.heard = false});
  final String role; // user | assistant
  final String text;
  final String? audioPath;
  final bool error;
  final bool heard; // user turn that came from speech-to-text
}

/// Owner-only AI assistant: ask about your gym by typing or speaking, in your own language.
/// Answers are computed on the server from this gym's data only.
class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _recorder = AudioRecorder();
  final _player = AudioPlayer();
  final _turns = <ChatTurn>[];
  final _tempAudioPaths = <String>[];
  bool _busy = false;
  bool _recording = false;
  bool _speakReplies = true;
  bool _voice = false; // plan includes voice (Premium)
  DateTime? _recordStart;

  static const _suggestions = [
    'இன்னைக்கு எத்தனை பேர் வந்தாங்க?',
    "Today's collection?",
    'Who has pending payments?',
    'इस हफ्ते किसकी मेंबरशिप खत्म हो रही है?',
    "Which members haven't come in 10 days?",
    'Staff attendance today',
  ];

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _recorder.dispose();
    _player.dispose();
    for (final p in _tempAudioPaths) {
      try {
        File(p).deleteSync();
      } catch (_) {}
    }
    super.dispose();
  }

  List<Json> get _history => _turns
      .where((t) => !t.error)
      .map((t) => {'role': t.role, 'content': t.text})
      .toList()
      .reversed
      .take(8)
      .toList()
      .reversed
      .toList();

  void _scrollDown() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut);
        }
      });

  Future<String?> _saveAudio(Json res) async {
    final b64 = res['audio_base64'] as String?;
    if (b64 == null) return null;
    final dir = await getTemporaryDirectory();
    final f = File(
        '${dir.path}/fn_reply_${DateTime.now().millisecondsSinceEpoch}.mp3');
    await f.writeAsBytes(base64Decode(b64));
    _tempAudioPaths.add(f.path);
    return f.path;
  }

  Future<void> _play(String path) async {
    await _player.stop();
    await _player.play(DeviceFileSource(path));
  }

  void _fail(Object e) {
    final msg = e is ApiException
        ? e.message
        : 'Something went wrong. Please try again.';
    setState(() => _turns.add(ChatTurn('assistant', msg, error: true)));
  }

  Future<void> _send(String text) async {
    text = text.trim();
    if (text.isEmpty || _busy) return;
    final history = _history;
    setState(() {
      _turns.add(ChatTurn('user', text));
      _busy = true;
      _input.clear();
    });
    _scrollDown();
    try {
      final res = await ref.read(apiProvider).postSlow<Json>('/assistant/chat',
          body: {
            'message': text,
            'history': history,
            'speak': _voice && _speakReplies
          });
      final audio = await _saveAudio(res);
      setState(() => _turns.add(
          ChatTurn('assistant', res['reply'] as String, audioPath: audio)));
      if (audio != null) await _play(audio);
    } catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      _scrollDown();
    }
  }

  Future<void> _toggleRecording() async {
    if (_busy) return;
    if (_recording) return _stopAndSend();
    if (!await _recorder.hasPermission()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Allow microphone access in Settings to ask by voice.')));
      }
      return;
    }
    await _player.stop();
    final dir = await getTemporaryDirectory();
    await _recorder.start(
      const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 48000),
      path: '${dir.path}/fn_question.m4a',
    );
    setState(() {
      _recording = true;
      _recordStart = DateTime.now();
    });
    // Sarvam's real-time limit is 30 s; stop automatically just before it.
    Future.delayed(const Duration(seconds: 28), () {
      if (mounted &&
          _recording &&
          DateTime.now().difference(_recordStart!).inSeconds >= 27)
        _stopAndSend();
    });
  }

  Future<void> _stopAndSend() async {
    final path = await _recorder.stop();
    final history = _history;
    setState(() => _recording = false);
    if (path == null) return;
    if (DateTime.now().difference(_recordStart!).inMilliseconds < 700) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Tap the mic, speak your question, then tap again.')));
      return;
    }
    setState(() => _busy = true);
    _scrollDown();
    try {
      final form = FormData.fromMap({
        'audio': await MultipartFile.fromFile(path,
            filename: 'question.m4a',
            contentType: DioMediaType('audio', 'mp4')),
        'history': jsonEncode(history),
      });
      final res = await ref.read(apiProvider).postForm<Json>(
          '/assistant/voice', form,
          receiveTimeout: const Duration(seconds: 120));
      final audio = await _saveAudio(res);
      setState(() {
        _turns.add(ChatTurn('user', res['transcript'] as String, heard: true));
        _turns.add(
            ChatTurn('assistant', res['reply'] as String, audioPath: audio));
      });
      if (audio != null) await _play(audio);
    } catch (e) {
      _fail(e);
    } finally {
      if (mounted) setState(() => _busy = false);
      _scrollDown();
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(assistantStatusProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gym assistant'),
        actions: [
          if (status.valueOrNull?['voice'] == true)
            IconButton(
              tooltip:
                  _speakReplies ? 'Spoken replies on' : 'Spoken replies off',
              icon: Icon(_speakReplies ? Icons.volume_up : Icons.volume_off),
              onPressed: () {
                setState(() => _speakReplies = !_speakReplies);
                if (!_speakReplies) _player.stop();
              },
            ),
        ],
      ),
      body: AsyncView<Json>(
        value: status,
        onRetry: () => ref.invalidate(assistantStatusProvider),
        builder: (s) {
          _voice = s['voice'] == true;
          if (s['in_plan'] == false) {
            return const LockedFeature(
              title: 'AI assistant',
              planNeeded: 'Standard',
              description:
                  'Ask about collections, attendance, dues and staff in your own language. '
                  'Chat is on Standard; voice is on Premium.',
            );
          }
          if (s['enabled'] != true) {
            return const EmptyState(
              icon: Icons.smart_toy_outlined,
              title: 'Assistant not set up yet',
              body:
                  'The AI service has not been connected on the server. Ask your administrator to add the '
                  'Sarvam AI key.',
            );
          }
          return Column(children: [
            Expanded(child: _turns.isEmpty ? _intro(context, s) : _list()),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            _composer(context),
          ]);
        },
      ),
    );
  }

  Widget _intro(BuildContext context, Json s) {
    final t = Theme.of(context).textTheme;
    final usage = s['usage'] as Json?;
    return ListView(padding: const EdgeInsets.all(FnSpace.lg), children: [
      const SizedBox(height: FnSpace.lg),
      const Icon(Icons.graphic_eq, size: 48, color: FnColors.lime600),
      const SizedBox(height: FnSpace.md),
      Text('Ask about your gym',
          style: t.titleLarge, textAlign: TextAlign.center),
      const SizedBox(height: FnSpace.xs),
      Text(
          _voice
              ? 'Type or tap the mic and speak in Tamil, Hindi, English or your own language. '
                  'Answers come from your gym\'s live data.'
              : 'Type in Tamil, Hindi, English or your own language. Answers come from your gym\'s live data. '
                  'Voice questions are on the Premium plan.',
          style: t.bodySmall,
          textAlign: TextAlign.center),
      if (usage != null && usage['limit'] != null) ...[
        const SizedBox(height: FnSpace.md),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
                color: FnColors.lime50,
                borderRadius: BorderRadius.circular(12)),
            child: Text(
                '${usage['used']} of ${usage['limit']} questions used this month',
                style: t.bodySmall?.copyWith(
                    color: FnColors.ink, fontWeight: FontWeight.w600)),
          ),
        ),
      ],
      const SizedBox(height: FnSpace.xl),
      Wrap(
          spacing: FnSpace.sm,
          runSpacing: FnSpace.sm,
          alignment: WrapAlignment.center,
          children: [
            for (final q in _suggestions)
              ActionChip(label: Text(q), onPressed: () => _send(q)),
          ]),
      const SizedBox(height: FnSpace.xl),
      Text(
          'Pilot feature: answers can be wrong. Check important figures in Reports.',
          style: t.bodySmall?.copyWith(color: FnColors.muted),
          textAlign: TextAlign.center),
    ]);
  }

  Widget _list() => ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(FnSpace.lg),
        itemCount: _turns.length,
        itemBuilder: (context, i) => _bubble(context, _turns[i]),
      );

  Widget _bubble(BuildContext context, ChatTurn turn) {
    final mine = turn.role == 'user';
    final bg = turn.error
        ? FnColors.danger.withValues(alpha: .08)
        : (mine ? FnColors.ink : FnColors.white);
    final fg = mine && !turn.error ? FnColors.white : FnColors.ink;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .8),
        margin: const EdgeInsets.only(bottom: FnSpace.sm),
        padding: const EdgeInsets.symmetric(
            horizontal: FnSpace.md, vertical: FnSpace.sm + 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(FnRadius.lg),
          border: mine
              ? null
              : Border.all(color: turn.error ? FnColors.danger : FnColors.line),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (turn.heard)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.mic, size: 12, color: fg.withValues(alpha: .6)),
                    const SizedBox(width: 4),
                    Text('You said',
                        style: TextStyle(
                            fontSize: 11, color: fg.withValues(alpha: .6))),
                  ]),
                ),
              SelectableText(turn.text,
                  style: TextStyle(
                      color: turn.error ? FnColors.danger : fg, height: 1.35)),
              if (turn.audioPath != null)
                InkWell(
                  onTap: () => _play(turn.audioPath!),
                  child: const Padding(
                    padding: EdgeInsets.only(top: FnSpace.xs),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.play_circle_outline,
                          size: 18, color: FnColors.muted),
                      SizedBox(width: 4),
                      Text('Play again',
                          style:
                              TextStyle(fontSize: 12, color: FnColors.muted)),
                    ]),
                  ),
                ),
            ]),
      ),
    );
  }

  Widget _composer(BuildContext context) => SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(
              FnSpace.md, FnSpace.sm, FnSpace.sm, FnSpace.sm),
          decoration: const BoxDecoration(
              color: FnColors.white,
              border: Border(top: BorderSide(color: FnColors.line))),
          child: Row(children: [
            Expanded(
              child: _recording
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Row(children: [
                        Icon(Icons.fiber_manual_record,
                            color: FnColors.danger, size: 14),
                        SizedBox(width: 8),
                        Text('Listening… tap the mic when done'),
                      ]),
                    )
                  : TextField(
                      controller: _input,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 1000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                      decoration: const InputDecoration(
                          hintText: 'Ask anything about your gym…',
                          counterText: '',
                          border: InputBorder.none),
                    ),
            ),
            IconButton(
              tooltip: 'Send',
              icon: const Icon(Icons.send),
              onPressed: _busy || _recording ? null : () => _send(_input.text),
            ),
            if (_voice) const SizedBox(width: FnSpace.xs),
            if (_voice)
              GestureDetector(
                onTap: _toggleRecording,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _recording
                        ? FnColors.danger
                        : (_busy ? FnColors.line : FnColors.lime),
                  ),
                  child: Icon(_recording ? Icons.stop : Icons.mic,
                      color: _recording ? FnColors.white : FnColors.ink),
                ),
              ),
          ]),
        ),
      );
}
