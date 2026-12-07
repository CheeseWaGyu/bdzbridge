package jp.hiroaki.bdbridge.helper

/**
 * What the store shows of one TV input's channels, of every app and not only the tuner's: how many, what their
 * network IDs say they are (a type, `none` for no ID, `id:<n>` for one of no type), and how many programmes. Counts
 * only, for the screen's list of inputs (InputsSheet.kt), so that a report of a television whose guide the helper
 * cannot find says which input wrote what. Shown there and never kept or served.
 */
class InputRows(val channels: Int, val networks: Map<String, Int>, val programs: Int) {
    companion object {
        const val NONE = "none"
        const val OTHER = "id:"
    }
}

/**
 * Counts the store's rows by input as they are read, for InputRows (TvGuide.countByInput): a channel by its input,
 * and a programme by its channel's input. A programme of a channel the store did not show is not counted, as the
 * helper cannot tie it to an input either. Plain Kotlin, tested on the computer (InputTallyTest).
 */
internal class InputTally {
    private val inputOf = HashMap<Long, String>()
    private val channels = HashMap<String, Int>()
    private val networks = HashMap<String, HashMap<String, Int>>()
    private val programs = HashMap<String, Int>()

    fun channel(id: Long, input: String, onid: Int?) {
        inputOf[id] = input
        channels[input] = (channels[input] ?: 0) + 1
        val key = when {
            onid == null || onid == 0 -> InputRows.NONE
            else -> Tuner.typeOfNetwork(onid) ?: "${InputRows.OTHER}$onid"
        }
        val counted = networks.getOrPut(input) { HashMap() }
        counted[key] = (counted[key] ?: 0) + 1
    }

    fun program(channelId: Long) {
        val input = inputOf[channelId] ?: return
        programs[input] = (programs[input] ?: 0) + 1
    }

    fun rows(): Map<String, InputRows> =
        channels.mapValues { (input, n) -> InputRows(n, networks[input] ?: emptyMap(), programs[input] ?: 0) }
}
