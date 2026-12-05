package jp.hiroaki.bdbridge

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import jp.hiroaki.bdbridge.bridge.KeptSealer
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.UnrecoverableKeyException
import java.util.Optional
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Seals the files the model keeps in the folder that stays on the device -- the television's registration and the
 * helper's token (`Kept.swift` in core) -- with an AES key the Android Keystore makes and keeps, and never lets out of
 * the device: what the iOS app's Keychain items are sealed with on an iPhone. AES-GCM, so that a file changed since it
 * was sealed does not open. A sealed text is the IV the cipher chose and the ciphertext with its tag, in Base64.
 *
 * Every failure is an empty answer, which the model takes as nothing kept, and its kind is logged: a Keystore that
 * cannot be reached, a file sealed with another key or never sealed. The device then registers again, with the PIN
 * once, as a new device would.
 *
 * Only a seal makes the key. An open finds none and opens nothing: told once that there is no key while there is one,
 * an open that made a key would put a new one in its place, and every file kept would be lost for good. A key the
 * Keystore holds and cannot use (one it can no longer recover, or one invalidated) is made again by the seal that
 * meets it, once: nothing sealed with it opens any more, and without a new one no registration could ever be kept.
 */
object KeystoreSealer : KeptSealer {
    private const val TAG = "KeptSealer"
    private const val KEYSTORE = "AndroidKeyStore"
    private const val ALIAS = "recbridge-kept"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128

    override fun seal(text: String): Optional<String> = try {
        Optional.of(sealWith(key(), text))
    } catch (e: Exception) {
        if (e !is InvalidKeyException && e !is UnrecoverableKeyException) failed("seal", e)
        else try {
            Log.w(TAG, "seal: ${e.javaClass.simpleName}; the key is made again")
            Optional.of(sealWith(keyMadeAgain(), text))
        } catch (again: Exception) {
            failed("seal", again)
        }
    }

    override fun open(sealed: String): Optional<String> = try {
        val key = store().getKey(ALIAS, null) as? SecretKey
        if (key == null) Optional.empty() else {
            val bytes = Base64.decode(sealed, Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, bytes, 0, IV_BYTES))
            Optional.of(String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES), Charsets.UTF_8))
        }
    } catch (e: Exception) {
        failed("open", e)
    }

    private fun sealWith(key: SecretKey, text: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        // The Keystore chooses the IV: a key made for it does not take one from the caller.
        cipher.init(Cipher.ENCRYPT_MODE, key)
        return Base64.encodeToString(cipher.iv + cipher.doFinal(text.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    /** The kind of what failed, never its text: nothing kept is ever in a log. */
    private fun failed(what: String, e: Exception): Optional<String> {
        Log.w(TAG, "$what: ${e.javaClass.simpleName}")
        return Optional.empty()
    }

    private fun store(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    /** The key, made the first time a seal asks for it. Made once: the app and its overnight worker share the process. */
    @Synchronized
    private fun key(): SecretKey = store().getKey(ALIAS, null) as? SecretKey ?: make()

    /** The key the Keystore holds and cannot use, taken away and made again. */
    @Synchronized
    private fun keyMadeAgain(): SecretKey {
        store().deleteEntry(ALIAS)
        return make()
    }

    private fun make(): SecretKey {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build())
        return generator.generateKey()
    }
}
