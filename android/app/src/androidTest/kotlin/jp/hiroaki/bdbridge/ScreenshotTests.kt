package jp.hiroaki.bdbridge

import android.graphics.Bitmap
import android.view.KeyEvent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Takes the Google Play pictures from the demo, as the iOS app's `ScreenshotTests` takes the App Store's: the invented
 * recorder, television and guide (`DemoLineUp`, shared by both apps), so that nothing in a picture is anybody's.
 *
 * It does nothing in an ordinary run: every test is skipped unless the instrumentation argument `shots` is `1`, which
 * `android/scripts/screenshots/capture.sh` passes. The pictures are written as `<name>.png` into the directory the
 * Android Gradle plugin names in `additionalTestOutputDir`, and it copies them to the build's outputs after the run.
 * A phone takes its set (`thePhonesSet`) and a window 840 dp wide or more its own (`theTabletsSet`), the same scenes
 * under the same names, with a row open in the pane beside its list where the iOS iPad set does it.
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class ScreenshotTests {
    /** The rule as the demo's tests have it, and for the same reason (see `DemoTests.compose`). */
    @get:Rule val compose = createEmptyComposeRule(AndroidUiDispatcher.Main)
    private var scenario: ActivityScenario<MainActivity>? = null
    private val screens by lazy { DemoScreens(compose, scenario!!) }

    @Before fun openTheApp() {
        assumeTrue("set the instrumentation argument shots=1 to take the pictures", arguments("shots") == "1")
        forgetWhatTheAppKeeps()
        scenario = ActivityScenario.launch(MainActivity::class.java)
    }

    @After fun closeTheApp() {
        val opened = scenario ?: return
        // The demo is left as the reader leaves it, which takes its television away too.
        runBlocking {
            withTimeout(30_000) {
                while (RecBridge.devices.value?.demo != false) {
                    RecBridge.act { it.devices.leaveDemo() }
                    delay(200)
                }
            }
        }
        opened.close()
    }

    @Test fun thePhonesSet() {
        assumeTrue("shots=1 is not given", arguments("shots") == "1")
        assumeTrue("a window 840 dp wide or more takes the tablet's set", screens.widthDp() < 840)
        takeTheSet(wide = false)
    }

    @Test fun theTabletsSet() {
        assumeTrue("shots=1 is not given", arguments("shots") == "1")
        assumeTrue("a narrower window takes the phone's set", screens.widthDp() >= 840)
        takeTheSet(wide = true)
    }

    private fun takeTheSet(wide: Boolean) {
        screens.openTheDemo()
        // What the model keeps between tests, put back as the demo's tests expect it: the guide as a list at the scale
        // it had, and the recordings as a list.
        val scale = RecBridge.guide.value!!.layout.scale
        try {
            theGuideAsAGrid(wide, scale)
            theGuideAsAList()
            aProgramme(wide)
            theReservations(wide)
            theRecordingsAsAList(wide)
            theRecordingsInGroups()
            theRecordersConditions()
            theSearch()
            theTelevision()
        } finally {
            runBlocking {
                RecBridge.act { it.guide.keepScale(scale) }
                RecBridge.act { it.guide.showAs(false) }
                RecBridge.act { it.recordings.chooseMode("list") }
            }
        }
    }

    // MARK: the scenes, in the iOS set's order and under its names

    /**
     * 01. The guide as a grid, zoomed right out so that as much of the evening as the screen holds is on it, at now: the
     * guide here opens at what is on air, where iOS can be told an hour. A tablet has a block open beside it, the
     * evening's drama on サンプルテレビ where it is on air and any block on air otherwise.
     */
    private fun theGuideAsAGrid(wide: Boolean, scale: Double) {
        val smallest = RecBridge.guide.value!!.layout.smallest
        runBlocking {
            RecBridge.act { it.guide.keepScale(smallest) }
            RecBridge.act { it.guide.showAs(true) }
        }
        waitFor(hasContentDescription("リスト表示にする"), 10_000)
        waitFor(hasText("サンプルテレビ"), 10_000)
        val onAir = hasContentDescription("放送中", substring = true) and hasClickAction()
        waitFor(onAir, 10_000)
        if (wide) {
            val drama = hasContentDescription("サンプルテレビ", substring = true) and onAir
            val block = if (compose.onAllNodes(drama).fetchSemanticsNodes().isNotEmpty()) drama else onAir
            compose.onAllNodes(block)[0].performClick()
            waitFor(hasText("開始"), 10_000)
        }
        shoot("01_guide_grid")
        if (wide) closeWhatIsOpen(hasText("開始"))
        runBlocking { RecBridge.act { it.guide.keepScale(scale) } }
    }

    /** 02. The guide as a list: logos, genres, what is set to record, and the description under each programme. */
    private fun theGuideAsAList() {
        runBlocking { RecBridge.act { it.guide.showAs(false) } }
        waitFor(hasContentDescription("表形式で表示"), 10_000)
        waitFor(hasText("放送中"), 10_000)
        shoot("02_guide_list")
    }

    /**
     * 03. A programme and what a reservation of it would be, reached through the search, the one route to a named
     * programme that does not depend on the time of day. The demo's television is registered, so that the sheet offers
     * both devices, and taken away again after the picture. A tablet has it beside the results.
     */
    private fun aProgramme(wide: Boolean) {
        screens.registerTheDemosTelevision()
        screens.destination("検索").performClick()
        waitFor(hasText("番組表を検索"), 10_000)
        compose.onNode(hasSetTextAction()).performTextInput("遠い灯台")
        putTheKeyboardAway()
        waitFor(howManyProgrammes, 30_000)
        val found = hasText("遠い灯台", substring = true) and hasClickAction() and !hasSetTextAction() and aDay
        waitFor(found, 10_000)
        compose.onAllNodes(found)[0].performClick()
        waitFor(hasText("録画予約する") and isEnabled(), 30_000)
        waitFor(hasText("予約先"), 30_000)
        // The sheet asks the recorder whether anything clashes; the answer is the line worth having in the picture.
        waitFor(hasText("時間が重なる予約", substring = true) and !hasText("確認中", substring = true), 30_000)
        shoot("03_program")
        closeWhatIsOpen(hasText("録画予約する"))
        clearTheSearch()
        screens.takeTheDemosTelevisionAway()
    }

    /** 04. What the recorder is going to record, the recorder's own おまかせ reservations among them. A tablet opens the weekly drama. */
    private fun theReservations(wide: Boolean) {
        screens.destination("予約").performClick()
        waitFor(aDay, 30_000)
        waitFor(hasText("ひかりの街", substring = true), 30_000)
        compose.waitUntil(30_000) { RecBridge.reservations.value?.line?.isEmpty() == true }
        if (wide) {
            compose.onAllNodes(hasText("ひかりの街", substring = true) and hasClickAction())[0].performClick()
            waitFor(hasText("予約を削除") and isEnabled(), 30_000)
        }
        shoot("04_reservations")
        if (wide) closeWhatIsOpen(hasText("予約を削除"))
    }

    /** 05. What is on the disk, as a list. A tablet has the newest episode of the drama open beside it. */
    private fun theRecordingsAsAList(wide: Boolean) {
        runBlocking { RecBridge.act { it.recordings.chooseMode("list") } }
        screens.destination("録画").performClick()
        waitFor(startsWithADayAndATime, 30_000)
        waitFor(hasText("空色パズル", substring = true), 30_000)
        if (wide) {
            compose.onAllNodes(hasText("ひかりの街」第４話", substring = true) and hasClickAction())[0].performClick()
            waitFor(hasText("この録画を削除"), 30_000)
        }
        shoot("05_recordings")
        if (wide) closeWhatIsOpen(hasText("この録画を削除"))
    }

    /** 06. The same recordings gathered into programmes. */
    private fun theRecordingsInGroups() {
        runBlocking { RecBridge.act { it.recordings.chooseMode("groups") } }
        waitFor(hasText(" 番組", substring = true), 10_000)
        waitFor(hasText("ひかりの街", substring = true), 10_000)
        shoot("06_groups")
        runBlocking { RecBridge.act { it.recordings.chooseMode("list") } }
    }

    /** 07. The recorder's own keyword recording, which the app can read and write. */
    private fun theRecordersConditions() {
        screens.destination("予約").performClick()
        waitFor(aDay, 30_000)
        waitFor(hasContentDescription("おまかせ・まる録") and isEnabled(), 30_000)
        compose.onNodeWithContentDescription("おまかせ・まる録").performClick()
        waitFor(hasText("サンプル劇場", substring = true), 30_000)
        waitFor(hasContentDescription("条件を追加") and isEnabled(), 30_000)
        shoot("07_rules")
        pressBack()
        waitFor(aDay, 10_000)
    }

    /**
     * 08. The search finding a programme by a name in its cast, which only its details carry. The keyboard is put away
     * first: a picture of a keyboard over the results would show nothing of them.
     */
    private fun theSearch() {
        screens.destination("検索").performClick()
        waitFor(hasText("番組表を検索"), 10_000)
        compose.onNode(hasSetTextAction()).performTextInput("みほん花子")
        putTheKeyboardAway()
        waitFor(howManyProgrammes, 30_000)
        waitFor(hasText("みほん花子", substring = true) and !hasSetTextAction(), 30_000)
        shoot("08_search")
        clearTheSearch()
    }

    /**
     * 09. The settings scrolled to the television's part, with the demo's television registered. The demo's television
     * is kept in memory only, so it is added here, as a reader adds it, and the demo's end takes it away.
     */
    private fun theTelevision() {
        screens.registerTheDemosTelevision()
        // The settings are a lazy list, which makes a row only as it is scrolled to: the last row of the television's
        // part is scrolled to first, so that the part is there to wait for, and then its model's row is brought to the
        // top and the list drawn back a little, to show the heading above it.
        val settings = compose.onNode(hasScrollToNodeAction())
        settings.performScrollToNode(hasText("テレビを外す"))
        waitFor(hasText("テレビを外す"), 10_000)
        settings.performScrollToNode(hasText("KJ-SAMPLE"))
        settings.performTouchInput {
            swipe(Offset(centerX, height * 0.3f), Offset(centerX, height * 0.5f), 400)
        }
        compose.waitForIdle()
        waitFor(hasText("KJ-SAMPLE"), 10_000)
        shoot("09_television")
    }

    // MARK: plumbing

    private fun arguments(key: String): String? = InstrumentationRegistry.getArguments().getString(key)

    private fun waitFor(matcher: SemanticsMatcher, timeoutMillis: Long) =
        screens.withTheScreenOnFailure { compose.waitUntilAtLeastOneExists(matcher, timeoutMillis) }

    private fun pressBack() {
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    }

    /** What a scene opened, a sheet or the pane beside the list, closed with the back key, as a person closes it. */
    private fun closeWhatIsOpen(marker: SemanticsMatcher) {
        pressBack()
        compose.waitUntilDoesNotExist(marker, 10_000)
    }

    /** The search emptied, so that its field is as the demo's tests find it. */
    private fun clearTheSearch() {
        compose.onNodeWithContentDescription("消去").performClick()
        waitFor(hasText("番組表を検索"), 10_000)
    }

    /** The keyboard put away if it is up: the back key does that and nothing else, and goes back when none is up. */
    private fun putTheKeyboardAway() {
        val up = {
            var visible = false
            scenario!!.onActivity {
                visible = ViewCompat.getRootWindowInsets(it.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true
            }
            visible
        }
        compose.waitForIdle()
        if (up()) {
            pressBack()
            compose.waitUntil(10_000) { !up() }
        }
    }

    /**
     * The picture of the whole display, status bar included -- the script has cleaned that -- written as `<name>.png`
     * into the directory the Android Gradle plugin collects from. A list animates in as a screen opens, and a picture
     * on the first frame catches it half drawn, so the screen is let settle in real time too.
     */
    private fun shoot(name: String) {
        compose.waitForIdle()
        Thread.sleep(1_200)
        compose.waitForIdle()
        val directory = arguments("additionalTestOutputDir")
            ?: throw AssertionError("additionalTestOutputDir is not given: run this through capture.sh, which has Gradle give it")
        File(directory).mkdirs()
        val picture = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
            ?: throw AssertionError("$name: the display could not be captured")
        File(directory, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
