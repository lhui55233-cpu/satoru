// 设置›图片理解:纯文本模型看不懂图时,先调视觉模型转文字描述。
// 开关默认开;接口地址、模型、密钥(一行一把轮换)在这里配。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/vision_describe.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

class VisionSettingsPage extends ConsumerStatefulWidget {
  const VisionSettingsPage({super.key});

  @override
  ConsumerState<VisionSettingsPage> createState() => _VisionSettingsPageState();
}

class _VisionSettingsPageState extends ConsumerState<VisionSettingsPage> {
  final _baseUrl = TextEditingController();
  final _model = TextEditingController();
  final _keys = TextEditingController();
  bool _seeded = false;

  @override
  void dispose() {
    _baseUrl.dispose();
    _model.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _seed(VisionConfig config) {
    if (_seeded) return;
    _seeded = true;
    _baseUrl.text = config.baseUrl;
    _model.text = config.model;
    _keys.text = config.keys.join('\n');
  }

  Future<void> _save({bool? enabled}) async {
    final current = ref.read(visionConfigProvider);
    await ref
        .read(visionConfigProvider.notifier)
        .save(
          current.copyWith(
            enabled: enabled,
            baseUrl: _baseUrl.text.trim(),
            model: _model.text.trim(),
            keys: [
              for (final line in _keys.text.split('\n'))
                if (line.trim().isNotEmpty) line.trim(),
            ],
          ),
        );
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('图片理解已保存'), persist: false));
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(visionConfigProvider);
    _seed(config);
    return AppPage.list(
      title: '图片理解',
      children: [
        SettingsSection(
          children: [
            SwitchListTile(
              title: const Text('图片理解'),
              subtitle: Text(
                config.ready ? '开着。纯文本模型收到图时先转文字描述,多模态模型直接看原图。' : '纯文本模型收到图时先转文字描述。填好下面的接口和密钥才生效,多模态模型直接看原图。',
              ),
              value: config.enabled,
              onChanged: (next) => _save(enabled: next),
            ),
          ],
        ),
        SettingsSection(
          title: '视觉接口预设',
          children: [
            for (final preset in visionPresets)
              SettingsTile(
                title: preset.name,
                subtitle: preset.model,
                onTap: () => setState(() {
                  _baseUrl.text = preset.baseUrl;
                  _model.text = preset.model;
                }),
              ),
          ],
        ),
        SettingsSection(
          title: '接口配置',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _baseUrl,
                    decoration: const InputDecoration(
                      labelText: '接口地址(OpenAI 兼容)',
                      hintText: 'https://api.siliconflow.cn/v1',
                    ),
                    keyboardType: TextInputType.url,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _model,
                    decoration: const InputDecoration(labelText: '视觉模型', hintText: 'Qwen/Qwen2.5-VL-72B-Instruct'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _keys,
                    decoration: const InputDecoration(labelText: '密钥(一行一把,自动轮换)', hintText: 'sk-…'),
                    obscureText: true,
                    maxLines: 4,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: _save, child: const Text('保存')),
                  const SizedBox(height: 8),
                  Text('密钥只存本机。转描述时图片会发到上面填的视觉接口。', style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
