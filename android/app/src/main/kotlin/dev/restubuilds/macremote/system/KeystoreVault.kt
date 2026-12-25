package dev.restubuilds.macremote.system

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import dev.restubuilds.macremote.storage.Vault
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** A file encrypted with a key that never leaves the phone's Android Keystore. */
class KeystoreVault(context: Context) : Vault {
    private val file = AtomicFile(File(context.noBackupFilesDir, "computers"))

    override fun read(): ByteArray? = attempt {
        val data = file.readFully()
        if (data.size <= IV_LENGTH) return@attempt null
        val key = existingKey() ?: return@attempt null
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, data, 0, IV_LENGTH))
        cipher.doFinal(data, IV_LENGTH, data.size - IV_LENGTH)
    }

    override fun write(data: ByteArray): Boolean = attempt {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        // The Keystore picks a new random IV each time.
        cipher.init(Cipher.ENCRYPT_MODE, existingKey() ?: newKey())
        check(cipher.iv.size == IV_LENGTH)
        val encrypted = cipher.iv + cipher.doFinal(data)
        val stream = file.startWrite()
        try {
            stream.write(encrypted)
            file.finishWrite(stream)
        } catch (error: IOException) {
            file.failWrite(stream)
            throw error
        }
        true
    } ?: false

    override fun clear() {
        file.delete()
        attempt { keyStore().deleteEntry(ALIAS) }
    }

    private fun keyStore() = KeyStore.getInstance(PROVIDER).apply { load(null) }

    private fun existingKey() = keyStore().getKey(ALIAS, null) as? SecretKey

    private fun newKey(): SecretKey {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    /** The Keystore of some phones fails now and then, so a failure gets a second try. */
    private fun <T> attempt(block: () -> T?): T? {
        repeat(2) {
            try {
                return block()
            } catch (_: IOException) {
            } catch (_: GeneralSecurityException) {
            } catch (_: RuntimeException) {
                // Keystore errors also come as ProviderException and IllegalStateException.
            }
        }
        return null
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "computers"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_LENGTH = 12
        const val TAG_BITS = 128
    }
}
