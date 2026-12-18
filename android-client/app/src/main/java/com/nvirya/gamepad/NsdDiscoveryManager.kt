package com.nvirya.gamepad

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class DiscoveredReceiver(
    val serviceName: String,
    val host: String,
    val port: Int,
    val hostUuid: String? = null,
    val receiverVersion: String? = null,
    val requiresPin: Boolean = false
)

class NsdDiscoveryManager(context: Context) {
    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val _receivers = MutableStateFlow<List<DiscoveredReceiver>>(emptyList())
    val receivers: StateFlow<List<DiscoveredReceiver>> = _receivers.asStateFlow()

    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var isDiscovering = false

    fun start() {
        if (isDiscovering) return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {
                isDiscovering = true
            }

            override fun onServiceFound(service: NsdServiceInfo) {
                if (service.serviceType.contains("_nvirpad._udp")) {
                    resolveService(service)
                }
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                _receivers.value = _receivers.value.filterNot { it.serviceName == service.serviceName }
            }

            override fun onDiscoveryStopped(serviceType: String) {
                isDiscovering = false
            }

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                isDiscovering = false
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                isDiscovering = false
            }
        }
        discoveryListener = listener
        try {
            nsdManager.discoverServices("_nvirpad._udp.", NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
            isDiscovering = false
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveService(service: NsdServiceInfo) {
        try {
            nsdManager.resolveService(service, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}

                override fun onServiceResolved(info: NsdServiceInfo) {
                    val hostAddr = info.host?.hostAddress ?: return
                    val attrs = info.attributes
                    val uuid = attrs["uuid"]?.let { String(it, Charsets.UTF_8) }
                    val ver = attrs["ver"]?.let { String(it, Charsets.UTF_8) }
                    val pinReq = attrs["pin"]?.let { String(it, Charsets.UTF_8) == "1" } ?: false

                    val item = DiscoveredReceiver(
                        serviceName = info.serviceName,
                        host = hostAddr,
                        port = if (info.port > 0) info.port else 55888,
                        hostUuid = uuid,
                        receiverVersion = ver,
                        requiresPin = pinReq
                    )
                    val current = _receivers.value.filterNot { it.serviceName == item.serviceName || (uuid != null && it.hostUuid == uuid) }
                    _receivers.value = current + item
                }
            })
        } catch (_: Exception) {
        }
    }

    fun stop() {
        if (!isDiscovering) return
        try {
            discoveryListener?.let { nsdManager.stopServiceDiscovery(it) }
        } catch (_: Exception) {
        }
        isDiscovering = false
    }
}
