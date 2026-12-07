package jp.hiroaki.bdbridge.helper

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

/** One of the tuner's channels, as the TV's guide store has it. Nothing is normalised. */
class Channel(
    val id: Long,
    val bt: String,
    val sid: Int,
    val onid: Int,
    val tsid: Int,
    val number: String?,
    val name: String?,
    val serviceType: String?,
    val browsable: Boolean,
    val data: ByteArray?,
)

/**
 * Reads the Sony tuner's rows from Android's TV guide store (`content://android.media.tv`).
 * The store refuses a WHERE clause from a caller with only READ_TV_LISTINGS, so everything is read and
 * narrowed here. Only channels, programmes and logos are read; never what was watched or recommended.
 */
/**
 * What a read of the store gave: what the helper keeps, and how many rows the store gave in all. The store shows an
 * app that holds READ_TV_LISTINGS only its own rows and the rows marked searchable, in each table apart
 * (TvProvider.createSqlParams), so the count tells a store that shows the helper no programmes from programmes it
 * cannot tie to the tuner's channels.
 */
class Read<T>(val kept: T, val rows: Int)

/**
 * The store gave no cursor for a table, as ContentResolver.query does where the provider could not be reached. It is
 * a failure of the read, never a table with no rows: taken for none, it would make a copy with no programmes, or with
 * no channels and so no types at all.
 */
class NoAnswer(table: String) : Exception("the guide store gave no answer for $table")

private fun ContentResolver.read(uri: Uri, projection: Array<String>): Cursor =
    query(uri, projection, null, null, null) ?: throw NoAnswer(uri.lastPathSegment ?: uri.toString())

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

/** Counts the store's rows by input as they are read, for InputRows (TvGuide.countByInput). */
private class InputTally {
    private val inputOf = HashMap<Long, String>()
    private val channels = HashMap<String, Int>()
    private val networks = HashMap<String, HashMap<String, Int>>()
    private val programs = HashMap<String, Int>()

    fun channel(id: Long, input: String, onid: Int?) {
        inputOf[id] = input
        channels[input] = (channels[input] ?: 0) + 1
        val key = when {
            onid == null || onid == 0 -> InputRows.NONE
            else -> TvGuide.typeOfNetwork(onid) ?: "${InputRows.OTHER}$onid"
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

object TvGuide {
    const val TUNER = "com.sony.dtv.tvinput.tuner"
    val TYPES = listOf("td", "bs", "cs", "bs4k", "cs4k")

    private val CHANNELS = Uri.parse("content://android.media.tv/channel")
    private val PROGRAMS = Uri.parse("content://android.media.tv/program")

    /** The broadcasting type a tuner input writes, from the input's service name. */
    fun typeOf(inputId: String?): String? = when {
        inputId == null -> null
        inputId.contains("JpTerrTuner") -> "td"
        inputId.contains("JpShvBsTuner") -> "bs4k"
        inputId.contains("JpShvCsTuner") -> "cs4k"
        inputId.contains("JpBsTuner") -> "bs"
        inputId.contains("JpCsTuner") -> "cs"
        else -> null
    }

    /**
     * The broadcasting type a channel's network ID says, by ARIB's allocation (STD-B10, table N-1): BS 0x0004,
     * wide-band CS 0x0006 and 0x0007, advanced BS 0x000B, advanced CS 0x000C, terrestrial 0x7880 to 0x7FE8. The
     * X95K's tuner wrote these for every one of its channels, each under the input typeOf names the same type. The
     * helper still goes by typeOf; this is shown beside it, in the screen's list of inputs.
     */
    fun typeOfNetwork(onid: Int): String? = when (onid) {
        in 0x7880..0x7FE8 -> "td"
        0x0004 -> "bs"
        0x0006, 0x0007 -> "cs"
        0x000B -> "bs4k"
        0x000C -> "cs4k"
        else -> null
    }

    /**
     * Counts what the store shows of each TV input (InputRows), as the screen's list of inputs opens. It reads only
     * the columns it counts by, a channel's input and network ID and a programme's channel, so that it is done in
     * moments where a copy's read of every column takes minutes.
     */
    fun countByInput(cr: ContentResolver): Map<String, InputRows> {
        val tally = InputTally()
        cr.read(CHANNELS, arrayOf("_id", "input_id", "original_network_id")).use { c ->
            while (c.moveToNext()) tally.channel(c.getLong(0), c.getString(1) ?: "", if (c.isNull(2)) null else c.getInt(2))
        }
        cr.read(PROGRAMS, arrayOf("channel_id")).use { c ->
            while (c.moveToNext()) if (!c.isNull(0)) tally.program(c.getLong(0))
        }
        return tally.rows()
    }

    fun channels(cr: ContentResolver): Read<List<Channel>> {
        val out = ArrayList<Channel>()
        var rows = 0
        val projection = arrayOf("_id", "package_name", "input_id", "display_number", "display_name",
            "original_network_id", "transport_stream_id", "service_id", "service_type", "browsable", "internal_provider_data")
        cr.read(CHANNELS, projection).use { c ->
            while (c.moveToNext()) {
                rows++
                if (c.getString(1) != TUNER) continue
                val bt = typeOf(c.getString(2)) ?: continue
                out.add(Channel(
                    id = c.getLong(0), bt = bt,
                    sid = c.getInt(7), onid = c.getInt(5), tsid = c.getInt(6),
                    number = c.getString(3), name = c.getString(4), serviceType = c.getString(8),
                    browsable = c.getInt(9) != 0,
                    data = if (c.isNull(10)) null else c.getBlob(10),
                ))
            }
        }
        return Read(out, rows)
    }

    /** Every programme of the given channels, grouped by broadcasting type, as rows the API serves. */
    fun programs(cr: ContentResolver, channels: List<Channel>): Read<Map<String, JSONArray>> {
        val byId = channels.associateBy { it.id }
        val out = HashMap<String, JSONArray>()
        var rows = 0
        val projection = arrayOf("channel_id", "title", "start_time_utc_millis", "end_time_utc_millis",
            "short_description", "long_description", "broadcast_genre", "canonical_genre", "content_rating",
            "video_width", "video_height", "internal_provider_flag1", "internal_provider_flag2",
            "internal_provider_flag3", "internal_provider_flag4", "internal_provider_data", "recording_prohibited")
        cr.read(PROGRAMS, projection).use { c ->
            while (c.moveToNext()) {
                rows++
                val channel = byId[c.getLong(0)] ?: continue
                val row = JSONObject()
                row.put("sid", channel.sid)
                if (!c.isNull(13)) row.put("eid", c.getLong(13))
                row.put("startMs", c.getLong(2))
                row.put("endMs", c.getLong(3))
                row.put("title", c.getString(1) ?: JSONObject.NULL)
                val short = c.getString(4)
                val long = c.getString(5)
                row.put("short", short ?: JSONObject.NULL)
                if (long != null) {
                    if (short != null && short.isNotEmpty() && long.startsWith(short + "\n\n")) {
                        row.put("longTail", long.substring(short.length + 2))
                    } else {
                        row.put("long", long)
                    }
                }
                row.put("genre", c.getString(6) ?: JSONObject.NULL)
                row.put("canonicalGenre", c.getString(7) ?: JSONObject.NULL)
                row.put("rating", c.getString(8) ?: JSONObject.NULL)
                if (!c.isNull(9)) row.put("videoWidth", c.getInt(9))
                if (!c.isNull(10)) row.put("videoHeight", c.getInt(10))
                if (!c.isNull(11)) row.put("flag1", c.getLong(11))
                if (!c.isNull(12)) row.put("flag2", c.getLong(12))
                if (!c.isNull(14)) row.put("flag4", c.getLong(14))
                if (!c.isNull(16)) row.put("recordingProhibited", c.getInt(16))
                if (!c.isNull(15)) {
                    val blob = c.getBlob(15)
                    row.put("data", Base64.encodeToString(blob, Base64.NO_WRAP))
                    val arrays = MsgPack.decode(blob).filterIsInstance<List<*>>()
                    if (arrays.isNotEmpty()) row.put("siblings", JSONArray(arrays[0]))
                    if (arrays.size >= 2) row.put("siblingEids", JSONArray(arrays[1]))
                }
                out.getOrPut(channel.bt) { JSONArray() }.put(row)
            }
        }
        return Read(out, rows)
    }

    fun logo(cr: ContentResolver, channelId: Long): ByteArray? = try {
        cr.openInputStream(Uri.parse("content://android.media.tv/channel/$channelId/logo"))?.use { it.readBytes() }
    } catch (e: Exception) {
        null
    }
}
