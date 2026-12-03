package com.droplink.droplink

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Binds the Flutter/Dart process sockets to the active Wi-Fi network so local
 * Windows Mobile Hotspot traffic routes over Wi-Fi even when Android flags the
 * hotspot as "Connected without internet" and Mobile Data is enabled.
 */
class WifiNetworkBinder(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "com.droplink.droplink/network"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "bindWifiNetwork" -> result.success(bindToWifiNetwork())
            "unbindNetwork" -> {
                unbindNetwork()
                result.success(null)
            }
            else -> result.notImplemented()
        }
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

    fun unbindNetwork() {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return
        cm.bindProcessToNetwork(null)
    }
}
