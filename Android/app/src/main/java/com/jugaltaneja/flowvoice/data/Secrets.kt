package com.jugaltaneja.flowvoice.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** API keys, encrypted with a key that never leaves the phone's Android Keystore. */
class Secrets(context: Context) {
    enum class Name { ElevenLabs, OpenAI, Groq }

    private val file = context.getSharedPreferences("secrets", Context.MODE_PRIVATE)

    fun get(name: Name): String {
        val saved = file.getString(name.name, null) ?: return ""
        return runCatching {
            val bytes = Base64.decode(saved, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(FORM)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV))
            cipher.updateAAD(name.name.toByteArray())
            String(cipher.doFinal(bytes, IV, bytes.size - IV))
        }.getOrDefault("") // The Keystore was reset, so the key has to be entered again.
    }

    fun put(name: Name, value: String) {
        val text = value.trim()
        if (text.isEmpty()) { file.edit().remove(name.name).apply(); return }
        val cipher = Cipher.getInstance(FORM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(name.name.toByteArray())
        val sealed = cipher.iv + cipher.doFinal(text.toByteArray())
        file.edit().putString(name.name, Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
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
