package dev.ohpp.ohpp_client

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    private var crypto: CryptoChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        crypto = CryptoChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onPause() {
        crypto?.cancel()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        crypto?.dispose()
        crypto = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
