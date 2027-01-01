package com.jugaltaneja.flowvoice

import android.app.Application
import android.content.Context
import com.jugaltaneja.flowvoice.data.Library
import com.jugaltaneja.flowvoice.data.Secrets
import com.jugaltaneja.flowvoice.data.SettingsStore
import com.jugaltaneja.flowvoice.dictation.Dictations
import com.jugaltaneja.flowvoice.speech.ModelStore
import com.jugaltaneja.flowvoice.speech.OfflineSpeech
import com.jugaltaneja.flowvoice.text.WordTable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Everything here is made when it is first used, because the speech process starts this class too. */
class FlowVoice : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val settings by lazy { SettingsStore(this) }
    val secrets by lazy { Secrets(this) }
    val library by lazy { Library(this).also { scope.launch { it.load() } } }
    val models by lazy { ModelStore(this) }
    val offline by lazy { OfflineSpeech(this, scope) }
    val dictations by lazy { Dictations(this) }

    override fun onCreate() {
        super.onCreate()
        WordTable.source = { assets.open("Words.tsv") }
    }

    companion object { fun of(context: Context) = context.applicationContext as FlowVoice }
}
