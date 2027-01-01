// Explicit app services not exercised by these host speech tests.
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

final accountProvider = Provider<dynamic>((_) => throw UnimplementedError('account boundary'));
final activeConnectionProvider = Provider<dynamic>((_) => throw UnimplementedError('connection boundary'));
final settingsProvider = Provider<dynamic>((_) => throw UnimplementedError('settings boundary'));

class DiagnosticsChannel {
  const DiagnosticsChannel();
  final MethodChannel channel = const MethodChannel('dsh/diagnostics');
  Future<void> recordVoiceStage(String stage, {String? backend}) async {}
}

enum VoiceSource { deepseek, system, preset, openai, custom }
class VoiceSettings {
  const VoiceSettings({this.source = VoiceSource.deepseek, this.deepseekVoice = 'stella'});
  final VoiceSource source;
  final String deepseekVoice;
}
enum SpeakerEventType { start, done, stopped, error, range, fallback }
class SpeakerEvent {
  const SpeakerEvent(this.type, this.id, {this.loudness});
  final SpeakerEventType type;
  final String id;
  final List<double>? loudness;
}
class VoiceSpeaker {
  set settings(VoiceSettings next) {}
  String? lastError;
  Stream<SpeakerEvent> get events => const Stream.empty();
  Stream<void> get stops => const Stream.empty();
  Future<bool> ready(VoiceSettings next) async => false;
  Future<bool> warmPhone() async => false;
  Future<String?> preview(VoiceSettings next, String text) async => throw UnimplementedError();
  void speak(String id, String text, {bool flush = false}) => throw UnimplementedError('not a companion playback test');
  void stop() {}
  void dispose() {}
}
