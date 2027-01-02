package com.jugaltaneja.flowvoice.sync

import org.json.JSONObject
import java.security.SecureRandom
import java.text.Normalizer
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** The secret everything is encrypted with. It is kept in the account (SyncEngine.KEY), readable only after signing in, so signing in is all a new device needs. */
object AccountCode {
    private const val LETTERS = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    fun make() = encode(ByteArray(16).also(SecureRandom()::nextBytes))
    fun encode(secret: ByteArray): String {
        val text = StringBuilder()
        var buffer = 0
        var bits = 0
        fun add(value: Int) { if (text.length % 6 == 5) text.append('-'); text.append(LETTERS[value and 31]) }
        for (byte in secret) {
            buffer = (buffer shl 8) or (byte.toInt() and 255)
            bits += 8
            while (bits >= 5) { bits -= 5; add(buffer shr bits); buffer = buffer and ((1 shl bits) - 1) }
        }
        if (bits > 0) add(buffer shl (5 - bits))
        return text.toString()
    }
    fun decode(code: String): ByteArray? {
        val result = ArrayList<Byte>()
        var buffer = 0
        var bits = 0
        var count = 0
        for (raw in code.uppercase()) {
            if (raw == '-' || raw.isWhitespace()) continue
            val value = LETTERS.indexOf(when (raw) { 'O' -> '0'; 'I', 'L' -> '1'; else -> raw })
            if (value < 0) return null
            count++
            buffer = (buffer shl 5) or value
            bits += 5
            if (bits >= 8) { bits -= 8; result += (buffer shr bits).toByte(); buffer = buffer and ((1 shl bits) - 1) }
        }
        return if (count == 26 && result.size == 16 && buffer == 0) result.toByteArray() else null
    }
}

/** Everything is encrypted on the phone with a key made from the account code. The same form as on iPhone and Windows. */
class SyncCipher private constructor(private val owner: String, secret: ByteArray) : Sealing {
    private val items = SecretKeySpec(derive(secret, "items:$owner"), "AES")
    private val names = SecretKeySpec(derive(secret, "names:$owner"), "HmacSHA256")

    /** The same phrase gets the same id on every device, without revealing the phrase. */
    fun name(kind: String, phrase: String): String {
        val plain = Normalizer.normalize(phrase.trim(), Normalizer.Form.NFC).lowercase()
        return kind + "/" + mac(names, "$kind:$plain".toByteArray()).take(16).joinToString("") { "%02x".format(it) }
    }

    override fun seal(id: String, fields: Fields): String {
        val cipher = Cipher.getInstance(FORM)
        val nonce = ByteArray(12).also(random::nextBytes)
        cipher.init(Cipher.ENCRYPT_MODE, items, GCMParameterSpec(128, nonce))
        cipher.updateAAD("$owner\n$id".toByteArray())
        val plain = JSONObject()
        for ((name, value) in fields) plain.put(name, value)
        return Base64.getEncoder().encodeToString(nonce + cipher.doFinal(plain.toString().toByteArray()))
    }

    override fun open(id: String, body: String): Fields {
        val bytes = Base64.getDecoder().decode(body)
        val cipher = Cipher.getInstance(FORM)
        cipher.init(Cipher.DECRYPT_MODE, items, GCMParameterSpec(128, bytes, 0, 12))
        cipher.updateAAD("$owner\n$id".toByteArray())
        val plain = JSONObject(String(cipher.doFinal(bytes, 12, bytes.size - 12)))
        return plain.keys().asSequence().associateWith { plain.getString(it) }
    }

    companion object {
        private const val FORM = "AES/GCM/NoPadding"
        private val random = SecureRandom()
        fun of(code: String, account: String): SyncCipher? = AccountCode.decode(code)?.let { SyncCipher(account.lowercase(), it) }
        private fun mac(key: SecretKeySpec, data: ByteArray) = Mac.getInstance("HmacSHA256").run { init(key); doFinal(data) }
        /** HKDF with SHA-256. One round is enough for 32 bytes. */
        private fun derive(secret: ByteArray, purpose: String): ByteArray {
            val root = mac(SecretKeySpec("FlowVoice sync v1".toByteArray(), "HmacSHA256"), secret)
            return mac(SecretKeySpec(root, "HmacSHA256"), purpose.toByteArray() + 1)
        }
    }
}
