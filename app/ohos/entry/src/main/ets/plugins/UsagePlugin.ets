// Installed version for the update check only. Satoru collects no usage statistics.
import bundleManager from '@ohos.bundle.bundleManager';
import { Any, FlutterPlugin, FlutterPluginBinding, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos';

export default class UsagePlugin implements FlutterPlugin {
  private binding: FlutterPluginBinding | null = null;
  private methods: MethodChannel | null = null;
  private generation: number = 0;

  getUniqueClassName(): string { return 'DshUsagePlugin'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    if (this.binding !== null) this.onDetachedFromEngine(this.binding);
    this.binding = binding;
    const generation = ++this.generation;
    this.methods = new MethodChannel(binding.getBinaryMessenger(), 'dsh/usage');
    this.methods.setMethodCallHandler({ onMethodCall: (call: MethodCall, result: MethodResult): void => {
      if (this.binding !== binding || generation !== this.generation) { this.fail(result, 'ohos_detached'); return; }
      if (call.method !== 'device') { try { result.notImplemented(); } catch (_) {} return; }
      this.device().then((value: Map<string, Any>): void => {
        if (this.binding !== binding || generation !== this.generation) { this.fail(result, 'ohos_detached'); return; }
        try { result.success(value); } catch (_) { /* The retired messenger cannot receive a result. */ }
      }, (): void => this.fail(result, 'ohos_usage_unavailable'));
    } });
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    if (this.binding !== binding) return;
    this.binding = null; this.generation++;
    this.methods?.setMethodCallHandler(null); this.methods = null;
  }

  private fail(result: MethodResult, code: string): void {
    try { result.error(code, '设备信息暂时不可用。', null); } catch (_) {}
  }

  private async device(): Promise<Map<string, Any>> {
    const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    return new Map<string, Any>([['versionName', info.versionName], ['versionCode', info.versionCode]]);
  }
}
