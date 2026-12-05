package jp.hiroaki.bdbridge

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import jp.hiroaki.bdbridge.bridge.KeptSealer
import java.security.KeyStore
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
 * Every failure is an empty answer, which the model takes as nothing kept: a Keystore that cannot be reached, a key it
 * has lost (the device's lock screen reset on some makers' devices), a file sealed with another key or never sealed.
 * The device registers again, with the PIN once, as a new device would.
 */
object KeystoreSealer : KeptSealer {
    private const val KEYSTORE = "AndroidKeyStore"
    private const val ALIAS = "recbridge-kept"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128

    override fun seal(text: String): Optional<String> = try {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        // The Keystore chooses the IV: a key made for it does not take one from the caller.
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val sealed = cipher.iv + cipher.doFinal(text.toByteArray(Charsets.UTF_8))
        Optional.of(Base64.encodeToString(sealed, Base64.NO_WRAP))
    } catch (e: Exception) {
        Optional.empty()
    }

    override fun open(sealed: String): Optional<String> = try {
        val bytes = Base64.decode(sealed, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, bytes, 0, IV_BYTES))
        Optional.of(String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES), Charsets.UTF_8))
    } catch (e: Exception) {
        Optional.empty()
    }

    /** The key, made the first time it is asked for. Made once: the app and its overnight worker share the process. */
    @Synchronized
    private fun key(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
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
