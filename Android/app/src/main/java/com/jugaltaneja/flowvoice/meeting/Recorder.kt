package com.jugaltaneja.flowvoice.meeting

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.PowerManager
import android.os.StatFs
import com.jugaltaneja.flowvoice.FlowVoice
import com.jugaltaneja.flowvoice.data.Highlight
import com.jugaltaneja.flowvoice.data.Meeting
import com.jugaltaneja.flowvoice.data.MeetingState
import com.jugaltaneja.flowvoice.data.Minutes
import com.jugaltaneja.flowvoice.dictation.DictationState
import com.jugaltaneja.flowvoice.speech.Problem
import com.jugaltaneja.flowvoice.speech.Wav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

/**
 * Records a meeting straight to a file, so a long one never sits in memory. MeetingService keeps it going with the screen
 * off or FlowVoice closed. Android gives an app only what the phone's own microphone hears: the other people in a call on
 * this same phone are never recorded, and during a phone call the microphone is silent.
 */
class Recorder(private val app: FlowVoice) {
    data class Live(val id: String, val title: String, val seconds: Int = 0, val level: Float = 0f, val blocked: Boolean = false, val marks: Int = 0)

    private val now = MutableStateFlow<Live?>(null)
    val live: StateFlow<Live?> = now
    val busy: Boolean get() = now.value != null
    @Volatile private var running = false
    private var thread: Thread? = null

    /** Starts from an open screen only: Android refuses a microphone service to an app in the background. Returns what is wrong, or null. */
    suspend fun start(title: String? = null): String? {
        if (busy) return "A meeting is already being recorded"
        if (app.dictations.state.value != DictationState.Idle) return "Finish the dictation first"
        if (app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return "Allow the microphone first"
        if (StatFs(app.noBackupFilesDir.path).availableBytes < 200_000_000) return "This phone has less than 200 MB free. Make some room first"
        val meeting = Meeting(title = title ?: untitled(), state = MeetingState.Recording, named = title != null).let { it.copy(audio = it.id + ".aac") }
        now.value = Live(meeting.id, meeting.title)
        val record: AudioRecord
        val writer: SoundWriter
        try {
            app.library.save(meeting, Minutes(meeting.title, language = app.settings.value.language.iphone))
            MeetingService.record(app)
            record = open()
            writer = try { withContext(Dispatchers.IO) { SoundWriter(app.library.sound(meeting.audio!!)) } } catch (e: Problem) { record.release(); throw e }
        } catch (e: Exception) {
            app.library.deleteMeeting(meeting.id)
            now.value = null
            return (e as? Problem)?.message ?: "Android did not let FlowVoice record now"
        }
        running = true
        thread = Thread({ listen(meeting.id, record, writer) }, "FlowVoice meeting").apply { start() }
        return null
    }

    @SuppressLint("MissingPermission") // Checked in start.
    private fun open(): AudioRecord {
        val least = AudioRecord.getMinBufferSize(Wav.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val record = AudioRecord(MediaRecorder.AudioSource.MIC, Wav.RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(least, 4 * Wav.BYTES_PER_SECOND))
        if (record.state == AudioRecord.STATE_INITIALIZED) record.startRecording()
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) { record.release(); throw Problem("The microphone could not be started") }
        return record
    }

    private fun listen(id: String, record: AudioRecord, writer: SoundWriter) {
        val awake = app.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FlowVoice:meeting")
        awake.acquire(LIMIT * 1000L + 60_000)
        val piece = ByteArray(Wav.BYTES_PER_SECOND / 5)
        var bytes = 0L
        var problem: String? = null
        try {
            while (running && bytes < LIMIT.toLong() * Wav.BYTES_PER_SECOND) {
                val n = record.read(piece, 0, piece.size)
                if (n <= 0) { problem = "The microphone stopped"; break }
                writer.write(piece, n)
                bytes += n
                val loud = peak(piece, n)
                val blocked = record.activeRecordingConfiguration?.isClientSilenced == true
                now.update { it?.copy(seconds = (bytes / Wav.BYTES_PER_SECOND).toInt(), level = loud, blocked = blocked) }
            }
        } catch (e: IOException) { problem = "The phone ran out of room" } catch (e: IllegalStateException) { problem = "The recording stopped" } finally {
            runCatching { record.stop() }; record.release()
            runCatching { writer.close() }
            awake.release()
            running = false
        }
        app.scope.launch {
            val seconds = bytes.toDouble() / Wav.BYTES_PER_SECOND
            if (seconds < 1) app.library.deleteMeeting(id)
            else app.library.change(id) { m, minutes -> m.copy(state = MeetingState.Waiting, problem = problem) to minutes.copy(seconds = seconds) }
            // In this order, so that the service always has something to show and is not stopped in between.
            app.transcripts.go()
            now.value = null
        }
    }

    fun stop() { running = false }

    /** Marks this moment, to find it again later. */
    fun mark() {
        val at = now.value ?: return
        now.update { it?.copy(marks = it.marks + 1) }
        app.scope.launch { app.library.change(at.id) { m, minutes -> m to minutes.copy(highlights = minutes.highlights + Highlight(at = at.seconds.toDouble(), note = "Marked moment")) } }
    }

    private fun peak(pcm: ByteArray, size: Int): Float {
        val samples = ByteBuffer.wrap(pcm, 0, size).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        var peak = 0
        while (samples.hasRemaining()) peak = maxOf(peak, abs(samples.get().toInt()))
        return (peak / 12_000f).coerceIn(0f, 1f)
    }

    companion object {
        /** Eight hours. */
        private const val LIMIT = 8 * 3600
        const val UNTITLED = "Meeting · "
        fun untitled(at: Long = System.currentTimeMillis()): String = UNTITLED + SimpleDateFormat("d MMM, h:mm a", Locale.ENGLISH).format(Date(at))
    }
}
