package dev.dwatchlab.d_watch_lab

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Condivide in sola lettura la foto ritagliata con Google Lens. */
class LensFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dwatchlab/lens")
            .setMethodCallHandler { call, result ->
                if (call.method != "search") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(search(File(call.arguments as String)))
                } catch (e: Exception) {
                    result.error("lens", e.message, null)
                }
            }
    }

    /** Apre Lens nell'app Google; se manca, il menu Condividi. */
    private fun search(photo: File): String {
        val uri = FileProvider.getUriForFile(this, "$packageName.lens", photo)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "image/jpeg"
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        for (app in listOf("com.google.android.googlequicksearchbox", "com.google.ar.lens")) {
            try {
                startActivity(Intent(send).setPackage(app))
                return "lens"
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            }
        }
        startActivity(Intent.createChooser(send, "Cerca con Google Lens"))
        return "menu"
    }
}
