package jp.hiroaki.bdbridge.helper

import jp.hiroaki.bdbridge.helper.Freshness.Companion.MAX_WAIT_MS
import jp.hiroaki.bdbridge.helper.Freshness.Companion.QUIET_MS
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When the copies are made again (Freshness): the rule HelperService's tick asks before each rebuild. */
class FreshnessTest {
    private val minute = 60 * 1000L

    @Test
    fun aTelevisionWithNoCopyYetIsDueAtOnce() {
        assertTrue(Freshness().isDue(0, hasCopy = false))
    }

    @Test
    fun copiesWithNothingChangedSinceAreNotDue() {
        val f = Freshness().apply { lastWrite = 0 }
        assertFalse(f.isDue(10 * MAX_WAIT_MS, hasCopy = true))
    }

    @Test
    fun aChangeIsDueOnceTheStoreHasBeenQuietForTenMinutes() {
        val f = Freshness()
        f.noteChange(0)
        assertFalse(f.isDue(QUIET_MS - 1, hasCopy = true))
        assertTrue(f.isDue(QUIET_MS, hasCopy = true))
    }

    @Test
    fun aStoreThatKeepsChangingIsDueAnHourAfterItsFirstChange() {
        val f = Freshness()
        var now = 0L
        while (now < MAX_WAIT_MS) {
            f.noteChange(now)
            assertFalse("due at $now", f.isDue(now + minute - 1, hasCopy = true))
            now += minute
        }
        f.noteChange(MAX_WAIT_MS - 1)
        assertTrue(f.isDue(MAX_WAIT_MS, hasCopy = true))
    }

    @Test
    fun nothingIsDueWhileACopyIsBeingMade() {
        val f = Freshness()
        assertTrue(f.begin())
        assertFalse(f.isDue(0, hasCopy = false))
        f.noteChange(0)
        assertFalse(f.isDue(10 * MAX_WAIT_MS, hasCopy = true))
    }

    @Test
    fun aSecondCopyIsNotBegunWhileOneIsBeingMade() {
        val f = Freshness()
        assertTrue(f.begin())
        assertFalse(f.begin())
        f.end(made = true)
        assertTrue(f.begin())
    }

    @Test
    fun aCopyThatTookInEveryChangeLeavesNothingBehind() {
        val f = Freshness()
        f.noteChange(0)
        f.begin()
        f.end(made = true)
        assertFalse(f.isDue(10 * MAX_WAIT_MS, hasCopy = true))
    }

    /** #191: the store written to as it was read was read again only after its next write. */
    @Test
    fun aChangeNotedWhileACopyWasMadeIsKeptWhenItIsDone() {
        val f = Freshness()
        f.noteChange(0)
        f.begin()
        f.noteChange(3 * minute)
        f.end(made = true)
        assertFalse(f.isDue(3 * minute + QUIET_MS - 1, hasCopy = true))
        assertTrue(f.isDue(3 * minute + QUIET_MS, hasCopy = true))
    }

    @Test
    fun aFailedCopyLeavesTheCopiesAsBehindAsTheyWereFromTheFirstChange() {
        val f = Freshness()
        f.noteChange(0)
        f.begin()
        f.noteChange(30 * minute)
        f.end(made = false)
        // Kept busy, so that only the hour from the first change can make it due.
        f.noteChange(55 * minute)
        assertFalse(f.isDue(MAX_WAIT_MS - 1, hasCopy = true))
        assertTrue(f.isDue(MAX_WAIT_MS, hasCopy = true))
    }

    @Test
    fun aFailedFirstCopyIsTriedAgain() {
        val f = Freshness()
        f.begin()
        f.end(made = false)
        assertTrue(f.isDue(0, hasCopy = false))
    }

    @Test
    fun theLastWriteIsWhenTheStoreLastToldOfAChange() {
        val f = Freshness()
        f.noteChange(5)
        f.noteChange(9)
        assertEquals(9L, f.lastWrite)
    }
}
