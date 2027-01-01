// AI 后台浏览器授权分级:只读免卡、会话放行、危险逐次、叫停撤销。

import 'package:dsh_app/state/browser_agent_state.dart';
import 'package:dsh_app/state/dsh_control_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(BrowserSessionGrant.revoke);

  test('只读动作免卡,打开/点击/填写没放行时要弹卡', () {
    expect(BrowserSessionGrant.covers('browser_read', const {}), isTrue);
    expect(BrowserSessionGrant.covers('browser_list_environments', const {}), isTrue);
    expect(BrowserSessionGrant.covers('browser_close', const {}), isTrue);
    expect(BrowserSessionGrant.covers('browser_open', const {'url': 'https://example.com'}), isFalse);
    expect(BrowserSessionGrant.covers('browser_click', const {'text': '下一页'}), isFalse);
  });

  test('同意一次后同会话免卡,危险级永远逐次,撤销后重新弹卡', () {
    BrowserSessionGrant.grant();
    expect(BrowserSessionGrant.covers('browser_open', const {'url': 'https://example.com'}), isTrue);
    expect(BrowserSessionGrant.covers('browser_click', const {'text': '下一页'}), isTrue);
    expect(BrowserSessionGrant.covers('browser_fill', const {'field': '搜索', 'value': 'x'}), isTrue);
    expect(BrowserSessionGrant.covers('browser_click', const {'text': '提交'}), isFalse);
    expect(BrowserSessionGrant.covers('browser_fill', const {'field': '验证码', 'value': '123456'}), isFalse);
    BrowserSessionGrant.revoke();
    expect(BrowserSessionGrant.covers('browser_open', const {'url': 'https://example.com'}), isFalse);
  });

  test('填入疑似密钥算危险级', () {
    expect(
      browserActionDangerous('browser_fill', const {'field': '备注', 'value': 'sk-1234567890abcdef'}),
      isTrue,
    );
    expect(browserActionDangerous('browser_fill', const {'field': '备注', 'value': '你好'}), isFalse);
  });

  test('密钥字段和所有选择器每次确认', () {
    BrowserSessionGrant.grant();
    for (final field in ['API Key', '密钥', 'private_key', '令牌']) {
      expect(BrowserSessionGrant.covers('browser_fill', {'field': field, 'value': 'sample'}), isFalse);
    }
    expect(BrowserSessionGrant.covers('browser_click', {'selector': 'button[type=submit]'}), isFalse);
    expect(BrowserSessionGrant.covers('browser_click', {'selector': '#next'}), isFalse);
  });

  test('浏览器动作不给时长免问,危险级标记正确', () {
    const open = DshControlRequest(action: 'browser_open', args: {'url': 'https://example.com'}, summary: '');
    expect(open.neverGrant, isTrue);
    expect(open.dangerous, isFalse);
    const envs = DshControlRequest(action: 'browser_list_environments', args: {}, summary: '');
    expect(envs.autoAllowed, isTrue);
    expect(open.autoAllowed, isFalse);
    const submit = DshControlRequest(action: 'browser_click', args: {'text': '确认支付'}, summary: '');
    expect(submit.dangerous, isTrue);
    expect(submit.neverGrant, isTrue);
  });
}
