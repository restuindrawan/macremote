package dev.restubuilds.macremote

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteSession
import dev.restubuilds.macremote.storage.VaultStore
import dev.restubuilds.macremote.system.KeystoreVault
import dev.restubuilds.macremote.system.NetworkDiscovery
import kotlinx.coroutines.MainScope

/** Holds the connection, so that turning the phone doesn't end it. */
class App : Application() {
    val remote: Remote by lazy {
        RemoteSession(MainScope(), VaultStore(KeystoreVault(this)), NetworkDiscovery(this), phoneName())
            .also(::watchNetwork)
    }

    private var isForeground = false

    fun setForeground(value: Boolean) {
        if (isForeground == value) return
        isForeground = value
        remote.setForeground(value)
    }

    private fun phoneName() =
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.trim().orEmpty()
            .ifEmpty { "Android Phone" }

    /** Reconnects as soon as the phone is on Wi-Fi again or switches to another network. */
    private fun watchNetwork(remote: Remote) {
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        var current: Network? = connectivity.activeNetwork
        connectivity.registerDefaultNetworkCallback(
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    if (network == current) return
                    current = network
                    if (isForeground) remote.networkAvailable()
                }

                override fun onLost(network: Network) {
                    current = null
                }
            },
            Handler(Looper.getMainLooper()),
        )
    }
}
