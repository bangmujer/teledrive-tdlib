package com.bangmujer.teledrive

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Kredensial disimpan terenkripsi AES-GCM dengan kunci di Android Keystore.
 * SharedPreferences hanya berisi ciphertext, bukan nilai asli.
 */
class SecureStore(context: Context) {
    private val prefs = context.getSharedPreferences("teledrive_secure", Context.MODE_PRIVATE)

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    fun set(key: String, value: String) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val combined = iv + encrypted
        prefs.edit()
            .putString(key, Base64.encodeToString(combined, Base64.NO_WRAP))
            .apply()
    }

    fun get(key: String): String? {
        val encoded = prefs.getString(key, null) ?: return null
        return try {
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            val iv = combined.copyOfRange(0, 12)
            val encrypted = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(encrypted), Charsets.UTF_8)
        } catch (e: Exception) {
            null
        }
    }

    fun remove(key: String) {
        prefs.edit().remove(key).apply()
    }

    /** Kunci enkripsi database TDLib: acak 32 byte, dibuat sekali. */
    fun databaseEncryptionKey(): ByteArray {
        get(KEY_DB)?.let { stored ->
            try {
                val decoded = Base64.decode(stored, Base64.NO_WRAP)
                if (decoded.size == 32) return decoded
            } catch (e: Exception) {
                // buat ulang di bawah
            }
        }
        val bytes = ByteArray(32)
        SecureRandom().nextBytes(bytes)
        set(KEY_DB, Base64.encodeToString(bytes, Base64.NO_WRAP))
        return bytes
    }

    companion object {
        private const val ALIAS = "teledrive_master_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val KEY_API_ID = "td_api_id"
        const val KEY_API_HASH = "td_api_hash"
        const val KEY_DB = "td_db_key"
    }
}
