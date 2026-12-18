package com.droplink.droplink

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Connects Android to the Windows Mobile Hotspot Wi-Fi (when SSID/passphrase are
 * provided by QR) and binds the Flutter/Dart process sockets to the active Wi-Fi
 * network so local traffic routes over Wi-Fi even without internet access.
 */
class WifiNetworkBinder(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.droplink.droplink/network"
        private const val CONNECT_TIMEOUT_MS = 25000
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeCallback: ConnectivityManager.NetworkCallback? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "bindWifiNetwork" -> result.success(bindToWifiNetwork())
            "connectToHotspot" -> {
                val ssid = call.argument<String>("ssid")?.trim().orEmpty()
                val passphrase = call.argument<String>("passphrase")?.trim()
                if (ssid.isEmpty()) {
                    result.success(bindToWifiNetwork())
                    return
                }
                connectToHotspot(ssid, passphrase, result)
            }
            "openWifiSettings" -> {
                openWifiPanel()
                result.success(true)
            }
            "unbindNetwork" -> {
                unbindNetwork()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun openWifiPanel() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            Intent(Settings.Panel.ACTION_WIFI)
        } else {
            Intent(Settings.ACTION_WIFI_SETTINGS)
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

    private fun connectToHotspot(
        ssid: String,
        passphrase: String?,
        result: MethodChannel.Result,
    ) {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (cm == null) {
            result.success(false)
            return
        }

        if (wm != null && !wm.isWifiEnabled) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                @Suppress("DEPRECATION")
                wm.isWifiEnabled = true
            } else {
                openWifiPanel()
                result.success(false)
                return
            }
        }

        // Fast-path: if already connected to the target SSID, just bind sockets to Wi-Fi.
        if (isAlreadyConnectedTo(ssid) && bindToWifiNetwork()) {
            result.success(true)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            unregisterActiveCallback(cm)
            val specifierBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
            if (!passphrase.isNullOrEmpty()) {
                specifierBuilder.setWpa2Passphrase(passphrase)
            }
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifierBuilder.build())
                .build()

            val replied = AtomicBoolean(false)
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    cm.bindProcessToNetwork(network)
                    if (replied.compareAndSet(false, true)) {
                        mainHandler.post { result.success(true) }
                    }
                }

                override fun onUnavailable() {
                    if (replied.compareAndSet(false, true)) {
                        mainHandler.post { result.success(false) }
                    }
                }
            }
            activeCallback = callback
            mainHandler.post {
                try {
                    cm.requestNetwork(request, callback, CONNECT_TIMEOUT_MS)
                } catch (_: Exception) {
                    unregisterActiveCallback(cm)
                    if (replied.compareAndSet(false, true)) {
                        result.success(false)
                    }
                }
            }
        } else {
            Thread {
                val ok = connectLegacyWifi(ssid, passphrase)
                mainHandler.post { result.success(ok) }
            }.start()
        }
    }

    @Suppress("DEPRECATION")
    private fun isAlreadyConnectedTo(targetSsid: String): Boolean {
        val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return false
        val info = wm.connectionInfo ?: return false
        val rawSsid = info.ssid ?: return false
        val cleanSsid = rawSsid.removePrefix("\"").removeSuffix("\"")
        return cleanSsid == targetSsid
    }

    @Suppress("DEPRECATION")
    private fun connectLegacyWifi(ssid: String, passphrase: String?): Boolean {
        val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            ?: return false
        val conf = WifiConfiguration().apply {
            SSID = "\"$ssid\""
            if (!passphrase.isNullOrEmpty()) {
                preSharedKey = "\"$passphrase\""
            } else {
                allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
            }
        }
        val netId = wm.addNetwork(conf)
        if (netId == -1) return false
        wm.disconnect()
        wm.enableNetwork(netId, true)
        wm.reconnect()

        for (i in 0 until 20) {
            Thread.sleep(500)
            if (isAlreadyConnectedTo(ssid) && bindToWifiNetwork()) {
                return true
            }
        }
        return false
    }

    private fun bindToWifiNetwork(): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        val networks: Array<Network> = cm.allNetworks
        for (network in networks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                return cm.bindProcessToNetwork(network)
            }
        }
        return false
    }

    private fun unregisterActiveCallback(cm: ConnectivityManager) {
        activeCallback?.let { cb ->
            try {
                cm.unregisterNetworkCallback(cb)
            } catch (_: Exception) {
            }
        }
        activeCallback = null
    }

    fun unbindNetwork() {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return
        cm.bindProcessToNetwork(null)
        unregisterActiveCallback(cm)
    }
}
