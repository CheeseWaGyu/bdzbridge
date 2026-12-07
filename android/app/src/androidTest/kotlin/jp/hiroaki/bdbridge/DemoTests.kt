package jp.hiroaki.bdbridge

import android.app.UiAutomation
import android.content.Context
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.os.Looper
import android.view.Display
import android.view.KeyEvent
import android.view.ViewGroup
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.isOff
import androidx.compose.ui.test.isOn
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.printToString
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeLeft
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.delay
import kotlinx.coroutines.future.await
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The demo, driven through the screens as a person would: the invented recorder (RecorderKit's `DemoRecorder`) and
 * its invented guide, so nothing here reaches the LAN. Before the model first opens in the test's process, what the
 * app keeps is deleted -- a saved address among it -- so that the app opens on the place to choose a recorder whatever
 * the device was last used with; each test leaves the demo again as it ends.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class DemoTests {
    /**
     * The screens' coroutines -- a LaunchedEffect's, a rememberCoroutineScope's -- run on the main thread, dispatched
     * by the dispatcher the app's windows use. Left to itself the rule runs them on an unconfined test dispatcher, so
     * that a coroutine waiting for the model goes on on the Swift thread that answered it, and a frame it sets off is
     * composed and applied there: the views refuse it, and the composition is left half applied. The rule's queued
     * test dispatcher runs a coroutine only as the test clock is advanced, which its own actions do not all do
     * (performScrollToNode asks a lazy list to scroll, again and again, for ever); the main dispatcher's immediate
     * form runs a coroutine resumed during a frame in the middle of that frame, which the app's dispatcher never does.
     * The frames are still the test clock's, and only the frames: a screen's delay or timeout runs in real time, as
     * in the app. Each step of an animation waits for the main thread's turn, which makes a test a second or so longer.
     */
    @get:Rule val compose = createEmptyComposeRule(AndroidUiDispatcher.Main)
    private lateinit var scenario: ActivityScenario<MainActivity>

    @Before fun openTheApp() {
        forgetWhatTheAppKeeps()
        scenario = ActivityScenario.launch(MainActivity::class.java)
    }

    @After fun closeTheApp() {
        // The demo is left as the reader leaves it, waiting for the model to be free to change the recorder.
        runBlocking {
            withTimeout(30_000) {
                while (RecBridge.devices.value?.demo != false) {
                    RecBridge.act { it.devices.leaveDemo() }
                    delay(200)
                }
            }
        }
        scenario.close()
    }

    private val screens by lazy { DemoScreens(compose, scenario) }

    private fun openTheDemo() = screens.openTheDemo()
    private fun destination(label: String) = screens.destination(label)
    private fun scope(label: String) = screens.scope(label)
    private fun withTheScreenOnFailure(wait: () -> Unit) = screens.withTheScreenOnFailure(wait)
    private fun openTheDemosTelevisionSheet() = screens.openTheDemosTelevisionSheet()
    private fun registerTheDemosTelevision() = screens.registerTheDemosTelevision()

    @Test fun theDemosGuideOpensAtWhatIsOnAndAProgrammeSaysWhatItIs() {
        openTheDemo()
        compose.onNodeWithContentDescription("前の日").assertExists()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000) }
        compose.onAllNodesWithText("放送中")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        compose.onNodeWithText("放送").assertExists()
        compose.onNodeWithText("長さ").assertExists()
        // The back key, as a person closes the sheet; it goes to the sheet's own window.
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("開始"), 10_000)
    }

    @Test fun anotherDayOpensAtItsFirstProgrammeAndTodayAtWhatIsOn() {
        openTheDemo()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        compose.onNodeWithContentDescription("次の日").performClick()
        // Nothing is on air on another day: today's list, opened at 04:00 between four and five, would pass the
        // second check alone.
        compose.waitUntilDoesNotExist(hasText("放送中"), 10_000)
        compose.waitUntilAtLeastOneExists(hasText("04:00"), 10_000)
        compose.onNodeWithContentDescription("前の日").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
    }

    /** A block of the grid on the air now: its sentence says so, and a tap opens it. */
    private val aBlockOnAir = hasContentDescription("放送中", substring = true) and hasClickAction()

    /** The guide turned to the grid, put back to the list whatever happens: the mode is kept, as the scale is. */
    private fun inTheGrid(check: () -> Unit) {
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        val scale = RecBridge.guide.value!!.layout.scale
        try {
            compose.onNodeWithContentDescription("表形式で表示").performClick()
            compose.waitUntilAtLeastOneExists(hasContentDescription("リスト表示にする"), 10_000)
            check()
        } finally {
            runBlocking {
                RecBridge.act { it.guide.keepScale(scale) }
                RecBridge.act { it.guide.showAs(false) }
            }
        }
    }

    /**
     * The guide turned to the grid: the stations across its top, a block on the air whose sheet opens on a tap and
     * closes on the back key, and the grid still there once the activity has been made again.
     */
    @Test fun theGuideTurnsToAGridWhoseBlocksOpenTheirSheets() {
        openTheDemo()
        inTheGrid {
            compose.waitUntilAtLeastOneExists(hasText("サンプルテレビ"), 10_000)
            compose.waitUntilAtLeastOneExists(aBlockOnAir, 10_000)
            compose.onAllNodes(aBlockOnAir)[0].performClick()
            compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
            compose.onNodeWithText("長さ").assertExists()
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitUntilDoesNotExist(hasText("開始"), 10_000)

            scenario.recreate()
            compose.waitUntilAtLeastOneExists(hasContentDescription("リスト表示にする"), 10_000)
            compose.waitUntilAtLeastOneExists(aBlockOnAir, 10_000)
        }
    }

    /**
     * The zoom buttons: a press of 表示を拡大 makes the blocks taller, and each button stops doing anything at its
     * bound, as the model's scale says.
     */
    @Test fun theGridsZoomButtonsChangeItsScaleAndStopAtTheBounds() {
        openTheDemo()
        inTheGrid {
            compose.waitUntilAtLeastOneExists(aBlockOnAir, 10_000)
            val spoken = compose.onAllNodes(aBlockOnAir)[0].fetchSemanticsNode()
                .config[SemanticsProperties.ContentDescription].first()
            val block = compose.onNode(hasContentDescription(spoken))
            val before = block.fetchSemanticsNode().size.height
            val grow = compose.onNode(hasContentDescription("表示を拡大") and hasClickAction())
            val shrink = compose.onNode(hasContentDescription("表示を縮小") and hasClickAction())
            val scale = RecBridge.guide.value!!.layout.scale
            grow.performClick()
            compose.waitUntil(10_000) { RecBridge.guide.value!!.layout.scale > scale }
            compose.waitUntil(10_000) { block.fetchSemanticsNode().size.height > before }

            // Pressed until it does nothing more, each press waited for: at most as many as the scale has steps.
            val presses = { button: SemanticsNodeInteraction, more: (GridDay) -> Boolean ->
                var count = 0
                while (more(RecBridge.guide.value!!.layout) && count < 10) {
                    val was = RecBridge.guide.value!!.layout.scale
                    button.performClick()
                    compose.waitUntil(10_000) { RecBridge.guide.value!!.layout.scale != was }
                    count++
                }
                count
            }
            assertTrue(presses(grow) { it.canGrow } < 10)
            grow.assertIsNotEnabled()
            assertTrue(RecBridge.guide.value!!.layout.let { it.scale == it.largest })
            assertTrue(presses(shrink) { it.canShrink } < 10)
            shrink.assertIsNotEnabled()
            assertTrue(RecBridge.guide.value!!.layout.let { it.scale == it.smallest })
        }
    }

    @Test fun theDemosReservationsAndRecordingsAreListed() {
        openTheDemo()
        // The demo's recorder answers at a recorder's pace, a request at a time, and the lists wait their turn behind
        // the connect's own reads: on an emulator just installed, that has gone past ten seconds.
        destination("予約").performClick()
        compose.waitUntilAtLeastOneExists(aDay, 30_000)
        destination("録画").performClick()
        compose.waitUntilAtLeastOneExists(startsWithADayAndATime, 30_000)
    }

    /**
     * The search finds programmes of the guide by a word typed, each with the day it is on, and opens one's sheet;
     * turned to the recordings, it finds one by its title and opens that one's.
     */
    @Test fun theSearchFindsAProgrammeAndARecording() {
        openTheDemo()
        destination("検索").performClick()
        compose.waitUntilAtLeastOneExists(hasText("番組表を検索"), 10_000)
        compose.onNode(hasSetTextAction()).performTextInput("ニュース")
        compose.waitUntilAtLeastOneExists(howManyProgrammes, 30_000)
        val found = hasText("ニュース", substring = true) and hasClickAction() and !hasSetTextAction()
        compose.waitUntilAtLeastOneExists(found and aDay, 10_000)
        compose.onAllNodes(found and aDay)[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("開始"), 10_000)

        compose.onNodeWithContentDescription("消去").performClick()
        scope("録画").performClick()
        compose.waitUntilAtLeastOneExists(hasText("録画を検索"), 10_000)
        // The recordings are read as the scope is turned to; one of them is looked for by its own title.
        compose.waitUntil(30_000) { RecBridge.recordings.value?.rows?.isNotEmpty() == true }
        val title = RecBridge.recordings.value!!.rows.first().title
        compose.onNode(hasSetTextAction()).performTextInput(title)
        compose.waitUntilAtLeastOneExists(startsWithADayAndATime, 30_000)
        compose.onAllNodes(startsWithADayAndATime)[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("この録画を削除"), 30_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("この録画を削除"), 10_000)
    }

    /** A reservation's first line: `21:00 · 54分`. */
    private val aTimeAndALength = SemanticsMatcher("a time and a length") { node ->
        node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("^\\d\\d:\\d\\d · \\d+分$").matches(it.text) }
    }

    /**
     * A programme of the demo's next day is reserved from its sheet -- the question, 予約する, the sheet closing -- and,
     * its sheet opened again, the recorder's reservation of it is there to delete, which closes the sheet in turn.
     * Writes only to the demo's invented recorder.
     */
    @Test fun aProgrammeIsReservedFromItsSheetAndDeletedAgain() {
        openTheDemo()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        compose.onNodeWithContentDescription("次の日").performClick()
        compose.waitUntilDoesNotExist(hasText("放送中"), 10_000)
        compose.waitUntilAtLeastOneExists(hasText("04:00"), 10_000)
        compose.onAllNodesWithText("04:00")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("録画予約する") and isEnabled(), 30_000)
        // Scrolled to, as a reader does: at a large font the button is below what the sheet shows at first.
        compose.onNodeWithText("録画予約する").performScrollTo().performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasText("この番組を録画予約しますか？"), 10_000) }
        compose.onNodeWithText("予約する").performClick()
        // The sheet itself gone, not only its button: 録画予約する goes as the reservation is made, while the sheet still
        // slides away, and a tap then goes to the sheet going.
        compose.waitUntilDoesNotExist(hasText("長さ"), 30_000)

        compose.onAllNodesWithText("04:00")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("予約を削除") and isEnabled(), 30_000)
        compose.onNodeWithText("予約を削除").performClick()
        compose.waitUntilAtLeastOneExists(hasText("この予約を削除しますか？"), 10_000)
        compose.onNodeWithText("削除する").performClick()
        compose.waitUntilDoesNotExist(hasText("予約を削除"), 30_000)
    }

    @Test fun aReservationsSheetOpensFromTheList() {
        openTheDemo()
        destination("予約").performClick()
        compose.waitUntilAtLeastOneExists(aTimeAndALength, 30_000)
        compose.onAllNodes(aTimeAndALength)[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("予約を削除"), 30_000)
        compose.onNodeWithText("登録元").assertExists()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("予約を削除"), 10_000)
    }

    /**
     * The reservations' menu sorts the list by station and back by day; a row swiped to the left is asked about before
     * anything is deleted, and キャンセル leaves it where it was.
     */
    @Test fun theReservationsAreSortedByTheMenuAndASwipeAsksBeforeDeleting() {
        openTheDemo()
        destination("予約").performClick()
        compose.waitUntilAtLeastOneExists(aDay, 30_000)
        compose.onNodeWithContentDescription("並び順を変更").performClick()
        compose.onNodeWithText("局").performClick()
        compose.waitUntilDoesNotExist(aDay, 10_000)
        compose.onNodeWithContentDescription("並び順を変更").performClick()
        compose.onNodeWithText("日時").performClick()
        compose.waitUntilAtLeastOneExists(aDay, 10_000)

        // A swipe does nothing while the recorder works: its line is waited out first.
        compose.waitUntil(30_000) { RecBridge.reservations.value?.line?.isEmpty() == true }
        val rows = RecBridge.reservations.value!!.sections.sumOf { it.rows.size }
        // A flick that barely moves the row asks nothing; the row drawn well aside does.
        compose.onAllNodes(aTimeAndALength)[0].performTouchInput {
            swipe(center, center - Offset(width * 0.15f, 0f), durationMillis = 60)
        }
        compose.waitForIdle()
        compose.onAllNodesWithText("この予約を削除しますか？").assertCountEquals(0)
        compose.onAllNodes(aTimeAndALength)[0].performTouchInput { swipeLeft() }
        compose.waitUntilAtLeastOneExists(hasText("この予約を削除しますか？"), 10_000)
        compose.onNodeWithText("キャンセル").performClick()
        compose.waitUntilDoesNotExist(hasText("この予約を削除しますか？"), 10_000)
        assert(RecBridge.reservations.value!!.sections.sumOf { it.rows.size } == rows) { "キャンセル deleted a reservation" }
    }

    /**
     * The recordings turned to まとめ, a programme's page opened -- 選択, 削除できるものをすべて選択, the delete at the
     * foot saying as many as are ticked, 選択解除, and the back key closing the page -- and then to 重複, whose scan
     * finds the demo's copy. Reads only. The view picked is kept, so it is put back to 一覧 whatever happens.
     */
    @Test fun theRecordingsAreGatheredIntoProgrammesAndScannedForCopies() {
        openTheDemo()
        destination("録画").performClick()
        compose.waitUntilAtLeastOneExists(startsWithADayAndATime, 30_000)
        try {
            compose.onNodeWithContentDescription("表示を変える").performClick()
            compose.onNodeWithText("まとめ").performClick()
            compose.waitUntilAtLeastOneExists(hasText(" 番組", substring = true), 10_000)
            compose.waitUntil(10_000) { RecBridge.recordings.value?.groups?.isNotEmpty() == true }
            val programme = RecBridge.recordings.value!!.groups.maxBy { it.count.removeSuffix(" 件").toInt() }
            compose.onNodeWithText(programme.name).performClick()
            // Live once the page's window has been read: a press before that does nothing.
            compose.waitUntilAtLeastOneExists(hasText("選択") and hasClickAction() and isEnabled(), 10_000)
            compose.onNode(hasText("選択") and hasClickAction()).performClick()
            compose.waitUntilAtLeastOneExists(hasText("完了"), 10_000)
            compose.onNodeWithText("削除できるものをすべて選択").performClick()
            // The delete at the foot says as many as the selection's bar counts, and no more than the programme has.
            // The bar says 0 件 from the start; what is waited for is the count once the ticks are on.
            val count = SemanticsMatcher("how many are ticked") { node ->
                node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("^[1-9]\\d* 件$").matches(it.text) }
            }
            compose.waitUntilAtLeastOneExists(count, 10_000)
            val ticked = compose.onNode(count).fetchSemanticsNode().config[SemanticsProperties.Text].first().text
                .removeSuffix(" 件").toInt()
            assertTrue(ticked in 1..programme.count.removeSuffix(" 件").toInt())
            compose.waitUntilAtLeastOneExists(hasText("選択した $ticked 件を削除", substring = true), 10_000)
            compose.onNodeWithText("選択解除").performClick()
            compose.waitUntilDoesNotExist(hasText("選択した ", substring = true), 10_000)
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitUntilDoesNotExist(hasText("完了"), 10_000)

            compose.onNodeWithContentDescription("表示を変える").performClick()
            compose.onNodeWithText("重複").performClick()
            compose.waitUntilAtLeastOneExists(hasText("検出を開始"), 10_000)
            compose.onNodeWithText("検出を開始").performClick()
            withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasText(" 本 · ", substring = true), 60_000) }
            // The copies' rows are under their programme's line, and a lazy list makes a row only as it is scrolled to:
            // at a large font they are below what the screen shows at first.
            compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("残す"))
            compose.onAllNodesWithText("残す")[0].assertExists()
        } finally {
            runBlocking {
                RecBridge.act { it.job.clear() }
                RecBridge.act { it.recordings.chooseMode("list") }
            }
        }
    }

    /**
     * おまかせ・まる録 from the reservations: the demo's conditions listed, the form opened by +, held until a word is
     * typed, and a condition registered, which closes the form and is listed. Writes only to the demo's recorder.
     */
    @Test fun aKeywordConditionIsAddedFromItsForm() {
        openTheDemo()
        destination("予約").performClick()
        compose.waitUntilAtLeastOneExists(aDay, 30_000)
        compose.waitUntilAtLeastOneExists(hasContentDescription("おまかせ・まる録") and isEnabled(), 30_000)
        compose.onNodeWithContentDescription("おまかせ・まる録").performClick()
        // The demo's conditions, read as the page opens: one of them names 除外.
        compose.waitUntilAtLeastOneExists(hasText("除外: ", substring = true), 30_000)
        compose.waitUntilAtLeastOneExists(hasContentDescription("条件を追加") and isEnabled(), 30_000)
        compose.onNodeWithContentDescription("条件を追加").performClick()
        // The form read: its field drawn, レコーダーに登録 held while no word is typed.
        compose.waitUntilAtLeastOneExists(hasSetTextAction(), 10_000)
        compose.onNode(hasText("レコーダーに登録") and hasClickAction()).assertIsNotEnabled()
        compose.onAllNodes(hasSetTextAction())[0].performTextInput("ためしの言葉")
        compose.waitUntilAtLeastOneExists(hasText("レコーダーに登録") and isEnabled(), 10_000)
        compose.onNodeWithText("レコーダーに登録").performClick()
        compose.waitUntilDoesNotExist(hasText("レコーダーに登録"), 30_000)
        compose.waitUntilAtLeastOneExists(hasText("ためしの言葉", substring = true) and !hasSetTextAction(), 30_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilAtLeastOneExists(aDay, 10_000)
    }

    @Test fun aRecordingsSheetOpensFromTheListWithItsPlaybackAndItsDelete() {
        openTheDemo()
        destination("録画").performClick()
        compose.waitUntilAtLeastOneExists(startsWithADayAndATime, 30_000)
        compose.onAllNodes(startsWithADayAndATime)[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("この録画を削除"), 30_000)
        compose.onNodeWithText("テレビで再生").assertExists()
        compose.onNodeWithText("視聴状態").assertExists()
        // The sheet has the strip of its own, without the demo's line the screen's strip under it says.
        assertTrue(compose.onAllNodes(hasText("サンプルデータを表示しています")).fetchSemanticsNodes().size <= 1)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("この録画を削除"), 10_000)
    }

    /**
     * The settings say the demo's recorder, and the stations' page opens from them: a station turned off, and the back
     * key going back to the settings. Writes only to the demo's guide, which leaving the demo deletes.
     */
    @Test fun theSettingsSayTheRecorderAndOpenTheStations() {
        openTheDemo()
        destination("設定").performClick()
        compose.waitUntilAtLeastOneExists(hasText("機種"), 30_000)
        // The settings are a lazy list: a row past the screen's foot is made only as it is scrolled to.
        val settings = compose.onNode(hasScrollToNodeAction())
        settings.performScrollToNode(hasText("状態"))
        settings.performScrollToNode(hasText("チャンネルの表示と並び順"))
        compose.onNodeWithText("チャンネルの表示と並び順").performClick()
        compose.waitUntilAtLeastOneExists(isToggleable() and isOn(), 10_000)
        compose.onAllNodes(isToggleable())[0].performClick()
        compose.waitUntilAtLeastOneExists(isToggleable() and isOff(), 10_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(isToggleable(), 10_000)
        compose.onNodeWithText("チャンネルの表示と並び順").assertExists()
    }

    /**
     * The demo's television, found by the settings' search, tapped, and registered by the number its sheet says; then
     * listed in the settings' part for it, and taken away again after the question.
     */
    @Test fun theDemosTelevisionIsFoundRegisteredAndTakenAwayInTheSettings() {
        openTheDemo()
        registerTheDemosTelevision()

        val settings = compose.onNode(hasScrollToNodeAction())
        settings.performScrollToNode(hasText("テレビを外す"))
        compose.onNode(hasText("テレビを外す") and hasClickAction()).performClick()
        compose.waitUntilAtLeastOneExists(hasText("テレビを外しますか？"), 10_000)
        compose.onNode(hasText("外す") and hasClickAction()).performClick()
        compose.waitUntilDoesNotExist(hasText("テレビを外す"), 10_000)
        settings.performScrollToNode(hasText("アドレスを入力して追加"))
    }

    /**
     * The number typed and the keyboard's action key pressed registers the television, as the sheet's button does: the
     * sheet goes away and the settings list the television.
     */
    @Test fun theKeyboardsActionKeyRegistersTheDemosTelevision() {
        openTheDemo()
        openTheDemosTelevisionSheet()
        val pin = compose.onNode(hasText("4 桁の番号") and hasSetTextAction())
        pin.performTextInput("1234")
        pin.performImeAction()
        compose.waitUntilDoesNotExist(hasText("4 桁の番号"), 30_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("テレビを外す"))
        compose.onNodeWithText("テレビを外す").assertExists()
    }

    /**
     * With the demo's television registered, a programme's sheet offers both devices, each name on one line, and
     * 予約先 on one line too: the choice takes the narrowest width its names say they can be, and a Japanese name
     * folded a character or two to a line; and a list row gives its label what the choice at its end leaves, which
     * squeezed 予約先 a character to a line where the screen is narrow or the font large. Run at the device's own
     * width and font; a narrow one, or a large font, lays the choice under the label.
     */
    @Test fun aProgrammesSheetOffersBothDevicesEachOnOneLine() {
        openTheDemo()
        registerTheDemosTelevision()
        destination("番組表").performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000) }
        compose.onAllNodesWithText("放送中")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("予約先"), 30_000)
        val lines = { matcher: SemanticsMatcher ->
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNode(matcher, useUnmergedTree = true).fetchSemanticsNode()
                .config[SemanticsActions.GetTextLayoutResult].action?.invoke(layouts)
            layouts.single().lineCount
        }
        assertEquals("予約先 is folded", 1, lines(hasText("予約先")))
        for (label in listOf("レコーダー", "テレビ")) {
            assertEquals("$label is folded", 1, lines(hasText(label) and hasAnyAncestor(isSelectable())))
        }
    }

    /**
     * The first screen is the tutorial: what the app is, the four steps (this device's own words for the second),
     * and the ways on, before the demo is entered.
     */
    @Test fun theFirstScreenTellsTheStepsBesideTheSearchAndTheDemo() {
        compose.waitUntilAtLeastOneExists(hasText("セットアップ"), 20_000)
        compose.onNodeWithText("レコーダーとテレビの電源を入れる").assertExists()
        compose.onNodeWithText("この端末をレコーダーやテレビと同じ Wi-Fi につなぐ").assertExists()
        compose.onNodeWithText("あとで設定").assertExists()
        val list = compose.onNode(hasScrollToNodeAction())
        list.performScrollToNode(hasText("見つかったレコーダーやテレビをタップする"))
        compose.onNodeWithText("「レコーダーとテレビを探す」をタップする").assertExists()
        list.performScrollToNode(hasText("サンプルデータで試す"))
        compose.onNodeWithText("いつでも設定から終了できます。", substring = true).assertExists()
        openTheDemo()
    }

    /**
     * In the settings, セットアップ手順を見る opens the steps again with 閉じる in place of あとで設定, and the back key
     * returns to the settings, not to the guide.
     */
    @Test fun theSettingsOpenTheStepsAgainAndTheBackKeyComesBackToThem() {
        openTheDemo()
        destination("設定").performClick()
        compose.waitUntilAtLeastOneExists(hasText("機種"), 30_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("セットアップ手順を見る"))
        compose.onNode(hasText("セットアップ手順を見る") and hasClickAction()).performClick()
        compose.waitUntilAtLeastOneExists(hasText("セットアップ"), 10_000)
        compose.onNodeWithText("レコーダーとテレビの電源を入れる").assertExists()
        compose.onAllNodesWithText("あとで設定").assertCountEquals(0)
        compose.onNodeWithContentDescription("閉じる").assertExists()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("レコーダーとテレビの電源を入れる"), 10_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("セットアップ手順を見る"))
        compose.onNodeWithText("セットアップ手順を見る").assertExists()
    }

    /**
     * A programme open as the device is turned: it is still open, in the activity that was there, which the turn has
     * not made again (what is open is kept in the composition, which a new activity would not have).
     */
    @Test fun aProgrammeOpenWhenTheDeviceIsTurnedIsStillOpen() {
        openTheDemo()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000) }
        compose.onAllNodesWithText("放送中")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        var before: MainActivity? = null
        scenario.onActivity { before = it }
        turned {
            compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
            compose.onNodeWithText("長さ").assertExists()
            var after: MainActivity? = null
            scenario.onActivity { after = it }
            assertTrue("the turn made the activity again", before === after)
        }
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasText("開始"), 10_000)
    }

    /**
     * Turns the device the other way from how it is -- upright onto its side, or from its side, as a run with two panes
     * starts, upright -- does `check`, and puts the device back as it was: asked for however `check` ends, and waited
     * for once it has passed, so that what fails in `check` is what is reported.
     *
     * The display itself is turned a quarter, as a hand turning a tablet turns it. Not by asking the activity for an
     * orientation: an app that targets API 36 is not let have one on a display 600 dp wide or more (Android 16's
     * behaviour changes, "Ignore orientation, resizability, and aspect ratio restrictions"), which is where the panes
     * are tried.
     */
    private fun turned(check: () -> Unit) {
        val start = orientation()
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val rotation = displayRotation()
        try {
            automation.setRotation((rotation + 1) % 4)
            compose.waitUntil(10_000) { orientation() != start }
            check()
        } finally {
            automation.setRotation(rotation)
            automation.setRotation(UiAutomation.ROTATION_UNFREEZE)
        }
        compose.waitUntil(10_000) { orientation() == start }
    }

    /** How the display is turned now, one of `Surface.ROTATION_0` to `ROTATION_270`, which `UiAutomation.setRotation` takes. */
    private fun displayRotation(): Int {
        val displays = InstrumentationRegistry.getInstrumentation().targetContext.getSystemService(DisplayManager::class.java)
        return displays.getDisplay(Display.DEFAULT_DISPLAY).rotation
    }

    /** The orientation of the configuration the activity is shown with. */
    private fun orientation(): Int {
        var now = Configuration.ORIENTATION_UNDEFINED
        scenario.onActivity { now = it.resources.configuration.orientation }
        return now
    }

    // MARK: a wide screen's two panes, tried only on a window 840 dp wide or more and skipped on any other

    private fun assumeTwoPanes() {
        assumeTrue("two panes need a window 840 dp wide", screens.widthDp() >= 840)
    }

    /** Whether a node is in the pane at the window's right, 400 dp wide, rather than on a sheet over the middle. */
    private fun inThePane(node: SemanticsNodeInteraction): Boolean {
        var density = 1f
        scenario.onActivity { density = it.resources.displayMetrics.density }
        val width = compose.onRoot().fetchSemanticsNode().size.width
        return node.fetchSemanticsNode().boundsInRoot.left >= width - 400 * density - 1
    }

    /** How many windows there are with something of the app's in them: the activity's, and a sheet, a dialog or a menu. */
    private fun windows() = compose.onAllNodes(isRoot()).fetchSemanticsNodes().size

    /**
     * Two reservations of the list in the order it shows them, each with a title that no other row has and that is no
     * part of another's, so that what has a title can be counted: the row, and the pane's title while it is open.
     */
    private fun twoReservations(): Pair<String, String> {
        val titles = RecBridge.reservations.value!!.sections.flatMap { section -> section.rows.map { it.title } }
        val alone = titles.filter { title ->
            titles.count { it == title } == 1 && titles.none { it != title && (it.contains(title) || title.contains(it)) }
        }
        return alone[0] to alone[1]
    }

    private fun count(title: String) = compose.onAllNodesWithText(title).fetchSemanticsNodes().size

    private fun reservationRow(title: String): SemanticsNodeInteraction {
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(title))
        return compose.onNode(hasText(title) and hasClickAction())
    }

    /** The reservations, read and with the recorder's line gone, opened at the reservation titled `title`. */
    private fun openReservation(title: String) {
        reservationRow(title).performClick()
        compose.waitUntil(10_000) { count(title) == 2 }
        compose.waitUntilAtLeastOneExists(hasText("予約を削除") and isEnabled(), 30_000)
    }

    /**
     * 予約を削除 at the pane's foot, pressed by its own action and not by a touch. The reservation's window reads its
     * programme's summary and details a moment after the rest, once it has looked the programme up, and they go above
     * the button: on a window 800 dp tall they take a button that was in sight below the pane's foot, and a touch
     * aimed at it then goes nowhere. Nothing on the screen says that read is over, and it is the model's, Swift's,
     * which the rule's idling knows nothing of. The button is pressed by a touch where a programme is reserved and
     * deleted again.
     */
    private fun deleteInThePane() {
        compose.onNodeWithText("予約を削除").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
    }

    private fun theReservations() {
        destination("予約").performClick()
        compose.waitUntilAtLeastOneExists(aTimeAndALength, 30_000)
        compose.waitUntil(30_000) { RecBridge.reservations.value?.line?.isEmpty() == true }
    }

    /**
     * A programme tapped opens beside the list, not on a sheet, and the list stays with the row marked as the one
     * open; another day has the programme no more, and the pane says again that nothing is open.
     */
    @Test fun onAWideScreenAProgrammeOpensBesideTheListAndAnotherDayClearsIt() {
        assumeTwoPanes()
        openTheDemo()
        // Today, whatever day the guide was left at.
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        compose.onNodeWithText(NothingOpenedSays.programme).assertExists()
        compose.onAllNodesWithText("放送中")[0].performClick()
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        assertTrue("the programme is not in the pane", inThePane(compose.onNodeWithText("開始")))
        compose.onAllNodesWithText(NothingOpenedSays.programme).assertCountEquals(0)
        compose.onAllNodesWithText("放送中")[0].assertIsDisplayed()
        compose.onNode(hasText("放送中") and isSelected()).assertExists()

        compose.onNodeWithContentDescription("次の日").performClick()
        compose.waitUntilDoesNotExist(hasText("開始"), 10_000)
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.programme), 10_000)
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
    }

    /**
     * Another reservation tapped takes the place of the first in the pane, with nothing of the first carried over: its
     * delete asks about the second. キャンセル deletes nothing, and the back key clears the pane.
     */
    @Test fun onAWideScreenAnotherReservationTakesThePlaceOfTheFirstWithNothingCarriedOver() {
        assumeTwoPanes()
        openTheDemo()
        theReservations()
        val (first, second) = twoReservations()
        openReservation(first)
        openReservation(second)
        assertTrue("the first is still in the pane", count(first) == 1)
        deleteInThePane()
        compose.waitUntilAtLeastOneExists(hasText("この予約を削除しますか？"), 10_000)
        // The question says the second, beside its row and the pane's title; nothing says the first but its row.
        val saying = { title: String -> compose.onAllNodes(hasText(title, substring = true)).fetchSemanticsNodes().size }
        compose.waitUntil(10_000) { saying(second) == 3 }
        assertTrue("the question is not about the second alone", saying(first) == 1)
        compose.onNodeWithText("キャンセル").performClick()
        compose.waitUntilDoesNotExist(hasText("この予約を削除しますか？"), 10_000)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntil(10_000) { count(second) == 1 }
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.reservation), 10_000)
    }

    /**
     * While what is open in the pane is held, another row, the top app bar, the navigation rail and the back key do
     * nothing; let go, they do again. The hold is set here as the pane sets it from the model's while a request of
     * the sheet's own is out (`PaneHold`): the demo's recorder answers in 120 ms, too soon to tap anything in.
     */
    @Test fun onAWideScreenAHeldPaneRefusesAnotherRowTheBarsAndTheBackKey() {
        assumeTwoPanes()
        openTheDemo()
        theReservations()
        val (first, second) = twoReservations()
        openReservation(first)
        // Where they are, found before the hold, under which they offer nothing to be found by.
        val row = reservationRow(second).fetchSemanticsNode().boundsInRoot.center
        val rail = destination("録画").fetchSemanticsNode().boundsInRoot.center
        val menu = compose.onNodeWithContentDescription("並び順を変更").fetchSemanticsNode().boundsInRoot.center
        try {
            compose.runOnUiThread { PaneHold.held = true }
            compose.waitForIdle()
            for (place in listOf(row, rail, menu)) {
                compose.onRoot().performTouchInput { click(place) }
                compose.waitForIdle()
            }
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitForIdle()
            // Only the pane is to be found while it is held: it has the first, and the sort's menu is not open.
            compose.onNodeWithText(first).assertExists()
            compose.onAllNodesWithText(second).assertCountEquals(0)
            compose.onAllNodesWithText("種類").assertCountEquals(0)
            compose.onNodeWithText("予約を削除").assertExists()
        } finally {
            compose.runOnUiThread { PaneHold.held = false }
        }
        compose.waitUntil(10_000) { count(first) == 2 }
        openReservation(second)
        assertTrue("the first is still in the pane", count(first) == 1)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.reservation), 10_000)
    }

    /**
     * A reservation open in the pane, deleted from the list beside it by a swipe, goes from the pane as it goes from
     * the list. Writes only to the demo's invented recorder, which leaving the demo forgets.
     */
    @Test fun onAWideScreenAReservationDeletedFromTheListBesideClearsThePane() {
        assumeTwoPanes()
        openTheDemo()
        theReservations()
        val (first, _) = twoReservations()
        openReservation(first)
        compose.waitUntil(30_000) { RecBridge.reservations.value?.line?.isEmpty() == true }
        reservationRow(first).performTouchInput { swipeLeft() }
        compose.waitUntilAtLeastOneExists(hasText("この予約を削除しますか？"), 10_000)
        compose.onNodeWithText("削除する").performClick()
        compose.waitUntil(30_000) { count(first) == 0 }
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.reservation), 10_000)
        compose.onAllNodesWithText("予約を削除").assertCountEquals(0)
    }

    // A turn of a wide screen to under 840 dp and back, as the tablet goes from its side to upright.

    /**
     * The guide's list scrolled well away from what is on now, where it opens, and a programme open beside it: turned,
     * the programme is on a sheet, the row it was opened from still in sight and nothing on now; turned back, the
     * programme is in the pane again, and the row still in sight. The row is the one scrolled to the top, since a list
     * keeps its place by its first row: one further down may go below a shorter list.
     */
    @Test fun onAWideScreenATurnPutsWhatIsOpenOnASheetAndBackWithTheListWhereItWasScrolled() {
        assumeTwoPanes()
        openTheDemo()
        // 今 answered before the list is scrolled: its answer scrolls the list back to what is on now.
        val asked = RecBridge.guide.value!!.nowRequests
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntil(10_000) { RecBridge.guide.value!!.nowRequests > asked }
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        val programmes = RecBridge.guide.value!!.programmes
        val now = System.currentTimeMillis() / 1000
        val opening = programmes.indexOfFirst { it.ends > now }.coerceAtLeast(0)
        // Halfway from it to the day's end, or to its start: well away from it, with rows enough below to fill the list.
        val index = if (opening < programmes.size / 2) (opening + programmes.size) / 2 else opening / 2
        val far = programmes[index]
        val row = hasText(far.title) and hasText(far.time) and hasClickAction()
        compose.onNode(hasScrollToNodeAction()).performScrollToIndex(index)
        compose.onNode(row).performClick()
        compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
        assertTrue("the programme is not in the pane", inThePane(compose.onNodeWithText("開始")))
        // Nothing on now is in sight: a list made again would open at it.
        compose.onAllNodesWithText("放送中").assertCountEquals(0)
        turned {
            compose.waitUntil(10_000) { windows() == 2 }
            compose.waitUntilAtLeastOneExists(hasText("開始"), 10_000)
            compose.onNode(row).assertIsDisplayed()
            compose.onAllNodesWithText("放送中").assertCountEquals(0)
        }
        compose.waitUntil(10_000) { windows() == 1 }
        assertTrue("the programme is not in the pane again", inThePane(compose.onNodeWithText("開始")))
        compose.onNode(row).assertIsDisplayed()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.programme), 10_000)
    }

    /**
     * A pick made in the pane -- 毎回録画 turned from しない to 毎日 -- is what the sheet shows once the device is turned,
     * and the pane once it is turned back: the same window, where one opened again would start at しない. Nothing is
     * reserved; the guide is put back to today whatever happens.
     */
    @Test fun onAWideScreenAPickMadeInThePaneIsStillPickedAfterATurn() {
        assumeTwoPanes()
        openTheDemo()
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        try {
            compose.onNodeWithContentDescription("次の日").performClick()
            compose.waitUntilDoesNotExist(hasText("放送中"), 10_000)
            compose.waitUntilAtLeastOneExists(hasText("04:00"), 10_000)
            compose.onAllNodesWithText("04:00")[0].performClick()
            compose.waitUntilAtLeastOneExists(hasText("録画予約する") and isEnabled(), 30_000)
            val never = hasText("しない") and hasClickAction()
            val daily = hasText("毎日") and hasClickAction()
            compose.onNode(never).performClick()
            compose.onNode(daily).performClick()
            compose.waitUntilDoesNotExist(never, 10_000)
            compose.waitUntil(10_000) { windows() == 1 }
            assertTrue("the pick is not in the pane", inThePane(compose.onNode(daily)))
            turned {
                compose.waitUntil(10_000) { windows() == 2 }
                compose.waitUntilAtLeastOneExists(hasText("録画予約する"), 10_000)
                compose.onNode(daily).assertExists()
                compose.onAllNodes(never).assertCountEquals(0)
            }
            compose.waitUntil(10_000) { windows() == 1 }
            assertTrue("the pick is not in the pane again", inThePane(compose.onNode(daily)))
            compose.onAllNodes(never).assertCountEquals(0)
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.programme), 10_000)
        } finally {
            runBlocking { RecBridge.act { it.guide.goToNow() } }
        }
    }

    /**
     * The question 予約を削除 puts up in the pane is still up once the device is turned, over the reservation now on a
     * sheet: the window's, which one opened again would not have. キャンセル deletes nothing, and turned back, the
     * reservation is in the pane again.
     */
    @Test fun onAWideScreenAQuestionUpInThePaneIsStillUpAfterATurn() {
        assumeTwoPanes()
        openTheDemo()
        theReservations()
        val (first, _) = twoReservations()
        val rows = RecBridge.reservations.value!!.sections.sumOf { it.rows.size }
        openReservation(first)
        deleteInThePane()
        compose.waitUntilAtLeastOneExists(hasText("この予約を削除しますか？"), 10_000)
        turned {
            compose.waitUntil(10_000) { windows() == 3 }
            compose.onNodeWithText("この予約を削除しますか？").assertExists()
            compose.onNodeWithText("キャンセル").performClick()
            compose.waitUntilDoesNotExist(hasText("この予約を削除しますか？"), 10_000)
            compose.waitUntil(10_000) { windows() == 2 }
        }
        compose.waitUntil(10_000) { windows() == 1 }
        compose.waitUntil(10_000) { count(first) == 2 }
        assertTrue("キャンセル deleted a reservation", RecBridge.reservations.value!!.sections.sumOf { it.rows.size } == rows)
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.reservation), 10_000)
    }

    /**
     * The day's menu, open in the top app bar with nothing open beside the list, is still open once the device is
     * turned, and once it is turned back; the back key closes it.
     */
    @Test fun onAWideScreenAMenuOpenInTheTopAppBarIsStillOpenAfterATurn() {
        assumeTwoPanes()
        openTheDemo()
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        compose.onNodeWithText(NothingOpenedSays.programme).assertExists()
        val guide = RecBridge.guide.value!!
        compose.onNode(hasText(guide.days[guide.day]) and hasClickAction()).performClick()
        // The menu's 今: the top app bar's has it only as its description.
        val now = hasText("今") and hasClickAction()
        compose.waitUntilAtLeastOneExists(now, 10_000)
        compose.waitUntil(10_000) { windows() == 2 }
        turned {
            compose.waitUntil(10_000) { windows() == 2 }
            compose.onNode(now).assertExists()
        }
        compose.waitUntil(10_000) { windows() == 2 }
        compose.onNode(now).assertExists()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntil(10_000) { windows() == 1 }
        compose.onAllNodes(now).assertCountEquals(0)
    }

    /**
     * 予約を変更する on a programme of the next day that the demo's recorder holds a reservation of, opened beside the
     * list: 毎回録画 turned from しない to 毎日 on the reservation's own sheet over it is what that sheet shows once the
     * device is turned, over the programme now on a sheet of its own, and once it is turned back. The change is never
     * sent; the guide is put back to today whatever happens.
     */
    @Test fun onAWideScreenAPickMadeOnAReservationsOwnSheetIsStillPickedAfterATurn() {
        assumeTwoPanes()
        openTheDemo()
        compose.onNodeWithContentDescription("今").performClick()
        compose.waitUntilAtLeastOneExists(hasText("放送中"), 10_000)
        try {
            compose.onNodeWithContentDescription("次の日").performClick()
            compose.waitUntilDoesNotExist(hasText("放送中"), 10_000)
            compose.waitUntilAtLeastOneExists(hasText("04:00"), 10_000)
            // Reserved by the demo's recorder from the start, as made by this app and recorded once.
            val title = "みほんスポーツ中継「サンプルリーグ」"
            compose.waitUntil(10_000) { RecBridge.guide.value!!.programmes.any { it.title == title } }
            compose.onNode(hasScrollToNodeAction())
                .performScrollToIndex(RecBridge.guide.value!!.programmes.indexOfFirst { it.title == title })
            compose.onNode(hasText(title) and hasClickAction()).performClick()
            val change = hasText("予約を変更する") and hasClickAction()
            compose.waitUntilAtLeastOneExists(change and isEnabled(), 30_000)
            compose.onNode(change).performClick()
            val never = hasText("しない") and hasClickAction()
            val daily = hasText("毎日") and hasClickAction()
            compose.waitUntilAtLeastOneExists(never and isEnabled(), 30_000)
            compose.waitUntil(10_000) { windows() == 2 }
            compose.onNode(never).performClick()
            compose.onNode(daily).performClick()
            compose.waitUntilDoesNotExist(never, 10_000)
            // Changed on the sheet, which offers to send it.
            val send = hasText("変更をレコーダーに送る") and hasClickAction()
            compose.waitUntilAtLeastOneExists(send, 10_000)
            compose.waitUntil(10_000) { windows() == 2 }
            turned {
                compose.waitUntil(10_000) { windows() == 3 }
                compose.onNode(daily).assertExists()
                compose.onAllNodes(never).assertCountEquals(0)
                compose.onNode(send).assertExists()
            }
            compose.waitUntil(10_000) { windows() == 2 }
            compose.onNode(daily).assertExists()
            compose.onAllNodes(never).assertCountEquals(0)
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitUntil(10_000) { windows() == 1 }
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
            compose.waitUntilAtLeastOneExists(hasText(NothingOpenedSays.programme), 10_000)
        } finally {
            runBlocking { RecBridge.act { it.guide.goToNow() } }
        }
    }

    // MARK: the remote

    /** The remote's round button on the screen in front. */
    private val remoteButton = hasTestTag("remote-button")

    /** The one line the remote says beside its power's button, while it says anything. */
    private val remoteLine = hasTestTag("remote-line")

    /** The remote, opened from its button on the screen in front, read and settled where it opens. */
    private fun openTheRemote() {
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(remoteButton, 20_000) }
        compose.onNode(remoteButton).performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasTestTag("remote-power"), 10_000) }
        compose.waitForIdle()
    }

    /** The remote closed by the back key, as a person closes it, the sheet and the panel alike. */
    private fun closeTheRemote() {
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitUntilDoesNotExist(hasTestTag("remote-power"), 10_000)
    }

    /** Whether something matching comes within `millis`: for what is to stay away, waited for as long. */
    private fun comesWithin(matcher: SemanticsMatcher, millis: Long): Boolean =
        runCatching { compose.waitUntilAtLeastOneExists(matcher, millis) }.isSuccess

    /** What the remote's line says, for a failure to name: its words, or nothing while it says none. */
    private fun whatTheLineSays(): String =
        compose.onAllNodes(remoteLine).fetchSemanticsNodes().joinToString(" / ") { node ->
            node.config.getOrNull(SemanticsProperties.Text).orEmpty().joinToString("") { it.text }
        }

    /** Where a node's top is in its own window. */
    private fun top(node: SemanticsNodeInteraction): Float = node.fetchSemanticsNode().positionInRoot.y

    /**
     * Whether the keys are to stay where they are as the line comes: at the largest font scales the line goes under the
     * row with the power's button, and the keys move with it (Remote.kt, `PowerRow`).
     */
    private fun keysStayAsTheLineComes(): Boolean {
        var scale = 1f
        scenario.onActivity { scale = it.resources.configuration.fontScale }
        return scale < 1.5f
    }

    /**
     * The remote's round button is on each of the five tabs once there is a recorder, and opens the remote there. A key
     * pressed on the demo's recorder, which is on, says nothing, and the back key closes the remote.
     */
    @Test fun theRemoteOpensFromEveryTabAndAKeyOnTheDemosRecorderSaysNothing() {
        openTheDemo()
        for (tab in listOf("番組表", "検索", "予約", "録画", "設定")) {
            destination(tab).performClick()
            withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(remoteButton, 20_000) }
            compose.onNode(remoteButton).assertIsDisplayed()
            openTheRemote()
            val home = hasTestTag("remote-key-home")
            withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(home and isEnabled(), 10_000) }
            compose.onNode(home).performClick()
            val said = comesWithin(remoteLine, 3_000)
            assertFalse("$tab: the key said 「${whatTheLineSays()}」", said)
            closeTheRemote()
        }
    }

    /**
     * The recorder's power: its button puts the demo's recorder in standby, which the remote then says beside the
     * button, the keys staying where they were. A key pressed then asks before the recorder is switched on. キャンセル
     * sends nothing: the recorder is still in standby, and the key asks again. 電源を入れる switches it on, and the line
     * goes.
     */
    @Test fun theRemoteAsksBeforeItSwitchesTheDemosRecorderOn() {
        openTheDemo()
        openTheRemote()
        val home = compose.onNodeWithTag("remote-key-home")
        val before = top(home)
        compose.onNodeWithTag("remote-power").performClick()
        val standby = "レコーダーは待機中です。ボタンを押すと、電源を入れるかを尋ねます。"
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(remoteLine and hasText(standby), 20_000) }
        compose.waitForIdle()
        if (keysStayAsTheLineComes()) assertEquals("the keys moved as the line came", before, top(home), 1f)

        val question = hasText("レコーダーの電源を入れますか？")
        home.performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(question, 20_000) }
        compose.onNode(hasText("キャンセル") and hasClickAction()).performClick()
        compose.waitUntilDoesNotExist(question, 10_000)
        compose.onNode(remoteLine and hasText(standby)).assertExists()
        home.performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(question, 20_000) }

        compose.onNode(hasText("電源を入れる") and hasClickAction()).performClick()
        compose.waitUntilDoesNotExist(question, 10_000)
        withTheScreenOnFailure { compose.waitUntilDoesNotExist(remoteLine, 60_000) }
        withTheScreenOnFailure {
            compose.waitUntilAtLeastOneExists(hasTestTag("remote-key-home") and isEnabled(), 10_000)
        }
        home.performClick()
        assertFalse("the recorder was not on after 電源を入れる", comesWithin(question, 3_000))
        assertEquals("the key said 「${whatTheLineSays()}」", 0, compose.onAllNodes(remoteLine).fetchSemanticsNodes().size)
        closeTheRemote()
    }

    /**
     * With the demo's television added, the remote is turned to it by its choice of device: its buttons are the
     * television's, the volume's among them, and its power's button puts it in standby, which the remote then says,
     * the keys staying where they were.
     */
    @Test fun theRemoteTurnsToTheDemosTelevision() {
        openTheDemo()
        registerTheDemosTelevision()
        destination("番組表").performClick()
        openTheRemote()
        val device = hasTestTag("remote-device")
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(device, 20_000) }
        compose.onNodeWithTag("remote-key-options").assertExists()
        compose.onAllNodes(hasTestTag("remote-key-volumeUp")).assertCountEquals(0)

        compose.onNode(hasText("テレビ") and hasClickAction() and hasAnyAncestor(device)).performClick()
        // Once the television's link has read the keys it lists, which it does as it connects after the registration.
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasTestTag("remote-key-volumeUp"), 20_000) }
        compose.onNodeWithTag("remote-key-volumeDown").assertExists()
        compose.onNodeWithTag("remote-key-mute").assertExists()
        compose.onAllNodes(hasTestTag("remote-key-options")).assertCountEquals(0)

        compose.waitForIdle()
        val volume = compose.onNodeWithTag("remote-key-volumeUp")
        val before = top(volume)
        compose.onNodeWithTag("remote-power").performClick()
        val standby = "テレビは待機中です。電源を入れると、ほかのボタンが使えます。"
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(remoteLine and hasText(standby), 20_000) }
        compose.waitForIdle()
        if (keysStayAsTheLineComes()) assertEquals("the keys moved as the line came", before, top(volume), 1f)
        closeTheRemote()
    }

    /** In the guide's grid the zoom buttons stand to the left of the remote's button, centred on its height, apart. */
    @Test fun theGridsZoomButtonsStandBesideTheRemotesButton() {
        openTheDemo()
        inTheGrid {
            withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(remoteButton, 20_000) }
            var density = 1f
            scenario.onActivity { density = it.resources.displayMetrics.density }
            val remote = compose.onNode(remoteButton).fetchSemanticsNode().boundsInRoot
            for (label in listOf("表示を縮小", "表示を拡大")) {
                val zoom = compose.onNode(hasContentDescription(label) and hasClickAction()).fetchSemanticsNode().boundsInRoot
                assertFalse("$label at $zoom met the remote's button at $remote", zoom.overlaps(remote))
                assertTrue("$label was not left of the remote's button", zoom.right <= remote.left)
                assertEquals("$label was not centred on the remote's button", remote.center.y, zoom.center.y, density)
            }
        }
    }

    /**
     * On a wide screen the remote stands from its button over the list, as the iPad's popover does, with a reservation
     * open in the pane beside the list: it ends left of the round button and left of where the pane begins, is whole
     * on the screen, and once closed the pane still shows the reservation.
     */
    @Test fun onAWideScreenTheRemoteStandsOverTheListAndLeavesThePane() {
        assumeTwoPanes()
        openTheDemo()
        theReservations()
        val (first, _) = twoReservations()
        openReservation(first)
        var density = 1f
        scenario.onActivity { density = it.resources.displayMetrics.density }
        val root = compose.onRoot().fetchSemanticsNode()
        // The pane, 400 dp, and its divider, 1 dp, at the window's right.
        val paneBegins = root.positionOnScreen.x + root.size.width - 401 * density
        val button = compose.onNode(remoteButton).fetchSemanticsNode()
        assertTrue("the remote's button was over the pane", button.positionOnScreen.x + button.size.width <= paneBegins)

        openTheRemote()
        val panel = compose.onNodeWithTag("remote-panel").fetchSemanticsNode()
        val panelEnds = panel.positionOnScreen.x + panel.size.width
        assertTrue("the remote, ending at $panelEnds, met its button at ${button.positionOnScreen.x}",
                   panelEnds <= button.positionOnScreen.x)
        assertTrue("the remote, ending at $panelEnds, was over the pane, which begins at $paneBegins", panelEnds <= paneBegins)
        assertTrue("the remote was off the screen's left", panel.positionOnScreen.x >= root.positionOnScreen.x)
        assertTrue("the remote was off the screen's top", panel.positionOnScreen.y >= root.positionOnScreen.y)
        closeTheRemote()
        assertTrue("the pane no longer showed the reservation", count(first) == 2)
        // By where it is laid out, not by what of it is in sight (`inThePane`): on a window 800 dp tall the delete is
        // below the pane's foot, under the reservation's summary and details, and what is out of sight has no bounds.
        val delete = compose.onNodeWithText("予約を削除").fetchSemanticsNode()
        assertTrue("the delete, at ${delete.positionInRoot.x}, was not in the pane",
                   delete.positionInRoot.x >= root.size.width - 401 * density)
    }

    /**
     * On a wide screen, the remote open on its panel goes onto a sheet as the device is turned and back onto a panel as
     * it is turned back, with the page it was turned to: the one window to the model goes with it.
     */
    @Test fun onAWideScreenTheRemoteOpenWhenTheDeviceIsTurnedKeepsItsPage() {
        assumeTwoPanes()
        openTheDemo()
        openTheRemote()
        compose.onNodeWithTag("remote-panel").assertExists()
        compose.onNode(hasText("数字と色") and hasClickAction() and hasAnyAncestor(hasTestTag("remote-page"))).performClick()
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasTestTag("remote-key-num1"), 10_000) }
        turned {
            compose.waitUntilDoesNotExist(hasTestTag("remote-panel"), 10_000)
            withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasTestTag("remote-key-num1"), 10_000) }
            compose.onNodeWithTag("remote-power").assertExists()
        }
        withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(hasTestTag("remote-panel"), 10_000) }
        compose.onNodeWithTag("remote-key-num1").assertExists()
        closeTheRemote()
    }

    @Test fun leavingTheDemoSaysNoRecorderIsAddedAndOffersTheSearch() {
        openTheDemo()
        // The strip's 終了, held while the model is at work on the demo's recorder, as on iOS.
        compose.waitUntilAtLeastOneExists(hasText("終了") and isEnabled(), 20_000)
        compose.onNodeWithText("終了").performClick()
        compose.waitUntilAtLeastOneExists(hasText("レコーダーが追加されていません"), 20_000)
        compose.onNodeWithText("レコーダーを探す").performClick()
        compose.waitUntilAtLeastOneExists(hasScrollToNodeAction(), 10_000)
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("サンプルデータで試す"))
        compose.onNodeWithText("サンプルデータで試す").assertExists()
    }

    /**
     * A screen's coroutine that has waited for an answer made on another thread -- as each of the model's is, on a
     * thread of Swift's -- goes on on the main thread, as in the app (the rule's dispatcher, above). Asked of a
     * coroutine in a view of the test's own beside the app's, composed as the app's screens are; answered from the
     * test's thread a moment after the coroutine says it waits, by which time it has suspended.
     */
    @Test fun aScreensCoroutineGoesOnOnTheMainThreadOnceAnotherThreadHasAnswered() {
        val answer = CompletableFuture<Unit>()
        val waiting = AtomicBoolean(false)
        val wentOnOn = AtomicReference<Thread>()
        scenario.onActivity { activity ->
            val view = ComposeView(activity)
            view.setContent {
                LaunchedEffect(Unit) {
                    waiting.set(true)
                    answer.await()
                    wentOnOn.set(Thread.currentThread())
                }
            }
            activity.addContentView(view, ViewGroup.LayoutParams(1, 1))
        }
        compose.waitUntil(10_000) { waiting.get() }
        Thread.sleep(100)
        answer.complete(Unit)
        compose.waitUntil(10_000) { wentOnOn.get() != null }
        assertTrue("went on on ${wentOnOn.get().name}", wentOnOn.get() === Looper.getMainLooper().thread)
    }
}
