// Custom API services: creation shape, address rules, protocol choices and
// the catalogue entry a custom model gets.

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_app/state/media_catalog.dart';
import 'package:dsh_app/state/media_generation.dart' show GenerateKind;
import 'package:dsh_app/state/media_settings.dart';
import 'package:flutter_test/flutter_test.dart';

MediaCatalog catalogWith(List<Map<String, Object?>> services) {
  final view = SettingsNamespaceView.fromJson({
    'ns': 'media',
    'revision': 1,
    'schema': {
      'type': 'object',
      'dict': {
        'services': {
          'type': 'array',
          'meta': {
            'extra': {
              mediaCatalogMetaKey: {
                'v': mediaCatalogVersion,
                'contract': mediaCatalogContract,
                'models': [
                  {'id': 'gpt-image-2', 'label': 'GPT Image', 'kind': 'image', 'profile': 'openai-gpt-image'},
                  {'id': 'gemini-2.5-flash-image', 'label': 'Gemini', 'kind': 'image', 'profile': 'openai-compatible'},
                  {'id': 'wan2.7-t2v', 'label': 'Wan', 'kind': 'video', 'profile': 'ali-video'},
                ],
              },
            },
          },
        },
      },
    },
    'value': {'services': services},
  });
  return mediaCatalogFrom(
    {'media': view},
    credentials: const {'DSH_MEDIA_CUSTOM_API_KEY': CredentialStatus(configured: true, writable: true)},
  );
}

void main() {
  test('custom service row: normalized address, fresh id and credential name', () {
    final first = mediaServiceFromCustom(
      label: ' 我的中转 ',
      baseUrl: 'https://relay.example.com/v1///',
      profile: 'openai-compatible',
      model: ' my-model ',
      responseFormat: 'b64_json',
      existing: const [],
    );
    expect(first.id, 'custom');
    expect(first.label, '我的中转');
    expect(first.provider, mediaCustomProvider);
    expect(first.baseUrl, 'https://relay.example.com/v1');
    expect(first.models, ['my-model']);
    expect(first.responseFormat, 'b64_json');
    expect(first.keyRef, 'DSH_MEDIA_CUSTOM_API_KEY');
    expect(first.enabled, isTrue);
    // The key itself is never in the row.
    expect(first.toJson().values, isNot(contains('secret')));

    final second = mediaServiceFromCustom(
      label: '另一家',
      baseUrl: 'http://127.0.0.1:8080/v1/',
      profile: 'ali-video',
      model: 'wan2.7-t2v',
      responseFormat: 'url',
      existing: [first],
    );
    expect(second.id, 'custom_2');
    expect(second.keyRef, 'DSH_MEDIA_CUSTOM_2_API_KEY');
    expect(second.baseUrl, 'http://127.0.0.1:8080/v1');
    // Response format belongs to the OpenAI-compatible protocol only.
    expect(second.responseFormat, '');

    expect(withoutMediaService([first, second], first.id).single.id, 'custom_2');
  });

  test('address rules: http only for custom, endpoints and junk refused', () {
    expect(mediaBaseUrlIssue('https://relay.example.com/v1/', 'openai-compatible'), isNull);
    expect(mediaBaseUrlIssue('http://127.0.0.1:8080/v1', 'openai-compatible'), MediaUrlIssue.invalid);
    expect(mediaBaseUrlIssue('http://127.0.0.1:8080/v1', 'openai-compatible', allowHttp: true), isNull);
    expect(
      mediaBaseUrlIssue('https://relay.example.com/v1/images/generations', 'openai-compatible', allowHttp: true),
      MediaUrlIssue.endpoint,
    );
    expect(mediaBaseUrlIssue('relay.example.com', 'openai-compatible', allowHttp: true), MediaUrlIssue.invalid);
    expect(mediaBaseUrlIssue('ftp://relay.example.com', 'openai-compatible', allowHttp: true), MediaUrlIssue.invalid);
    expect(
      mediaBaseUrlIssue('https://user:pass@relay.example.com/v1', 'openai-compatible', allowHttp: true),
      MediaUrlIssue.invalid,
    );
    expect(normalizeMediaBaseUrl(' https://relay.example.com/v1// '), 'https://relay.example.com/v1');
    expect(
      mediaRequestPreview('https://relay.example.com/v1/', 'openai-compatible', null),
      'https://relay.example.com/v1/images/generations',
    );
  });

  test('model name rules', () {
    expect(mediaCustomModelValid('gpt-image-2'), isTrue);
    expect(mediaCustomModelValid('Qwen/Qwen-Image'), isTrue);
    expect(mediaCustomModelValid(''), isFalse);
    expect(mediaCustomModelValid('a b'), isFalse);
    expect(mediaCustomModelValid('a,b'), isFalse);
  });

  test('protocols offered are the catalogue ones for the kind, compatible first', () {
    final catalog = catalogWith(const []);
    expect(mediaCustomProfiles(catalog, GenerateKind.image), ['openai-compatible', 'openai-gpt-image']);
    expect(mediaCustomProfiles(catalog, GenerateKind.video), ['ali-video']);
  });

  test('a custom model outside the catalogue is still a generation choice', () {
    final service = mediaServiceFromCustom(
      label: '我的中转',
      baseUrl: 'https://relay.example.com/v1',
      profile: 'openai-compatible',
      model: 'my-model',
      existing: const [],
    );
    final catalog = catalogWith([service.toJson()]);
    final entry = catalog.of(GenerateKind.image).single;
    expect(entry.service.id, 'custom');
    expect(entry.model.id, 'my-model');
    expect(entry.model.profile, 'openai-compatible');
  });

  test('a preset service model outside the catalogue stays unlisted', () {
    final catalog = catalogWith([
      {
        'id': 'gemini_image',
        'label': 'Gemini',
        'enabled': true,
        'provider': 'gemini',
        'baseUrl': 'https://example.com/v1',
        'profile': 'openai-compatible',
        'responseFormat': '',
        'models': 'not-in-catalog',
        'keyRef': 'DSH_MEDIA_CUSTOM_API_KEY',
      },
    ]);
    expect(catalog.entries, isEmpty);
  });
}
