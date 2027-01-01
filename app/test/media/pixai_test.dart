import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/media_catalog.dart';
import 'package:dsh_app/state/media_generation.dart' show GenerateKind;
import 'package:dsh_app/state/media_settings.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('主机发布 PixAI 预设，凭据就绪后才允许选择模型，配置只保存引用', () {
    final raw = jsonDecode(File('../runtime/media/dsh-media/data/models.json').readAsStringSync());
    SettingsNamespaceView view(List<Map<String, Object?>> services) => SettingsNamespaceView.fromJson({
      'ns': 'media',
      'revision': 1,
      'schema': {
        'type': 'object',
        'dict': {
          'services': {
            'type': 'array',
            'meta': {
              'extra': {mediaCatalogMetaKey: raw},
            },
          },
        },
      },
      'value': {'services': services},
    });
    final empty = view([]);
    final preset = mediaPresetsOf(empty).singleWhere((item) => item.provider == 'pixai');
    final catalog = mediaCatalogFrom({'media': empty});
    final service = mediaServiceFromPreset(preset: preset, catalog: catalog, existing: [])!;
    expect(service.keyRef, 'DSH_MEDIA_PIXAI_API_KEY');
    expect(service.models, ['1648918127446573124']);
    expect(service.toJson().keys, isNot(contains('apiKey')));
    expect(mediaCustomProfiles(catalog, GenerateKind.image), isNot(contains(service.profile)));
    final configured = {
      'media': view([service.toJson()]),
    };
    expect(mediaCatalogFrom(configured).entries, isEmpty);
    final ready = mediaCatalogFrom(
      configured,
      credentials: {service.keyRef: const CredentialStatus(configured: true, writable: true)},
    );
    expect(ready.entries.single.model.id, service.models.single);
    expect(mediaRequestPreview(service.baseUrl, service.profile, raw), 'https://api.pixai.art/graphql');
    for (final url in ['http://api.pixai.art', 'https://other.example', 'https://api.pixai.art/graphql']) {
      expect(mediaBaseUrlIssue(url, service.profile, allowHttp: true), isNotNull);
    }
  });
}
