// SPDX-License-Identifier: Apache-2.0
package org.goalsonglass.app

import android.util.Base64
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * The TV's own certificate. A paired phone compares its fingerprint, so nobody
 * needs to sign it and the dates and name in it carry no meaning. Android has no
 * public API that writes one, and this app adds no library for it, so the few
 * fixed fields are written here.
 */
object TvIdentity {
    private const val SEQUENCE = 0x30
    private const val SET = 0x31
    private const val INTEGER = 0x02
    private const val BIT_STRING = 0x03
    private const val UTF8 = 0x0c
    private const val UTC_TIME = 0x17
    private const val LONG_TIME = 0x18
    private const val VERSION = 0xa0

    // The object identifiers for commonName and ecdsa-with-SHA256.
    private val commonName = bytes(0x06, 0x03, 0x55, 0x04, 0x03)
    private val ecdsaSha256 =
        bytes(0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02)

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    private fun field(tag: Int, vararg parts: ByteArray): ByteArray {
        val value = parts.fold(ByteArray(0)) { all, part -> all + part }
        val size = value.size
        val header = when {
            size < 0x80 -> bytes(tag, size)
            size < 0x100 -> bytes(tag, 0x81, size)
            else -> bytes(tag, 0x82, size shr 8, size and 0xff)
        }
        return header + value
    }

    private fun pem(label: String, der: ByteArray): String {
        val lines = Base64.encodeToString(der, Base64.NO_WRAP).chunked(64)
        return "-----BEGIN $label-----\n${lines.joinToString("\n")}\n-----END $label-----\n"
    }

    fun make(): Map<String, String> {
        val pair = KeyPairGenerator.getInstance("EC").run {
            initialize(ECGenParameterSpec("secp256r1"))
            generateKeyPair()
        }
        val algorithm = field(SEQUENCE, ecdsaSha256)
        val name = field(
            SEQUENCE,
            field(SET, field(SEQUENCE, commonName, field(UTF8, "Goals on Glass".toByteArray()))),
        )
        // The clock on a TV can be years out, so the certificate is always valid.
        val dates = field(
            SEQUENCE,
            field(UTC_TIME, "200101000000Z".toByteArray()),
            field(LONG_TIME, "99991231235959Z".toByteArray()),
        )
        val serial = BigInteger(127, SecureRandom()).setBit(0).toByteArray()
        val body = field(
            SEQUENCE,
            field(VERSION, field(INTEGER, bytes(2))),
            field(INTEGER, serial),
            algorithm,
            name,
            dates,
            name,
            pair.public.encoded,
        )
        val signature = Signature.getInstance("SHA256withECDSA").run {
            initSign(pair.private)
            update(body)
            sign()
        }
        val certificate = field(SEQUENCE, body, algorithm, field(BIT_STRING, bytes(0), signature))
        return mapOf(
            "certificate" to pem("CERTIFICATE", certificate),
            "key" to pem("PRIVATE KEY", pair.private.encoded),
        )
    }
}
