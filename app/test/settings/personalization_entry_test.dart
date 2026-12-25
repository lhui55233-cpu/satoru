// 个性化入口在设置 AI 组可见（身份页签不再重复个人偏好/可视化回复）。

import 'package:dsh_app/ui/account/account_page.dart';
import 'package:dsh_app/ui/features/feature_catalog.dart';
import 'package:dsh_app/ui/settings/index/spots.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('personalization has a visible hub row in the AI group', () {
    final meta = SettingsIndex.page(SettingsPageId.personalization);
    expect(meta.row, isTrue);
    expect(meta.parent, SettingsPageId.hub);
    expect(meta.group, isNotNull);
  });

  test('account page can land on the identity tab', () {
    expect(const AccountPage().initialTab, FeatureTab.toolkit);
    expect(const AccountPage(initialTab: FeatureTab.identity).initialTab, FeatureTab.identity);
  });
}
