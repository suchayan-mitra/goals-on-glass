// Goals on Glass · SPDX-License-Identifier: Apache-2.0
package org.goalsonglass.app

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState
import com.google.mlkit.common.MlKit
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScanner
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.plugin.common.MethodChannel

/**
 * One scan with Google Play Services, on a phone. The camera belongs to Play
 * Services, so this app never asks for it. The code is a pairing secret: never
 * log it, nor an error that could carry it.
 */
class BoardScanner(private val activity: Activity) {
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var installing: InstallStatusListener? = null

    fun scan(result: MethodChannel.Result) {
        val ready = pending == null && GoogleApiAvailability.getInstance()
            .isGooglePlayServicesAvailable(activity) == ConnectionResult.SUCCESS
        if (!ready) {
            result.error("unavailable", null, null)
            return
        }
        pending = result
        try {
            if (!started) MlKit.initialize(activity.applicationContext)
            started = true
            val options = GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
            prepare(GmsBarcodeScanning.getClient(activity, options))
        } catch (_: RuntimeException) {
            fail("unavailable")
        }
    }

    // Play Services downloads the scanner once. An app that was not installed
    // from the Play Store gets it on the first scan.
    private fun prepare(scanner: GmsBarcodeScanner) {
        val modules = ModuleInstall.getClient(activity)
        val listener = InstallStatusListener { update ->
            when (update.installState) {
                InstallState.STATE_COMPLETED -> if (settled()) open(scanner)
                InstallState.STATE_FAILED, InstallState.STATE_CANCELED ->
                    if (settled()) fail("unavailable")
            }
        }
        installing = listener
        main.postDelayed({ if (installing === listener && settled()) fail("unavailable") }, 60_000)
        modules.installModules(
            ModuleInstallRequest.newBuilder().addApi(scanner).setListener(listener).build()
        ).addOnSuccessListener {
            if (it.areModulesAlreadyInstalled() && settled()) open(scanner)
        }.addOnFailureListener { if (settled()) fail("unavailable") }
    }

    /** True once per download: whichever answer comes first counts. */
    private fun settled(): Boolean {
        val listener = installing ?: return false
        installing = null
        main.removeCallbacksAndMessages(null)
        ModuleInstall.getClient(activity).unregisterListener(listener)
        return true
    }

    private fun open(scanner: GmsBarcodeScanner) {
        if (activity.isFinishing || activity.isDestroyed) {
            fail("unavailable")
            return
        }
        scanner.startScan()
            .addOnSuccessListener { finish(it.rawValue) }
            .addOnCanceledListener { finish(null) }
            .addOnFailureListener {
                when ((it as? MlKitException)?.errorCode) {
                    MlKitException.CODE_SCANNER_CANCELLED -> finish(null)
                    MlKitException.CODE_SCANNER_CAMERA_PERMISSION_NOT_GRANTED -> fail("denied")
                    else -> fail("unavailable")
                }
            }
    }

    private fun finish(text: String?) {
        pending?.success(text)
        pending = null
    }

    private fun fail(code: String) {
        pending?.error(code, null, null)
        pending = null
    }

    fun close() {
        settled()
        pending = null
    }

    private companion object {
        // Once per process. The manifest keeps the library from starting itself.
        var started = false
    }
}
