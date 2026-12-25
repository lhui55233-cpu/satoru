/// 清内存的文案与计量:只报测得到的数。图片缓存字节数可测;引擎堆与
/// 插件常驻测不到,靠重启引擎释放,不编占用数字。
library;

String formatMemoryBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 个人页清内存行副标题:当前可测占用。
String memoryClearSubtitle(int imageCacheBytes) =>
    '图片缓存 ${formatMemoryBytes(imageCacheBytes)} · 点一下清缓存并重启引擎';

/// 清前确认:写清会重启引擎、生成中的回复会中断,记录不动。
const memoryClearConfirmTitle = '清内存?';
const memoryClearConfirmBody =
    '会清掉图片缓存,并重启引擎释放插件和引擎占的内存。正在生成的回复会中断。聊天记录、记忆、密钥和设置都不动。';

/// 清完结果:释放量只报可测部分,引擎重启结果如实说。
String memoryClearResult({required int freedImageCacheBytes, required bool engineRestarted}) {
  final freed = '已清图片缓存 ${formatMemoryBytes(freedImageCacheBytes)}';
  return engineRestarted ? '$freed,引擎已重启' : '$freed,引擎没停干净,没重启,可再点一次或用底栏重启';
}
