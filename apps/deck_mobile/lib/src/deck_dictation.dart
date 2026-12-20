import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:deck_remote_core/deck_remote_core.dart';
import 'package:record/record.dart';

typedef DeckRpc = Future<JsonMap> Function(String method, [JsonMap params]);

/// Whisper language codes offered for dictation. An empty code means auto-detect.
const whisperLanguages = <(String, String)>[
  ('ru', 'Russian'),
  ('en', 'English'),
  ('uk', 'Ukrainian'),
  ('es', 'Spanish'),
  ('de', 'German'),
  ('pl', 'Polish'),
  ('cs', 'Czech'),
  ('fr', 'French'),
  ('it', 'Italian'),
  ('pt', 'Portuguese'),
  ('tr', 'Turkish'),
  ('zh', 'Chinese'),
  ('ja', 'Japanese'),
  ('ko', 'Korean'),
];

/// Maps a stored dictation locale (older builds stored `ru-RU`) to a Whisper code.
String whisperLanguageFor(String? localeId) {
  final clean = localeId?.trim() ?? '';
  if (clean.isEmpty) return '';
  return clean.split(RegExp('[-_]')).first.toLowerCase();
}

/// Collects recognition events from Helmdeck into the text spoken so far.
class DictationTranscript {
  final Map<int, String> finals = {};
  final Map<int, String> interims = {};
  String status = 'starting';
  final List<String> errors = [];

  void apply(JsonMap response) {
    final nextStatus = response['status'];
    if (nextStatus is String && nextStatus.isNotEmpty) status = nextStatus;
    final events = response['events'];
    if (events is! List) return;
    for (final raw in events.whereType<Map>()) {
      final event = raw.cast<String, Object?>();
      final id = (event['id'] as num?)?.toInt() ?? 0;
      final text = (event['text'] as String? ?? '').trim();
      switch (event['type']) {
        case 'final':
          finals[id] = text;
          interims.remove(id);
        case 'interim':
          if (!finals.containsKey(id)) interims[id] = text;
        case 'error':
          errors.add(event['message'] as String? ?? 'Recognition failed');
      }
    }
  }

  String get text {
    final ids = {...finals.keys, ...interims.keys}.toList()..sort();
    return ids
        .map((id) => finals[id] ?? interims[id] ?? '')
        .where((part) => part.isNotEmpty)
        .join(' ');
  }
}

typedef DictationUpdate = void Function(String text, String status);

abstract class DictationEngine {
  Future<void> start({
    required String language,
    required DictationUpdate onUpdate,
    required void Function(String message) onError,
  });

  /// Stops recording, waits for the last phrases and returns the full text.
  Future<String> stop();

  Future<void> cancel();
}

/// Streams 16 kHz mono PCM to the local Whisper service through Helmdeck.
class DeckWhisperDictation implements DictationEngine {
  DeckWhisperDictation(this.rpc, {AudioRecorder Function()? recorderFactory})
    : _recorderFactory = recorderFactory ?? AudioRecorder.new;

  static const pushInterval = Duration(milliseconds: 250);

  final DeckRpc rpc;
  final AudioRecorder Function() _recorderFactory;
  // Created on first use so that building the composer touches no platform plugin.
  AudioRecorder? _recorderInstance;
  AudioRecorder get _recorder => _recorderInstance ??= _recorderFactory();
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _audio;
  Completer<void>? _audioDone;
  Timer? _timer;
  Future<void>? _inFlight;
  String? _streamId;
  DictationTranscript _transcript = DictationTranscript();
  DictationUpdate? _onUpdate;
  void Function(String message)? _onError;
  int _reportedErrors = 0;

  @override
  Future<void> start({
    required String language,
    required DictationUpdate onUpdate,
    required void Function(String message) onError,
  }) async {
    if (!await _recorder.hasPermission()) {
      throw StateError('Allow Microphone access in Settings');
    }
    _transcript = DictationTranscript();
    _reportedErrors = 0;
    _onUpdate = onUpdate;
    _onError = onError;
    _buffer.clear();
    final started = await rpc('stt.stream.start', {'lang': language});
    _streamId = started['streamId'] as String?;
    if (_streamId == null) {
      throw StateError('Helmdeck did not open a dictation stream');
    }
    _apply(started);
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );
    final done = Completer<void>();
    _audioDone = done;
    _audio = stream.listen(
      _buffer.add,
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object error) => _onError?.call(error.toString()),
    );
    _timer = Timer.periodic(pushInterval, (_) => _push());
  }

  @override
  Future<String> stop() async {
    _timer?.cancel();
    _timer = null;
    await _stopRecorder();
    await _inFlight;
    await _push();
    await _inFlight;
    final streamId = _streamId;
    _streamId = null;
    if (streamId != null) {
      _apply(await rpc('stt.stream.stop', {'streamId': streamId}));
    }
    return _transcript.text;
  }

  @override
  Future<void> cancel() async {
    _timer?.cancel();
    _timer = null;
    await _stopRecorder();
    final recorder = _recorderInstance;
    _recorderInstance = null;
    if (recorder != null) {
      unawaited(recorder.dispose().catchError((Object _) {}));
    }
    final streamId = _streamId;
    _streamId = null;
    _buffer.clear();
    if (streamId != null) {
      unawaited(
        rpc('stt.stream.stop', {
          'streamId': streamId,
        }).catchError((Object _) => <String, Object?>{}),
      );
    }
  }

  Future<void> _stopRecorder() async {
    final recorder = _recorderInstance;
    try {
      if (recorder != null && await recorder.isRecording()) {
        await recorder.stop();
      }
    } catch (_) {
      // The recorder may already be stopped by the system.
    }
    final done = _audioDone;
    if (done != null) {
      await done.future.timeout(
        const Duration(milliseconds: 600),
        onTimeout: () {},
      );
    }
    await _audio?.cancel();
    _audio = null;
    _audioDone = null;
  }

  Future<void> _push() {
    final pending = _inFlight;
    if (pending != null) return pending;
    final streamId = _streamId;
    if (streamId == null || _buffer.isEmpty) return Future.value();
    final bytes = _buffer.takeBytes();
    final future =
        rpc('stt.stream.push', {
          'streamId': streamId,
          'pcm': base64Encode(bytes),
        }).then(_apply).catchError((Object error) {
          _onError?.call(error.toString());
        });
    _inFlight = future.whenComplete(() => _inFlight = null);
    return _inFlight!;
  }

  void _apply(JsonMap response) {
    _transcript.apply(response);
    while (_reportedErrors < _transcript.errors.length) {
      _onError?.call(_transcript.errors[_reportedErrors]);
      _reportedErrors += 1;
    }
    _onUpdate?.call(_transcript.text, _transcript.status);
  }
}
