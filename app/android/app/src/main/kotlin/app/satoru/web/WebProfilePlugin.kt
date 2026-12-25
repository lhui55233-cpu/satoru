package app.satoru.web

import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

/**
 * Built-in browser accounts, Android side: MethodChannel `dsh/web_profile`
 * (lib/ui/web/browser_accounts.dart). One account is one AndroidX WebView
 * profile — its own cookies, localStorage, IndexedDB and cache.
 *
 * - `setProfile {id, profile}` → true when the WebView `id`
 *   (`AndroidWebViewController.webViewIdentifier`) was put into that
 *   profile. Called before the page's first load, as setProfile requires.
 * - `deleteProfile {profile, clearSharedIfUnsupported}` → "deleted" when
 *   the profile and its data are gone, "inUse" while a WebView still runs
 *   in it (AndroidX refuses to delete a profile in use; the caller closes
 *   those WebViews and retries), "unsupported" where the device's WebView
 *   lacks MULTI_PROFILE (WebView before 113) so sign-in data sits in the
 *   shared default profile and cannot be cleared per account — unless
 *   `clearSharedIfUnsupported`, set only when deleting the last account,
 *   when clearing the shared cookies/storage logs nobody else out.
 */
class WebProfilePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var binding: FlutterPlugin.FlutterPluginBinding? = null
    private var methods: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        this.binding = binding
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        methods = null
        this.binding = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setProfile" -> result.success(setProfile(call))
            "deleteProfile" -> result.success(deleteProfile(call))
            else -> result.notImplemented()
        }
    }

    private fun supported(): Boolean =
        runCatching { WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) }.getOrDefault(false)

    private fun setProfile(call: MethodCall): Boolean {
        if (!supported()) return false
        val id = (call.argument<Any>("id") as? Number)?.toLong() ?: return false
        val profile = call.argument<String>("profile")?.takeIf { it.isNotEmpty() } ?: return false
        val binding = binding ?: return false
        val view = runCatching { WebViewFlutterAndroidExternalApi.getWebView(binding, id) }.getOrNull()
            ?: return false
        return runCatching {
            ProfileStore.getInstance().getOrCreateProfile(profile)
            WebViewCompat.setProfile(view, profile)
            true
        }.getOrDefault(false)
    }

    private fun deleteProfile(call: MethodCall): String {
        val profile = call.argument<String>("profile")?.takeIf { it.isNotEmpty() } ?: return "failed"
        if (!supported()) {
            if (call.argument<Boolean>("clearSharedIfUnsupported") != true) return "unsupported"
            return runCatching {
                CookieManager.getInstance().removeAllCookies(null)
                CookieManager.getInstance().flush()
                WebStorage.getInstance().deleteAllData()
                "deleted"
            }.getOrDefault("failed")
        }
        val store = ProfileStore.getInstance()
        if (store.getProfile(profile) == null) return "deleted"
        return try {
            store.deleteProfile(profile)
            if (store.getProfile(profile) == null) "deleted" else "failed"
        } catch (_: IllegalStateException) {
            // A WebView still runs in this profile; AndroidX keeps it.
            "inUse"
        } catch (_: Exception) {
            "failed"
        }
    }

    companion object {
        private const val CHANNEL = "dsh/web_profile"
    }
}
