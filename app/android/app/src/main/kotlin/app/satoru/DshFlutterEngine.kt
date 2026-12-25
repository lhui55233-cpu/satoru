package app.satoru
import app.satoru.companion.CompanionAlwaysOnPlugin
import app.satoru.companion.CompanionEmbeddingPlugin
import app.satoru.companion.CompanionMapPlugin
import app.satoru.companion.CompanionNoticesPlugin
import app.satoru.companion.CompanionReminderPlugin
import app.satoru.companion.CompanionVoicePlugin
import app.satoru.companion.CompanionWidgetPlugin
import app.satoru.diagnostics.DiagnosticsPlugin
import app.satoru.feel.FeelPlugin
import app.satoru.icons.LauncherIconPlugin
import app.satoru.icons.PictureShortcutPlugin
import app.satoru.islands.IslandsPlugin
import app.satoru.launch.LaunchClipPlugin
import app.satoru.launch.LaunchPlugin
import app.satoru.media.MediaPlugin
import app.satoru.media.MediaVideoPlugin
import app.satoru.nativefiles.NativeFilesPlugin
import app.satoru.nativemedia.NativeMediaPlugin
import app.satoru.performance.PerformancePlugin
import app.satoru.pet.PetOverlayPlugin
import app.satoru.root.RootPlugin
import app.satoru.speech.SpeechPlugin
import app.satoru.theme.DynamicColorPlugin
import app.satoru.usage.UsagePlugin
import app.satoru.web.WebFilesPlugin
import app.satoru.web.WebProfilePlugin

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import app.satoru.files.FilesPlugin
import app.satoru.links.LinksPlugin
import app.satoru.notify.NotifyPlugin
import app.satoru.phone.PhonePlugin
import app.satoru.remote.RemoteBackgroundService
import app.satoru.runtime.RuntimePlugin
import app.satoru.share.SharePlugin
import app.satoru.shortcuts.ShortcutsPlugin
import app.satoru.voice.VoicePlugin

/** Activity and the companion service own leases on this same process engine. */
object DshFlutterEngine {
    const val ENGINE_ID = "dsh-main"

    @Synchronized
    fun getOrCreate(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(ENGINE_ID)?.let { return it }
        val appContext = context.applicationContext
        return FlutterEngine(appContext).also { engine ->
            val runtime = RuntimePlugin()
            engine.plugins.add(runtime)
            engine.plugins.add(PhonePlugin())
            engine.plugins.add(RootPlugin())
            engine.plugins.add(NotifyPlugin())
            engine.plugins.add(FilesPlugin())
            engine.plugins.add(LinksPlugin())
            engine.plugins.add(VoicePlugin())
            engine.plugins.add(SharePlugin())
            engine.plugins.add(ShortcutsPlugin())
            engine.plugins.add(DiagnosticsPlugin())
            engine.plugins.add(MediaPlugin())
            engine.plugins.add(MediaVideoPlugin())
            engine.plugins.add(LauncherIconPlugin())
            engine.plugins.add(DynamicColorPlugin())
            engine.plugins.add(FeelPlugin())
            engine.plugins.add(PerformancePlugin())
            engine.plugins.add(PetOverlayPlugin())
            engine.plugins.add(IslandsPlugin())
            engine.plugins.add(NativeMediaPlugin())
            engine.plugins.add(NativeFilesPlugin())
            engine.plugins.add(WebFilesPlugin())
            engine.plugins.add(WebProfilePlugin())
            engine.plugins.add(LaunchPlugin())
            engine.plugins.add(LaunchClipPlugin())
            engine.plugins.add(PictureShortcutPlugin())
            engine.plugins.add(UsagePlugin())
            engine.plugins.add(CompanionVoicePlugin())
            engine.plugins.add(SpeechPlugin())
            engine.plugins.add(CompanionWidgetPlugin())
            engine.plugins.add(CompanionReminderPlugin())
            engine.plugins.add(CompanionMapPlugin())
            engine.plugins.add(CompanionEmbeddingPlugin())
            engine.plugins.add(CompanionNoticesPlugin())
            engine.plugins.add(CompanionAlwaysOnPlugin())
            // A disconnect can arrive after MainActivity has detached from this cached engine.
            MethodChannel(
                engine.dartExecutor.binaryMessenger, "app.satoru/remote_background",
            ).setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestRemoteLocation" -> runtime.requestRemoteLocation(result)
                    "setRemoteActive", "setRemoteWorkActive", "setRemoteAudio", "setRemoteLocation" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) {
                            result.error("bad_args", "Expected a boolean", null)
                        } else {
                            when (call.method) {
                                "setRemoteActive" -> RemoteBackgroundService.setRemoteActive(appContext, enabled)
                                "setRemoteWorkActive" -> RemoteBackgroundService.setRemoteWorkActive(enabled)
                                "setRemoteAudio" -> RemoteBackgroundService.setRemoteAudio(enabled)
                                "setRemoteLocation" -> RemoteBackgroundService.setRemoteLocation(enabled)
                            }
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            cache.put(ENGINE_ID, engine)
        }
    }

}
