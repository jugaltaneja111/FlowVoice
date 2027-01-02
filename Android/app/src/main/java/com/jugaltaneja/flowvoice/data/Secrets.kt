package com.jugaltaneja.flowvoice.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** API keys and the account sign-in, encrypted with a key that never leaves the phone's Android Keystore. */
class Secrets(context: Context, file: String = "secrets") {
    /** Session is the sign-in to the person's FlowVoice account, Verifier proves that a sign-in began here, and AccountCode decrypts synced items. */
    enum class Name { ElevenLabs, OpenAI, Groq, Custom, Session, Verifier, AccountCode }

    private val file = context.getSharedPreferences(file, Context.MODE_PRIVATE)

    private val count = MutableStateFlow(0)
    /** Goes up after every change, so that sync can follow. */
    val changes: StateFlow<Int> = count

    /** Empty when there is none, or when the Keystore was reset and it has to be entered again. */
    fun get(name: Name): String = runCatching { read(name) }.getOrDefault("")

    /** Throws when a saved value cannot be opened, so that sync never takes it for a key the person removed. */
    fun read(name: Name): String {
        val saved = file.getString(name.name, null) ?: return ""
        val bytes = Base64.decode(saved, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(FORM)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV))
        cipher.updateAAD(name.name.toByteArray())
        return String(cipher.doFinal(bytes, IV, bytes.size - IV))
    }

    fun put(name: Name, value: String) {
        val text = value.trim()
        if (text.isEmpty()) { if (file.contains(name.name)) { file.edit().remove(name.name).apply(); count.update { it + 1 } }; return }
        val cipher = Cipher.getInstance(FORM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(name.name.toByteArray())
        val sealed = cipher.iv + cipher.doFinal(text.toByteArray())
        file.edit().putString(name.name, Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
        count.update { it + 1 }
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            generateKey()
        }
    }

    private companion object {
        const val ALIAS = "flowvoice.keys"
        const val FORM = "AES/GCM/NoPadding"
        const val IV = 12
    }
}
