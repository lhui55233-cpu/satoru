// AI 读内置浏览器当前页(read_web 工具):逐次授权,不免问。
//
// 工具在桥里注册(runtime/bridge/.../control/read-web.js),只把请求放上
// approval/request 瀑布。她在授权卡点允许后,壳才提取当前页文字,经
// POST /dsh-go/v1/read-web 按 callId 交给桥,再答 allowed-once;提取或
// 交文字失败答 rejected,AI 那边明确知道没读成。
//
// 提取在 ui/web/browser_current.dart(WebView 在那一层);它启动时把
// 提取函数登记到这里,state 不反向 import ui。

import 'package:dsh_client/dsh_client.dart';

const readWebToolName = 'read_web';

/// 提取当前页文字并组装交桥的 payload(callId 在内);失败抛错。
typedef ReadWebExtractor = Future<Map<String, Object?>> Function(String callId);

ReadWebExtractor? _extractor;

/// ui 层启动时登记提取函数(只登记,不提取)。
void registerReadWebExtractor(ReadWebExtractor extractor) => _extractor = extractor;

/// 已授权后提取当前页并交文字给桥;失败抛错(调用方答 rejected)。
Future<void> deliverReadWebPage(DshClient client, ApprovalRequest request) async {
  final callId = request.callId;
  if (callId == null || callId.isEmpty) throw StateError('read_web 缺 callId');
  if (!client.canReachDshGo) throw StateError('当前连接交不了页面文字');
  final extractor = _extractor;
  if (extractor == null) throw StateError('内置浏览器还没准备好');
  final payload = await extractor(callId);
  final response = await client.connection.postJson(
    '/dsh-go/v1/read-web',
    payload,
    timeout: const Duration(seconds: 30),
  );
  if (response.statusCode != 200) {
    throw StateError('页面文字没交成(http ${response.statusCode})');
  }
}
