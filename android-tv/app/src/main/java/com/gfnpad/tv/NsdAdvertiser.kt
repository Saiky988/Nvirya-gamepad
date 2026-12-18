package com.gfnpad.tv

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build

/**
 * Advertises the Android TV receiver on LAN via mDNS/Bonjour (_nvirpad._udp.)
 * including stable Host UUID and protocol metadata TXT records so clients survive DHCP IP changes.
 */
class NsdAdvertiser(context: Context) {
    companion object {
        const val SERVICE_TYPE = "_nvirpad._udp."
    }

    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var registrationListener: NsdManager.RegistrationListener? = null
    @Volatile
    var registeredName: String? = null
        private set

    fun start(port: Int, hostUuid: String, requirePin: Boolean) {
        if (registrationListener != null) return

        val serviceInfo = NsdServiceInfo().apply {
            serviceName = "Nvirya-TV-${Build.MODEL.replace(" ", "-")}"
            serviceType = SERVICE_TYPE
            this.port = port
            runCatching {
                setAttribute("uuid", hostUuid)
                setAttribute("ver", "2.0.0")
                setAttribute("pin", if (requirePin) "1" else "0")
                setAttribute("caps", "31")
            }
        }

        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {
                registeredName = info.serviceName
            }

            override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                registeredName = null
            }

            override fun onServiceUnregistered(info: NsdServiceInfo) {
                registeredName = null
            }

            override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                registeredName = null
            }
        }

        registrationListener = listener
        try {
            nsdManager.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Throwable) {
            registrationListener = null
        }
    }

    fun stop() {
        val listener = registrationListener ?: return
        registrationListener = null
        registeredName = null
        try {
            nsdManager.unregisterService(listener)
        } catch (_: Throwable) {
        }
    }
}
