package jp.hiroaki.bdbridge.helper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The count by input that the screen's list of inputs shows (InputTally). */
class InputTallyTest {
    private val terr = "com.sony.dtv.tvinput.tuner/.JpTerrTunerInputService"
    private val app = "com.example.streaming/.ChannelInputService"

    @Test
    fun channelsAreCountedByTheirInputAndByWhatTheirNetworkIdsSay() {
        val tally = InputTally()
        tally.channel(1, terr, 0x7880)
        tally.channel(2, terr, 0x7FE8)
        tally.channel(3, app, null)
        tally.channel(4, app, 0)
        tally.channel(5, app, 0x0001)
        val rows = tally.rows()
        assertEquals(setOf(terr, app), rows.keys)
        assertEquals(2, rows.getValue(terr).channels)
        assertEquals(mapOf("td" to 2), rows.getValue(terr).networks)
        assertEquals(3, rows.getValue(app).channels)
        assertEquals(mapOf(InputRows.NONE to 2, "${InputRows.OTHER}1" to 1), rows.getValue(app).networks)
    }

    @Test
    fun programmesAreCountedByTheirChannelsInput() {
        val tally = InputTally()
        tally.channel(1, terr, 0x7880)
        tally.channel(2, app, null)
        repeat(3) { tally.program(1) }
        tally.program(2)
        val rows = tally.rows()
        assertEquals(3, rows.getValue(terr).programs)
        assertEquals(1, rows.getValue(app).programs)
    }

    @Test
    fun aProgrammeOfAChannelTheStoreDidNotShowIsNotCounted() {
        val tally = InputTally()
        tally.channel(1, terr, 0x7880)
        tally.program(99)
        assertEquals(0, tally.rows().getValue(terr).programs)
    }

    @Test
    fun anInputWithNoChannelsIsNotListed() {
        val tally = InputTally()
        tally.program(1)
        assertTrue(tally.rows().isEmpty())
    }
}
