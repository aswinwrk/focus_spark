package com.focusspark.focus_spark

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import com.google.android.gms.games.PlayGamesSdk
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.*

class MainActivity : FlutterActivity() {

    companion object {
        private const val CHANNEL = "com.focusspark.focus_spark/audio"
        private const val PLAY_GAMES_CHANNEL = "com.focusspark.focus_spark/play_games"
        private const val SAMPLE_RATE = 44100
        private const val CHUNK_SIZE = 2048
    }

    @Volatile
    private var ambientMediaPlayer: MediaPlayer? = null
    @Volatile
    private var currentAmbientVolume = 0.35f
    private val ambientLock = Any()
    @Volatile
    private var isPlayGamesInitialized = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "playTone" -> {
                    val frequency = (call.argument<Any>("frequency") as? Number)?.toDouble() ?: 440.0
                    val duration  = (call.argument<Any>("duration")  as? Number)?.toDouble() ?: 0.2
                    val volume    = (call.argument<Any>("volume")    as? Number)?.toDouble() ?: 0.28
                    Thread {
                        playTone(frequency, duration, volume)
                    }.apply {
                        isDaemon = true
                        start()
                    }
                    result.success(null)
                }
                "startAmbientMusic" -> {
                    startNativeAmbientMusic()
                    result.success(null)
                }
                "stopAmbientMusic" -> {
                    stopNativeAmbientMusic()
                    result.success(null)
                }
                "setAmbientVolume" -> {
                    val volume = (call.argument<Any>("volume") as? Number)?.toFloat() ?: 0.50f
                    setNativeAmbientVolume(volume)
                    result.success(null)
                }
                "vibrate" -> {
                    val durationMs = (call.argument<Any>("durationMs") as? Number)?.toLong() ?: 40L
                    triggerNativeVibration(durationMs)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLAY_GAMES_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "initPlayGames" -> {
                    ensurePlayGamesInitialized()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ensurePlayGamesInitialized() {
        if (isPlayGamesInitialized) return
        try {
            PlayGamesSdk.initialize(this)

            // PlayGamesInitProvider is disabled on startup to avoid offline/account popups.
            // Sync current resumed Activity into Play Games SDK's lifecycle tracker so
            // interactive sign-in opened from Leaderboard can launch its UI cleanly.
            try {
                val zzfClass = Class.forName("com.google.android.gms.games.internal.zzf")
                val zzaMethod = zzfClass.getMethod("zza", android.app.Application::class.java)
                val zzfInstance = zzaMethod.invoke(null, application)
                if (zzfInstance != null) {
                    for (field in zzfClass.declaredFields) {
                        if (android.app.Application.ActivityLifecycleCallbacks::class.java.isAssignableFrom(field.type)) {
                            field.isAccessible = true
                            val callbacks = field.get(zzfInstance) as? android.app.Application.ActivityLifecycleCallbacks
                            callbacks?.onActivityStarted(this)
                            callbacks?.onActivityResumed(this)
                            break
                        }
                    }
                }
            } catch (e: Exception) {
                android.util.Log.w("FocusSpark", "PlayGames activity lifecycle sync note: ${e.message}")
            }

            isPlayGamesInitialized = true
        } catch (e: Exception) {
            android.util.Log.e("FocusSpark", "PlayGamesSdk lazy init error: ${e.message}")
        }
    }

    override fun onPause() {
        stopNativeAmbientMusic()
        super.onPause()
    }

    override fun onDestroy() {
        stopNativeAmbientMusic()
        super.onDestroy()
    }

    private fun triggerNativeVibration(durationMs: Long) {
        try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vibratorManager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vibratorManager.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }

            if (!vibrator.hasVibrator()) return

            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = VibrationEffect.createOneShot(durationMs, 255)
                vibrator.vibrate(effect, audioAttributes)
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(durationMs)
            }
        } catch (e: Exception) {
            android.util.Log.e("FocusSpark", "Native vibration error: ${e.message}")
        }
    }

    private fun stopNativeAmbientMusic() {
        synchronized(ambientLock) {
            try {
                ambientMediaPlayer?.let { player ->
                    if (player.isPlaying) {
                        player.stop()
                    }
                    player.release()
                }
            } catch (e: Exception) {
                android.util.Log.e("FocusSpark", "Error stopping native ambient music: ${e.message}")
            } finally {
                ambientMediaPlayer = null
            }
        }
    }

    private fun setNativeAmbientVolume(volume: Float) {
        synchronized(ambientLock) {
            currentAmbientVolume = volume.coerceIn(0.0f, 1.0f)
            try {
                ambientMediaPlayer?.setVolume(currentAmbientVolume, currentAmbientVolume)
            } catch (e: Exception) {
                android.util.Log.e("FocusSpark", "Error setting ambient volume: ${e.message}")
            }
        }
    }

    private fun startNativeAmbientMusic() {
        stopNativeAmbientMusic()
        synchronized(ambientLock) {
            try {
                val player = MediaPlayer.create(this, R.raw.brain_reboot_music)
                if (player != null) {
                    player.setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_GAME)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build()
                    )
                    player.isLooping = true
                    player.setVolume(currentAmbientVolume, currentAmbientVolume)
                    player.start()
                    ambientMediaPlayer = player
                } else {
                    android.util.Log.e("FocusSpark", "Failed to load R.raw.brain_reboot_music")
                }
            } catch (e: Exception) {
                android.util.Log.e("FocusSpark", "Error starting native ambient music: ${e.message}")
            }
        }
    }

    private fun playTone(frequency: Double, durationSeconds: Double, volume: Double = 0.28) {
        val safeDuration  = durationSeconds.coerceAtLeast(0.08)
        val safeVolume    = volume.coerceIn(0.0, 0.85)
        val numSamples    = (SAMPLE_RATE * safeDuration).toInt().coerceAtLeast(1)
        val attackSamples = (SAMPLE_RATE * 0.012).toInt().coerceAtLeast(1) // 12 ms gentle attack
        val tailSamples   = (SAMPLE_RATE * 0.030).toInt().coerceAtLeast(1) // 30 ms smooth release
        val buffer        = ShortArray(numSamples)
        val amplitude     = Short.MAX_VALUE * safeVolume                   // Balanced non-harsh volume

        for (i in 0 until numSamples) {
            val t = i.toDouble() / SAMPLE_RATE
            val phase = 2.0 * PI * frequency * t

            // Warm acoustic marimba / kalimba timbre:
            // Silky sine fundamental + subtle 2nd harmonic warmth only in the initial transient
            val fundamental = sin(phase)
            val warmOvertone = 0.14 * exp(-12.0 * t) * sin(2.0 * phase)
            val sig = fundamental + warmOvertone

            // Natural organic pluck decay instead of a flat electronic beep
            val progress = i.toDouble() / numSamples.toDouble()
            val organicDecay = exp(-3.2 * progress)

            val fadeIn = if (i < attackSamples) {
                0.5 * (1.0 - cos(PI * i / attackSamples))
            } else 1.0

            val fadeOut = if (i >= numSamples - tailSamples) {
                0.5 * (1.0 - cos(PI * (numSamples - i) / tailSamples))
            } else 1.0

            val sample = (amplitude * sig * organicDecay * fadeIn * fadeOut).toInt()
            buffer[i] = sample.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
        }

        val minBufSize = AudioTrack.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        val bufSizeBytes = (numSamples * 2).coerceAtLeast(minBufSize)

        val audioTrack = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build()
            )
            .setBufferSizeInBytes(bufSizeBytes)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()

        try {
            audioTrack.write(buffer, 0, numSamples)
            audioTrack.play()
            val playbackMs = (safeDuration * 1000).toLong() + 25L
            Thread.sleep(playbackMs)
        } finally {
            try {
                audioTrack.stop()
                audioTrack.release()
            } catch (_: Exception) {}
        }
    }
}
