package dev.ohpp.ohpp_client

import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    private var provider: MethodChannel? = null
    private var crypto: CryptoChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        crypto = CryptoChannel(this, messenger)
        provider = MethodChannel(messenger, "dev.ohpp/provider")
        provider?.setMethodCallHandler { call, result ->
            val uri = (call.arguments as? String)?.let { Uri.parse(it) }
            if (call.method != "open" || uri == null || uri.scheme != "https" ||
                uri.host.isNullOrEmpty() || uri.userInfo != null || !uri.path.isNullOrEmpty() ||
                uri.query != null || uri.fragment != null) {
                result.success(false)
            } else {
                result.success(runCatching { startActivity(Intent(Intent.ACTION_VIEW, uri)) }.isSuccess)
            }
        }
    }

    override fun onPause() {
        crypto?.cancel()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        provider?.setMethodCallHandler(null)
        provider = null
        crypto?.dispose()
        crypto = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
