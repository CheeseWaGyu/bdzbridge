package jp.hiroaki.bdbridge.helper

import android.app.Dialog
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.view.View
import java.util.Locale

/**
 * The television's inputs of the tuner's kind and what each has in the guide store, opened by テレビの入力を見る:
 * for a report of a television whose guide the helper cannot find, to say which input wrote what, and to see whether
 * a rule other than the tuner's names would find the same channels. Each input says whether the helper takes its
 * channels (the tuner's package and a type its name gives, TvGuide.typeOf), whether it is an app the television came
 * with, and how many channels and programmes it has, its channels by the type their network IDs say
 * (TvGuide.typeOfNetwork). The store is counted as the sheet opens, away from the screen's thread, and the rows come
 * when the count is done; an input the store has channels of is listed even where the platform does not list it.
 * Where the guide may not be read, the inputs are listed with no counts. Shown on the television alone.
 */
internal fun Context.inputsSheet(): Dialog {
    val sheet = ListSheet(this, "テレビの入力", "閉じる")
    val listed = TvInputs.tuners(this)
    val about = StringBuilder("チューナーの種類の入力と、それぞれが番組表の保存場所に持つ局と番組の数です。")
    if (listed == null) about.append("このテレビは入力の一覧を返しませんでした。")
    if (!Helper.hasListingsPermission(this)) {
        sheet.put(about.append("番組表の読み取りが許可されていないので、局と番組は数えていません。").toString(), inputRows(listed, null))
        return sheet.dialog
    }
    sheet.put(about.toString() + "局と番組を数えています。", emptyList())
    val resolver = contentResolver
    val screen = Handler(Looper.getMainLooper())
    Thread {
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        val counted = try {
            Result.success(TvGuide.countByInput(resolver))
        } catch (e: Exception) {
            Result.failure(e)
        }
        // Dropped if the sheet was closed meanwhile.
        screen.post {
            if (!sheet.dialog.isShowing) return@post
            val failed = counted.exceptionOrNull()?.let { "局と番組を数えられませんでした: ${it.javaClass.simpleName}" } ?: ""
            sheet.put(about.toString() + failed, inputRows(listed, counted.getOrNull()))
        }
    }.start()
    return sheet.dialog
}

/** The name of a broadcasting type as the screen says it. */
internal fun typeLabel(bt: String) = when (bt) {
    "td" -> "地上デジタル"; "bs" -> "BS"; "cs" -> "CS"; "bs4k" -> "BS4K"; "cs4k" -> "CS4K"; else -> bt
}

/** The type the helper takes an input's channels as, or null where it does not take them (TvGuide.channels). */
private fun takenAs(id: String): String? =
    if (id.substringBefore('/') == TvGuide.TUNER) TvGuide.typeOf(id) else null

/**
 * A row for each input the platform lists or the store has channels of: the inputs the helper takes first, in the
 * order of their types, then the television's own apps, then the rest.
 */
private fun Context.inputRows(listed: List<TunerInput>?, counted: Map<String, InputRows>?): List<View> {
    val byId = listed?.associateBy { it.id } ?: emptyMap()
    val ids = LinkedHashSet<String>().apply {
        listed?.forEach { add(it.id) }
        counted?.keys?.let { addAll(it) }
    }
    val order = compareBy<String>(
        { takenAs(it)?.let { bt -> TvGuide.TYPES.indexOf(bt) } ?: TvGuide.TYPES.size },
        { if (byId[it]?.preinstalled == true) 0 else 1 },
        { it })
    return ids.sortedWith(order).map { inputRow(it, byId[it], counted?.get(it), listed != null) }
}

private fun Context.inputRow(id: String, input: TunerInput?, rows: InputRows?, platformListed: Boolean): View {
    val taken = takenAs(id)
    val first = StringBuilder(
        if (taken != null) "番組表に使っています（入力の名前から ${typeLabel(taken)}）" else "番組表には使っていません")
    when {
        input != null -> first.append(if (input.preinstalled) "。テレビに初めから入っているアプリです" else "。あとから入れたアプリです")
        platformListed -> first.append("。入力の一覧にはありません")
    }
    val lines = mutableListOf(first.toString())
    if (rows != null) {
        lines.add("${count(rows.channels)} 局、${count(rows.programs)} 番組。局のネットワーク ID では ${networks(rows.networks)}")
    }
    return readingRow(text(id.ifEmpty { "（入力の名前がない局）" }, 18f), text(lines.joinToString("\n"), 16f, dim = true))
}

/** The channels by what their network IDs say: the types in their order, then those with none, then other IDs. */
private fun networks(counts: Map<String, Int>): String {
    val others = counts.keys.filter { it.startsWith(InputRows.OTHER) }
        .sortedBy { it.removePrefix(InputRows.OTHER).toIntOrNull() ?: Int.MAX_VALUE }
    val keys = TvGuide.TYPES.filter { it in counts } + listOf(InputRows.NONE).filter { it in counts } + others
    return keys.joinToString("、") { key ->
        val label = when {
            key == InputRows.NONE -> "なし"
            key.startsWith(InputRows.OTHER) ->
                key.removePrefix(InputRows.OTHER).toIntOrNull()?.let { String.format(Locale.ROOT, "0x%04X", it) } ?: key
            else -> typeLabel(key)
        }
        "$label ${count(counts.getValue(key))}"
    }
}

private fun count(n: Int) = String.format(Locale.JAPAN, "%,d", n)
