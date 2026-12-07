package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Test

/** The reading of the tuner's `internal_provider_data` (MsgPack). */
class MsgPackTest {
    private fun bytes(vararg b: Int) = ByteArray(b.size) { b[it].toByte() }

    @Test
    fun theTunersShapeIsReadWhole() {
        // 4, event 0x1234, 0, 3, -1, [two sibling services], [their events], ""
        val data = bytes(
            0x04, 0xcd, 0x12, 0x34, 0x00, 0x03, 0xff,
            0x92, 0xcd, 0x01, 0x00, 0xcd, 0x01, 0x01,
            0x92, 0xcd, 0x20, 0x00, 0xcd, 0x20, 0x01,
            0xa0)
        assertEquals(listOf(4, 0x1234, 0, 3, -1, listOf(0x100, 0x101), listOf(0x2000, 0x2001), ""), MsgPack.decode(data))
    }

    @Test
    fun eachTypeSeenThereIsRead() {
        assertEquals(listOf(null, false, true), MsgPack.decode(bytes(0xc0, 0xc2, 0xc3)))
        assertEquals(listOf(200), MsgPack.decode(bytes(0xcc, 0xc8)))
        assertEquals(listOf(0xFFFFFFFFL), MsgPack.decode(bytes(0xce, 0xff, 0xff, 0xff, 0xff)))
        assertEquals(listOf(-2, -300, -70000), MsgPack.decode(bytes(0xd0, 0xfe, 0xd1, 0xfe, 0xd4, 0xd2, 0xff, 0xfe, 0xee, 0x90)))
        assertEquals(listOf("番組"), MsgPack.decode(bytes(0xd9, 6, 0xe7, 0x95, 0xaa, 0xe7, 0xb5, 0x84)))
        assertEquals(listOf(listOf(1, 2)), MsgPack.decode(bytes(0xdc, 0x00, 0x02, 0x01, 0x02)))
    }

    @Test
    fun aTypeNotSeenThereEndsTheRead() {
        assertEquals(listOf(1), MsgPack.decode(bytes(0x01, 0xc1, 0x02)))
        assertEquals(listOf(1), MsgPack.decode(bytes(0x01, 0xcb, 0, 0, 0, 0, 0, 0, 0, 0)))
    }

    @Test
    fun aValueCutShortEndsTheReadWithWhatCameBefore() {
        assertEquals(listOf(4), MsgPack.decode(bytes(0x04, 0xcd, 0x12)))
        assertEquals(listOf(4), MsgPack.decode(bytes(0x04, 0x92, 0x01)))
        assertEquals(listOf(4), MsgPack.decode(bytes(0x04, 0xa3, 0x61)))
    }

    @Test
    fun nothingGivesNothing() {
        assertEquals(emptyList<Any?>(), MsgPack.decode(ByteArray(0)))
    }
}
