// 添加服务 › 自定义 API: the person's own address, key and model on a
// protocol the host catalogue already serves. The row written is the same
// `value.services[]` shape a preset makes (provider `custom`); the key goes
// to the credential store, never into the row.

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/media_catalog.dart';
import '../../../state/media_generation.dart' show GenerateKind;
import '../../../state/media_settings.dart';
import '../../engine_settings/field_sheets.dart';
import 'media_url_sheet.dart' show mediaUrlIssueText;

/// A protocol's name in the picker; unknown profiles keep their id.
String mediaProfileTitle(L10n l10n, String profile) => switch (profile) {
  'openai-compatible' => l10n.mediaProfileOpenaiCompatible,
  'openai-gpt-image' => l10n.mediaProfileOpenaiGptImage,
  'ark-image' => l10n.mediaProfileArkImage,
  'ark-video' => l10n.mediaProfileArkVideo,
  'ali-wan-image' => l10n.mediaProfileAliWanImage,
  'ali-video' => l10n.mediaProfileAliVideo,
  'silicon-image' => l10n.mediaProfileSiliconImage,
  'silicon-video' => l10n.mediaProfileSiliconVideo,
  _ => profile,
};

class MediaCustomSheet extends StatefulWidget {
  const MediaCustomSheet({
    super.key,
    required this.catalog,
    required this.catalogMeta,
    required this.existing,
    required this.onSave,
  });

  final MediaCatalog catalog;

  /// The catalogue meta, for the request preview's native paths.
  final Object? catalogMeta;
  final List<MediaServiceConfig> existing;

  /// Writes the service row, then the key when one was typed.
  final Future<bool> Function(MediaServiceConfig service, String key) onSave;

  @override
  State<MediaCustomSheet> createState() => _MediaCustomSheetState();
}

class _MediaCustomSheetState extends State<MediaCustomSheet> {
  final _name = TextEditingController();
  final _url = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  GenerateKind _kind = GenerateKind.image;
  String? _profile;
  String _responseFormat = '';
  bool _busy = false;
  String? _error;

  List<String> get _profiles => mediaCustomProfiles(widget.catalog, _kind);

  String? get _selectedProfile {
    final profiles = _profiles;
    if (profiles.isEmpty) return null;
    return profiles.contains(_profile) ? _profile : profiles.first;
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  bool get _valid {
    final profile = _selectedProfile;
    return profile != null &&
        _name.text.trim().isNotEmpty &&
        mediaBaseUrlIssue(_url.text, profile, allowHttp: true) == null &&
        mediaCustomModelValid(_model.text);
  }

  Future<void> _save() async {
    if (_busy || !_valid) return;
    final service = mediaServiceFromCustom(
      label: _name.text,
      baseUrl: _url.text,
      profile: _selectedProfile!,
      model: _model.text,
      responseFormat: _responseFormat,
      existing: widget.existing,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    try {
      saved = await widget.onSave(service, _key.text.trim());
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(service);
    } else {
      setState(() {
        _busy = false;
        _error = context.l10n.commonSaveFailed;
      });
    }
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    String? hint,
    String? error,
    bool obscure = false,
    TextInputType? keyboardType,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: obscure,
      autocorrect: false,
      enableSuggestions: !obscure,
      keyboardType: keyboardType,
      onChanged: (_) => setState(() => _error = null),
      decoration: InputDecoration(labelText: label, hintText: hint, errorText: error, errorMaxLines: 3),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final profile = _selectedProfile;
    final kinds = [
      for (final kind in GenerateKind.values)
        if (mediaCustomProfiles(widget.catalog, kind).isNotEmpty) kind,
    ];
    final preview = profile == null
        ? null
        : mediaRequestPreview(_url.text, profile, widget.catalogMeta, allowHttp: true);
    return FieldSheetFrame(
      title: l10n.mediaSettingsCustomApi,
      actions: SheetActions(
        primary: FilledButton(onPressed: _busy || !_valid ? null : _save, child: Text(l10n.mediaSettingsAddService)),
      ),
      children: [
        Text(l10n.mediaSettingsCustomNote),
        const SizedBox(height: 12),
        _field(label: l10n.mediaSettingsCustomName, controller: _name, hint: l10n.mediaSettingsCustomNameHint),
        if (kinds.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SegmentedButton<GenerateKind>(
              segments: [
                for (final kind in kinds)
                  ButtonSegment(
                    value: kind,
                    label: Text(kind == GenerateKind.image ? l10n.mediaKindImage : l10n.mediaKindVideo),
                  ),
              ],
              selected: {_kind},
              onSelectionChanged: _busy
                  ? null
                  : (selected) => setState(() {
                      _kind = selected.first;
                      _profile = null;
                    }),
            ),
          ),
        if (_profiles.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: profile,
              decoration: InputDecoration(labelText: l10n.mediaSettingsCustomProtocol),
              items: [
                for (final value in _profiles)
                  DropdownMenuItem(value: value, child: Text(mediaProfileTitle(l10n, value))),
              ],
              onChanged: _busy ? null : (value) => setState(() => _profile = value),
            ),
          )
        else if (profile != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('${l10n.mediaSettingsCustomProtocol} · ${mediaProfileTitle(l10n, profile)}'),
          ),
        _field(
          label: l10n.mediaSettingsBaseUrl,
          controller: _url,
          hint: l10n.mediaSettingsCustomUrlHint,
          keyboardType: TextInputType.url,
          error: _url.text.trim().isEmpty || profile == null
              ? null
              : mediaUrlIssueText(l10n, mediaBaseUrlIssue(_url.text, profile, allowHttp: true)),
        ),
        if (preview != null)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: SelectableText('POST $preview')),
        _field(
          label: l10n.mediaSettingsCustomModel,
          controller: _model,
          hint: l10n.mediaSettingsCustomModelHint,
          error: _model.text.trim().isEmpty || mediaCustomModelValid(_model.text)
              ? null
              : l10n.mediaSettingsCustomModelInvalid,
        ),
        if (profile == 'openai-compatible')
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: _responseFormat,
              decoration: InputDecoration(labelText: l10n.mediaSettingsResponseFormat),
              items: [
                DropdownMenuItem(value: '', child: Text(l10n.mediaSettingsResponseFormatAuto)),
                const DropdownMenuItem(value: 'url', child: Text('URL')),
                const DropdownMenuItem(value: 'b64_json', child: Text('Base64')),
              ],
              onChanged: _busy ? null : (value) => setState(() => _responseFormat = value ?? ''),
            ),
          ),
        _field(label: l10n.mediaSettingsApiKey, controller: _key, hint: l10n.mediaSettingsCustomKeyHint, obscure: true),
        SheetHelper(error: _error),
      ],
    );
  }
}
