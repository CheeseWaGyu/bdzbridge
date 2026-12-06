package jp.hiroaki.bdbridge

import android.content.Context
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.printToString
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import java.io.File

/**
 * What the demo's screen tests and the store's screenshots both need: the deletion of what the app keeps, the steps
 * that enter the demo and its television, and the matchers for rows both read. One place, so that the two classes
 * cannot drift apart in how they drive the same screens.
 */

/** A recording's row, whose details start with its day and time: `11/8(日) 21:00`. */
internal val startsWithADayAndATime = SemanticsMatcher("starts with a day and a time") { node ->
    node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("^\\d+/\\d+\\(.\\) \\d\\d:\\d\\d").containsMatchIn(it.text) }
}

/** A heading of the reservations, a day: `11/8(日)`. */
internal val aDay = SemanticsMatcher("a day") { node ->
    node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("^\\d+/\\d+\\(.\\)$").matches(it.text) }
}

/** How many the guide's search found, over the results: `番組表 12 件`, `番組表 300 件以上`. */
internal val howManyProgrammes = SemanticsMatcher("how many programmes were found") { node ->
    node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("^番組表 \\d+ 件").containsMatchIn(it.text) }
}

/**
 * Deletes what the app keeps -- a saved address among it -- unless the model is already open in this process, so
 * that the app opens on the place to choose a recorder whatever the device was last used with.
 */
internal fun forgetWhatTheAppKeeps() {
    if (!RecBridge.isOpen) {
        val files = ApplicationProvider.getApplicationContext<Context>().filesDir
        File(files, "settings").deleteRecursively()
        files.listFiles { file -> file.name.startsWith("guide") }?.forEach { it.delete() }
    }
}

@OptIn(ExperimentalTestApi::class)
internal class DemoScreens(private val compose: ComposeTestRule, private val scenario: ActivityScenario<MainActivity>) {
    fun openTheDemo() {
        // Under the steps now: a lazy list makes a row only as it is scrolled to.
        compose.waitUntilAtLeastOneExists(hasScrollToNodeAction(), 20_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("サンプルデータで試す"))
        compose.onNodeWithText("サンプルデータで試す").performClick()
        compose.waitUntilAtLeastOneExists(hasText("サンプルデータを表示しています"), 30_000)
        // The guide at now, whatever day a test before this one left it at: the model is the process's and outlives a
        // test, and a guide left at another day has nothing on air for the next test to find.
        compose.waitUntilAtLeastOneExists(hasContentDescription("今"), 10_000)
        compose.onNodeWithContentDescription("今").performClick()
    }

    /**
     * A destination of the navigation, which is the only tab with its label: a row's mark is not selectable, and the
     * search's chip of the same name is not a tab.
     */
    fun destination(label: String) =
        compose.onNode(hasText(label) and isSelectable() and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))

    /** One of the search's three chips. */
    fun scope(label: String) =
        compose.onNode(hasText(label) and isSelectable() and !SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))

    /**
     * What was on screen when a wait ran out, in the failure's message: a wait that times out says only that, and a
     * rare one is not seen by anybody. The original failure is kept as the cause.
     */
    fun withTheScreenOnFailure(wait: () -> Unit) {
        try {
            wait()
        } catch (failure: Throwable) {
            val screen = try {
                compose.onAllNodes(isRoot()).printToString(maxDepth = Int.MAX_VALUE)
            } catch (_: Throwable) {
                "(the screen could not be read)"
            }
            throw AssertionError("${failure.message}\nOn screen:\n$screen", failure)
        }
    }

    /** The demo's television, found by the settings' search and tapped: its sheet is up, asking for the number. */
    fun openTheDemosTelevisionSheet() {
        destination("設定").performClick()
        compose.waitUntilAtLeastOneExists(hasText("機種"), 30_000)
        val settings = compose.onNode(hasScrollToNodeAction())
        settings.performScrollToNode(hasText("アドレスを入力して追加"))
        settings.performScrollToNode(hasText("レコーダーとテレビを探す"))
        compose.onNode(hasText("レコーダーとテレビを探す") and hasClickAction()).performClick()
        // Once the search has ended, which it says: before that a recorder found after the television puts its row
        // above the television's, and a tap on the television's row as it moves goes nowhere.
        compose.waitUntilAtLeastOneExists(hasText("テレビが 1 台見つかりました", substring = true), 60_000)
        settings.performScrollToNode(hasText("KJ-SAMPLE"))
        compose.onNode(hasText("KJ-SAMPLE") and hasClickAction()).performClick()
        compose.waitUntilAtLeastOneExists(hasText("4 桁の番号"), 30_000)
    }

    /** The demo's television, found by the settings' search, tapped, and registered by the number its sheet says. */
    fun registerTheDemosTelevision() {
        openTheDemosTelevisionSheet()
        compose.onNode(hasText("4 桁の番号") and hasSetTextAction()).performTextInput("1234")
        // The sheet's button, and not the found television's row beneath it, which says 登録する too.
        val register = hasText("登録する") and hasClickAction() and !hasText("KJ-SAMPLE")
        compose.waitUntilAtLeastOneExists(register and isEnabled(), 10_000)
        // As a reader does with the keyboard up: the button is scrolled to, not assumed to be in view.
        compose.onNode(register).performScrollTo().performClick()
        compose.waitUntilDoesNotExist(hasText("4 桁の番号"), 30_000)
    }

    /** The television taken away again from the settings, after the question. */
    fun takeTheDemosTelevisionAway() {
        destination("設定").performClick()
        compose.waitUntilAtLeastOneExists(hasText("機種"), 30_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("テレビを外す"))
        compose.onNode(hasText("テレビを外す") and hasClickAction()).performClick()
        compose.waitUntilAtLeastOneExists(hasText("テレビを外しますか？"), 10_000)
        compose.onNode(hasText("外す") and hasClickAction()).performClick()
        compose.waitUntilDoesNotExist(hasText("テレビを外す"), 10_000)
    }

    /** The window's width in dp, which decides whether a list has a pane beside it. */
    fun widthDp(): Int {
        var width = 0
        scenario.onActivity { width = it.resources.configuration.screenWidthDp }
        return width
    }
}
