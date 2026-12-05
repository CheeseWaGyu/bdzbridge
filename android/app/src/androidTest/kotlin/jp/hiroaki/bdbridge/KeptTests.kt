package jp.hiroaki.bdbridge

import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The sealer of the kept files over the device's Keystore (Kept.kt): what it seals opens to what was sealed, is not on
 * file as it was given, differs each time for the same text, and opens to nothing once changed, or when it was never
 * sealed. The Swift side's rules over it -- nothing written unsealed, nothing read that does not open -- are tried on
 * the Mac (core's AndroidBridgeTests).
 */
@RunWith(AndroidJUnit4::class)
class KeptTests {
    private val text = """{"clientID":"RecBridge:kept","cookie":"cookie-kept"}"""

    @Test
    fun whatIsSealedOpensToWhatWasSealedAndIsNotOnFileAsItWasGiven() {
        val sealed = KeystoreSealer.seal(text).get()
        val raw = String(Base64.decode(sealed, Base64.NO_WRAP), Charsets.ISO_8859_1)
        assertFalse("the text is in what was sealed", raw.contains("cookie-kept"))
        assertEquals(text, KeystoreSealer.open(sealed).get())
    }

    @Test
    fun theSameTextIsSealedDifferentlyEachTime() {
        val first = KeystoreSealer.seal(text).get()
        val second = KeystoreSealer.seal(text).get()
        assertNotEquals("the same IV twice", first, second)
        assertEquals(text, KeystoreSealer.open(first).get())
        assertEquals(text, KeystoreSealer.open(second).get())
    }

    @Test
    fun aSealedTextChangedSinceDoesNotOpen() {
        val bytes = Base64.decode(KeystoreSealer.seal(text).get(), Base64.NO_WRAP)
        bytes[bytes.size - 1] = (bytes[bytes.size - 1].toInt() xor 1).toByte()
        assertTrue(KeystoreSealer.open(Base64.encodeToString(bytes, Base64.NO_WRAP)).isEmpty)
    }

    @Test
    fun whatWasNeverSealedDoesNotOpen() {
        assertTrue("an unsealed registration opened", KeystoreSealer.open(text).isEmpty)
        assertTrue("Base64 that was never sealed opened",
                   KeystoreSealer.open(Base64.encodeToString(ByteArray(40), Base64.NO_WRAP)).isEmpty)
        assertTrue(KeystoreSealer.open("").isEmpty)
    }
}
