// Goals on Glass · Suchayan Mitra
// SPDX-License-Identifier: Apache-2.0
package org.goalsonglass.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.service.dreams.DreamService
import android.widget.ImageView
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.concurrent.Executors

/**
 * Opt-in, TV-only Android screensaver. Android owns idle detection and dismissal.
 * Read the TV's local board only. Never start Flutter, sign in or open a network
 * connection in the background. Keep at most one decode in flight.
 */
class PhotoDream : DreamService() {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var picture: ImageView? = null
    private var session = 0
    private val imageKey = Regex("[0-9a-f]{64}")
    private val intervals = setOf(3, 4, 5, 10, 15, 30, 60, 120, 300, 600, 1800)

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isInteractive = false
        isFullscreen = true
        picture = ImageView(this).also {
            it.setBackgroundColor(Color.BLACK)
            setContentView(it)
        }
    }

    override fun onDreamingStarted() {
        super.onDreamingStarted()
        advance(++session, emptySet())
    }

    private data class Frame(val id: String, val bitmap: Bitmap, val fit: Boolean,
                             val seconds: Int, val fade: Boolean, val seen: Set<String>)

    private fun advance(token: Int, seen: Set<String>) {
        if (token != session || picture == null) return
        worker.execute {
            val next = try {
                readNext(seen)
            } catch (_: Exception) {
                null // An absent, unsupported or damaged board must not leak other photos.
            }
            main.post {
                val view = picture
                if (token != session || view == null) {
                    next?.bitmap?.recycle()
                } else if (next == null) {
                    finish()
                } else {
                    view.scaleType = if (next.fit) ImageView.ScaleType.FIT_CENTER
                                     else ImageView.ScaleType.CENTER_CROP
                    view.setImageBitmap(next.bitmap)
                    if (next.fade) {
                        view.alpha = 0.45f
                        view.animate().alpha(1f).setDuration(320).start()
                    }
                    main.postDelayed({ advance(token, next.seen + next.id) },
                                     next.seconds * 1000L)
                }
            }
        }
    }

    // Same local-time windows and inclusive final date as lib/data/board.dart.
    private fun readNext(seen: Set<String>): Frame? {
        val folder = File(filesDir, "display")
        val manifest = File(folder, "board.json")
        if (manifest.length() !in 1L..1048576L) return null
        val board = JSONObject(manifest.readText())
        if (board.getInt("version") != 1) return null
        val items = board.getJSONArray("cards")
        if (items.length() > 150) return null
        val now = Calendar.getInstance()
        val day = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(now.time)
        val period = when (now.get(Calendar.HOUR_OF_DAY)) {
            in 5..11 -> "morning"
            in 12..16 -> "afternoon"
            else -> "evening"
        }
        val filter = board.optString("category")
        val photos = (0 until items.length()).map { items.getJSONObject(it) }.filter {
            imageKey.matches(it.optString("image")) && it.isNull("completed") &&
                it.optString("answer").isBlank() &&
                (filter.isEmpty() || filter == it.optString("category")) &&
                (it.isNull("until") || it.getString("until") >= day) &&
                it.optString("period") in listOf("anytime", period)
        }
        if (photos.isEmpty()) return null
        val ordered = if (board.optBoolean("shuffle")) photos.shuffled() else photos
        val remaining = ordered.filterNot { it.getString("id") in seen }
        for (card in remaining + ordered.filter { it.getString("id") in seen }) {
            val file = File(folder, card.getString("image") + ".png")
            if (file.length() !in 1L..16777216L) continue
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.path, bounds)
            if (bounds.outWidth !in 1..1920 || bounds.outHeight !in 1..1920) continue
            val image = BitmapFactory.decodeFile(file.path) ?: continue
            val duration = card.optInt("seconds", board.optInt("seconds"))
            val id = card.getString("id")
            return Frame(id, image, card.optBoolean("fit"),
                if (duration in intervals) duration else 30, board.optBoolean("fade"),
                if (id in seen) emptySet() else seen)
        }
        return null
    }

    private fun stopSlides() {
        session++
        main.removeCallbacksAndMessages(null)
        picture?.animate()?.cancel()
        picture?.setImageDrawable(null)
    }

    override fun onDreamingStopped() {
        stopSlides()
        super.onDreamingStopped()
    }

    override fun onDetachedFromWindow() {
        stopSlides()
        picture = null
        super.onDetachedFromWindow()
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }
}
