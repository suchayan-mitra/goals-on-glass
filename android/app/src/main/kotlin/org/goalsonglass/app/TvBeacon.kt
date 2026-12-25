// SPDX-License-Identifier: Apache-2.0
package org.goalsonglass.app

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager

/**
 * Tells paired phones on this Wi-Fi where the board is listening. It announces
 * a random number and a port, and no name. Used from the main thread only.
 */
class TvBeacon(context: Context) {
    private val nsd = context.applicationContext
        .getSystemService(Context.NSD_SERVICE) as NsdManager?
    private var current: NsdManager.RegistrationListener? = null

    // Without this, Wi-Fi on many devices drops the question a phone asks
    // everyone on the network. It is held only while the board is listening.
    private val hearing = (context.applicationContext
        .getSystemService(Context.WIFI_SERVICE) as WifiManager?)
        ?.createMulticastLock("goals-on-glass")
        ?.apply { setReferenceCounted(false) }

    fun announce(name: String, port: Int): Boolean {
        withdraw()
        val manager = nsd ?: return false
        val service = NsdServiceInfo().apply {
            serviceName = name
            serviceType = "_goalsonglass._tcp"
            this.port = port
        }
        val listener = Listener()
        return try {
            manager.registerService(service, NsdManager.PROTOCOL_DNS_SD, listener)
            current = listener
            hear(true)
            true
        } catch (_: RuntimeException) {
            // Phones still find the TV at the address they used last.
            false
        }
    }

    fun withdraw() {
        val listener = current ?: return
        current = null
        hear(false)
        try {
            nsd?.unregisterService(listener)
        } catch (_: RuntimeException) {
            // Android had already dropped it.
        }
    }

    private fun hear(on: Boolean) {
        try {
            if (on) hearing?.acquire() else hearing?.release()
        } catch (_: RuntimeException) {
            // Ethernet and many TVs do not need it.
        }
    }

    // A failed announcement needs no answer: the app works without it.
    private class Listener : NsdManager.RegistrationListener {
        override fun onServiceRegistered(info: NsdServiceInfo) {}
        override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) {}
        override fun onServiceUnregistered(info: NsdServiceInfo) {}
        override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {}
    }
}
