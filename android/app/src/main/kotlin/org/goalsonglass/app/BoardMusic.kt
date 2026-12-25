package org.goalsonglass.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/**
 * Music behind the slideshow. It fades in and out, gives way to other apps,
 * and plays its tracks in turn until it is told to stop.
 *
 * Everything except [playable] belongs to the main thread.
 */
class BoardMusic(private val context: Context) {
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var sources = emptyList<String>()
    private var index = 0
    private var failures = 0
    private var ready = false
    private var readyAt = 0L
    private var wanted = false
    private var focused = false
    private var volume = 1f
    private var gain = 0f
    private var fade: Runnable? = null

    private val focus = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                focused = true
                if (wanted && ready) start()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> hold()
            AudioManager.AUDIOFOCUS_LOSS -> {
                // Another app plays now. Stay silent until the slideshow asks.
                focused = false
                wanted = false
                hold()
            }
        }
    }

    fun play(list: List<String>, level: Float) {
        volume = level.coerceIn(0f, 1f)
        if (list.isEmpty()) return stop()
        cancelFade() // An earlier stop must not end this.
        wanted = true
        if (list != sources || player == null) {
            sources = list
            failures = 0
            gain = 0f
            open(0)
        } else if (ready) {
            start()
        }
    }

    /** Fade out and remember the place. */
    fun pause() {
        wanted = false
        fadeTo(0f, 500) { hold() }
        letGo()
    }

    /** The app is leaving the screen, and may not run long enough to fade. */
    fun pauseNow() {
        wanted = false
        hold()
        letGo()
    }

    fun stop() {
        wanted = false
        fadeTo(0f, 500) { close() }
        letGo()
    }

    fun close() {
        wanted = false
        cancelFade()
        release()
        sources = emptyList()
        letGo()
    }

    private fun letGo() {
        @Suppress("DEPRECATION")
        if (focused) audio.abandonAudioFocus(focus)
        focused = false
    }

    private fun hold() {
        cancelFade()
        gain = 0f
        runCatching { player?.takeIf { ready && it.isPlaying }?.pause() }
    }

    private fun start() {
        val current = player ?: return
        if (!focused) {
            @Suppress("DEPRECATION")
            focused = audio.requestAudioFocus(
                focus, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN
            ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            if (!focused) return
        }
        current.setVolume(gain, gain)
        current.start()
        fadeTo(volume, 1500)
    }

    private fun open(next: Int) {
        release()
        index = next
        val made = MediaPlayer()
        player = made
        made.setOnPreparedListener {
            if (it !== player) return@setOnPreparedListener
            ready = true
            readyAt = SystemClock.elapsedRealtime()
            it.isLooping = sources.size == 1
            if (wanted) start()
        }
        made.setOnCompletionListener {
            if (it !== player) return@setOnCompletionListener
            failures = 0
            open((index + 1) % sources.size)
        }
        made.setOnErrorListener { it, _, _ ->
            if (it === player) skip()
            true
        }
        try {
            load(context, made, sources[next])
            made.prepareAsync()
        } catch (_: Exception) {
            handler.post { if (made === player) skip() }
        }
    }

    /** One bad file must not end the music, nor try for ever. */
    private fun skip() {
        // A fault after hours of music is not a file that cannot be played.
        if (ready && SystemClock.elapsedRealtime() - readyAt > 10_000) failures = 0
        failures++
        if (failures > sources.size) close() else open((index + 1) % sources.size)
    }

    private fun release() {
        ready = false
        player?.release()
        player = null
    }

    private fun cancelFade() {
        fade?.let(handler::removeCallbacks)
        fade = null
    }

    private fun fadeTo(target: Float, millis: Int, done: () -> Unit = {}) {
        cancelFade()
        val steps = millis / STEP
        val from = gain
        var step = 0
        val run = object : Runnable {
            override fun run() {
                step++
                gain = from + (target - from) * step / steps
                runCatching { player?.takeIf { ready }?.setVolume(gain, gain) }
                if (step < steps) {
                    handler.postDelayed(this, STEP.toLong())
                } else {
                    fade = null
                    done()
                }
            }
        }
        fade = run
        handler.post(run)
    }

    companion object {
        private const val STEP = 40

        private fun load(context: Context, player: MediaPlayer, source: String) {
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            val track = when (source) {
                "builtin:first_light" -> R.raw.first_light
                "builtin:still_water" -> R.raw.still_water
                "builtin:evening_glow" -> R.raw.evening_glow
                else -> return player.setDataSource(source)
            }
            context.resources.openRawResourceFd(track).use {
                player.setDataSource(it.fileDescriptor, it.startOffset, it.length)
            }
        }

        /** Whether this device can play a file. Takes a moment: not for the main thread. */
        fun playable(context: Context, path: String): Boolean {
            val player = MediaPlayer()
            return try {
                load(context, player, path)
                player.prepare()
                player.duration >= 1000 && player.trackInfo.any {
                    it.trackType == MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO
                }
            } catch (_: Exception) {
                false
            } finally {
                player.release()
            }
        }
    }
}
