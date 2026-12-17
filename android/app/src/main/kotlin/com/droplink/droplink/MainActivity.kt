package com.droplink.droplink

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var safHandler: SafStorageHandler? = null
    private var wifiBinder: WifiNetworkBinder? = null
    private var ecosystemHandler: ShareAndClipboardHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val handler = SafStorageHandler(this)
        safHandler = handler
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SafStorageHandler.CHANNEL_NAME,
        ).setMethodCallHandler(handler)

        val binder = WifiNetworkBinder(applicationContext)
        wifiBinder = binder
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WifiNetworkBinder.CHANNEL_NAME,
        ).setMethodCallHandler(binder)

        val ecoChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ShareAndClipboardHandler.CHANNEL_NAME,
        )
        val eco = ShareAndClipboardHandler(this, ecoChannel)
        ecosystemHandler = eco
        ecoChannel.setMethodCallHandler(eco)
        eco.handleIntent(intent, emitLive = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        ecosystemHandler?.handleIntent(intent, emitLive = true)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (safHandler?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        safHandler?.dispose()
        safHandler = null
        wifiBinder?.unbindNetwork()
        wifiBinder = null
        ecosystemHandler = null
        super.onDestroy()
    }
}
