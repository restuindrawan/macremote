package dev.restubuilds.macremote.system

import android.content.Context
import android.net.Network
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ext.SdkExtensions
import androidx.annotation.RequiresApi
import dev.restubuilds.macremote.protocol.ProtocolLimits
import dev.restubuilds.macremote.remote.Discovery
import dev.restubuilds.macremote.remote.FoundComputer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.Executor

/** Finds computers with Android's own service discovery. Used on the main thread only. */
class NetworkDiscovery(context: Context) : Discovery {
    override val found: StateFlow<List<FoundComputer>> get() = foundFlow
    override val isBrowsing: StateFlow<Boolean> get() = browsingFlow

    private val foundFlow = MutableStateFlow<List<FoundComputer>>(emptyList())
    private val browsingFlow = MutableStateFlow(false)
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val wifi = context.applicationContext.getSystemService(WifiManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val executor = Executor { handler.post(it) }
    private var browser: Browser? = null
    private val restartLater = Runnable { restart() }

    override fun start() {
        if (browser != null) return
        browser = Browser().also { it.start() }
    }

    override fun stop() {
        handler.removeCallbacks(restartLater)
        val old = browser ?: return
        browser = null
        old.stop()
        browsingFlow.value = false
        foundFlow.value = emptyList()
    }

    override fun restart() {
        stop()
        start()
    }

    /** One run of discovery. Late callbacks of an older run are ignored. */
    private inner class Browser : NsdManager.DiscoveryListener {
        private val isCurrent get() = browser === this
        private val computers = sortedMapOf<String, FoundComputer>(String.CASE_INSENSITIVE_ORDER.thenBy { it })
        private val watchers = mutableMapOf<String, NsdManager.ServiceInfoCallback>()
        private var isStarted = false

        // Android 13 looks up one service at a time.
        private val waiting = ArrayDeque<NsdServiceInfo>()
        private var isResolving = false
        private var lock: WifiManager.MulticastLock? = null

        fun start() {
            // Before this update of Android 13, answers only reach an app that holds the lock.
            if (SdkExtensions.getExtensionVersion(Build.VERSION_CODES.TIRAMISU) < 7) {
                lock = wifi?.createMulticastLock("MacRemote")?.apply { acquire() }
            }
            try {
                nsd.discoverServices(ProtocolLimits.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, null as Network?, executor, this)
            } catch (_: RuntimeException) {
                // For example too many requests: the same as a failed start.
                handler.removeCallbacks(restartLater)
                handler.postDelayed(restartLater, RETRY_MS)
            }
        }

        fun stop() {
            lock?.release()
            lock = null
            waiting.clear()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                watchers.values.forEach(::unwatch)
            }
            watchers.clear()
            if (isStarted) end()
        }

        private fun end() {
            isStarted = false
            try {
                nsd.stopServiceDiscovery(this)
            } catch (_: IllegalArgumentException) {
                // It had already ended by itself.
            }
        }

        override fun onDiscoveryStarted(serviceType: String) {
            isStarted = true
            if (isCurrent) browsingFlow.value = true else end()
        }

        override fun onDiscoveryStopped(serviceType: String) {
            isStarted = false
            if (isCurrent) fail()
        }

        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
            if (isCurrent) fail()
        }

        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit

        private fun fail() {
            browsingFlow.value = false
            handler.removeCallbacks(restartLater)
            handler.postDelayed(restartLater, RETRY_MS)
        }

        override fun onServiceFound(service: NsdServiceInfo) {
            if (!isCurrent) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                watch(service)
            } else {
                waiting.removeAll { it.serviceName == service.serviceName }
                waiting += service
                resolveNext()
            }
        }

        override fun onServiceLost(service: NsdServiceInfo) {
            if (!isCurrent) return
            val name = service.serviceName
            waiting.removeAll { it.serviceName == name }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                watchers.remove(name)?.let(::unwatch)
            }
            if (computers.remove(name) != null) publish()
        }

        private fun update(name: String, service: NsdServiceInfo, addresses: List<InetAddress>) {
            val hosts = addresses.sortedBy { if (it is Inet4Address) 0 else 1 }.mapNotNull { it.hostAddress }
            if (hosts.isEmpty() || service.port !in 1..65535) return
            val id = service.attributes["id"]?.decodeToString()?.takeIf { it.isNotEmpty() }
            computers[name] = FoundComputer(id, name, hosts, service.port)
            publish()
        }

        private fun publish() {
            foundFlow.value = computers.values.toList()
        }

        @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        private fun watch(service: NsdServiceInfo) {
            val name = service.serviceName
            if (name in watchers) return
            val watcher = object : NsdManager.ServiceInfoCallback {
                private val isWatching get() = isCurrent && watchers[name] === this

                override fun onServiceUpdated(updated: NsdServiceInfo) {
                    if (isWatching) update(name, updated, updated.hostAddresses)
                }

                override fun onServiceLost() {
                    if (isWatching && computers.remove(name) != null) publish()
                }

                override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                    if (!isWatching) return
                    watchers.remove(name)
                    fail()
                }

                override fun onServiceInfoCallbackUnregistered() = Unit
            }
            watchers[name] = watcher
            nsd.registerServiceInfoCallback(service, executor, watcher)
        }

        @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        private fun unwatch(watcher: NsdManager.ServiceInfoCallback) {
            try {
                nsd.unregisterServiceInfoCallback(watcher)
            } catch (_: IllegalArgumentException) {
                // It was never registered.
            }
        }

        @Suppress("DEPRECATION") // The replacement starts with Android 14.
        private fun resolveNext() {
            if (isResolving) return
            val next = waiting.removeFirstOrNull() ?: return
            isResolving = true
            nsd.resolveService(next, executor, object : NsdManager.ResolveListener {
                override fun onServiceResolved(service: NsdServiceInfo) {
                    isResolving = false
                    if (!isCurrent) return
                    update(next.serviceName, service, listOfNotNull(service.host))
                    resolveNext()
                }

                override fun onResolveFailed(service: NsdServiceInfo, errorCode: Int) {
                    isResolving = false
                    if (!isCurrent) return
                    // Another try a moment later, as long as the computer is still announced.
                    waiting += next
                    handler.postDelayed({ if (isCurrent) resolveNext() }, RESOLVE_RETRY_MS)
                }
            })
        }
    }

    private companion object {
        const val RETRY_MS = 3000L
        const val RESOLVE_RETRY_MS = 1000L
    }
}
