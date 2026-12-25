// Fitting a model to her with the person's own AI (docs/design/companion.md).
//
// The stage reports what the model is (its probe: parameters with the names
// the editor gave them, expressions, motions, what the rules already linked).
// When something only judgement can settle is left — which parameter turns
// the head, which expression is shy, where the head is — the person's model
// is asked once and answers with an adapter: data only, never code. Every
// part of the answer is checked against the probe before it's written to
// `character/adapter.json`, which the stage wears at once (stage.js
// `adapter`). Nothing of the model itself is sent: names and numbers only.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'character_adapt_contract.dart';

export 'character_adapt_contract.dart';

/// The person's model, as text deltas for one system + prompt ask. Whoever
/// wires a model in owns the transport; this file only checks the answer.
typedef CharacterAdaptModel = Stream<String> Function({
  required String system,
  required String prompt,
  required int maxTokens,
});

class CharacterAdaptError implements Exception {
  const CharacterAdaptError(this.reason);

  /// `unreadable`: the answer had no adapter in it; `empty`: nothing usable.
  final String reason;

  @override
  String toString() => 'CharacterAdaptError($reason)';
}

/// Asks the person's model ([ask]) and checks its answer. The ask's own
/// failure passes through; throws [CharacterAdaptError] for an answer that
/// can't be used.
Future<Map<String, Object?>> characterAdaptAsk({
  required CharacterAdaptModel ask,
  required CharacterProbe probe,
  String? note,
  Map<String, Object?>? current,
  CharacterAdaptEvidence evidence = const CharacterAdaptEvidence(),
}) async {
  final text = StringBuffer();
  await for (final delta in ask(
    system: characterAdaptSystem,
    prompt: characterAdaptRequest(probe, note: note, current: current, evidence: evidence),
    maxTokens: 3000,
  )) {
    text.write(delta);
  }
  final answer = characterAdaptJson(text.toString());
  if (answer == null) throw const CharacterAdaptError('unreadable');
  final (:adapter, dropped: _) = characterAdapterCheck(answer, probe, evidence: evidence);
  if (characterAdapterEmpty(adapter)) throw const CharacterAdaptError('empty');
  return adapter;
}

/// `character/adapter.json` of the pack at [pack].
File characterAdapterFile(Directory pack) => File('${pack.path}/character/adapter.json');

Future<Map<String, Object?>?> characterAdapterRead(Directory pack) async {
  try {
    final decoded = jsonDecode(await characterAdapterFile(pack).readAsString());
    return decoded is Map ? decoded.cast<String, Object?>() : null;
  } on Object {
    return null;
  }
}

/// Writes [adapter] for the model at [probe] (with its moc3's fingerprint,
/// so it can be matched to the same model later).
Future<void> characterAdapterWrite(Directory pack, CharacterProbe probe, Map<String, Object?> adapter) async {
  final file = characterAdapterFile(pack);
  final fingerprint = await characterMocFingerprint(pack, probe);
  final temp = File('${file.path}.part');
  await temp.writeAsString(jsonEncode({...adapter, 'moc': ?fingerprint}), flush: true);
  await temp.rename(file.path);
}

Future<void> characterAdapterRemove(Directory pack) async {
  final file = characterAdapterFile(pack);
  if (await file.exists()) await file.delete();
}

/// The moc3's sha256, or null when it can't be read.
Future<String?> characterMocFingerprint(Directory pack, CharacterProbe probe) async {
  if (probe.moc.isEmpty || probe.moc.split('/').contains('..')) return null;
  try {
    return (await sha256.bind(File('${pack.path}/character/${probe.moc}').openRead()).first).toString();
  } on Object {
    return null;
  }
}

/// Whether the person has said yes to a fitting once (an offer, or the menu):
/// until then nothing goes out on its own.
const _consentKey = 'companion_adapt_consented';

Future<bool> characterAdaptConsented() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(_consentKey) ?? false;
  } on Object {
    return false;
  }
}

Future<void> characterAdaptSetConsented(bool yes) async =>
    (await SharedPreferences.getInstance()).setBool(_consentKey, yes);

/// Whether models are fitted on their own when they arrive (on unless turned off).
const _autoKey = 'companion_adapt_auto';

Future<bool> characterAdaptAuto() async {
  try {
    return (await SharedPreferences.getInstance()).getBool(_autoKey) ?? true;
  } on Object {
    return true;
  }
}

Future<void> characterAdaptSetAuto(bool on) async => (await SharedPreferences.getInstance()).setBool(_autoKey, on);

/// An automatic try happens once per model, whatever came of it.
String _triedKey(String fingerprint) => 'companion_adapt_tried_$fingerprint';

Future<bool> characterAdaptTried(String fingerprint) async {
  try {
    return (await SharedPreferences.getInstance()).getBool(_triedKey(fingerprint)) ?? false;
  } on Object {
    return false;
  }
}

Future<void> characterAdaptMarkTried(String fingerprint) async {
  try {
    await (await SharedPreferences.getInstance()).setBool(_triedKey(fingerprint), true);
  } on Object {
    // Then it may try again next time.
  }
}
