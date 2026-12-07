# The iOS app

- `RecorderKit/` — the recorder-facing Swift package: protocols, decoders, the HTTP client and the guide
  cache. No UI, and testable from the command line. See its own README.
- `RecBridgeModel/` — a Swift package of its own beside it, depending on it: the app's model below, which the app
  imports (`RecBridgeModel/Sources/RecBridgeModel`), public as far as the app uses it, with what only an iPhone
  has handed in (`Surroundings`).
- `BDBridge/` — the app itself: SwiftUI, five tabs, no server in the middle. What the screens share is
  `AppModel`, in `RecBridgeModel`: its state and its start in `AppModel.swift`, and what it does in extensions
  beside it, one file to a concern (`AppModelSession`, `AppModelSetup`, `AppModelGuide`, `AppModelReservations`,
  `AppModelRecorderRules`, `AppModelRecordings`, `AppModelTV`). The screens' own rules are the model's as well,
  where tests hold them: a programme's, a reservation's and a recording's sheet as the reader works them
  (`ProgramSheetState`, `ReservationSheetState`, `TitleSheetState`), the search (`SearchState`), the reservations'
  screen (`ReservationsState`: what a row's swipe asks, the one alert, how old a list is said to be), the recordings' screen (`RecordingsState`: its three views and what the
  title says in each, what a row's swipe offers and asks, the one alert), a programme's sheet with its selection and bulk runs (`GroupSheetState`), the
  duplicates (`DuplicatesState`), the recorder's own keyword conditions and the form for a new one
  (`RecorderRulesState`, `RecorderRuleSheetState`), the channels' screen (`ChannelsState`), the recorder's part of
  the settings (`RecorderSettingsState`), the television's sheets and its part of the settings (`TVRegisterState`,
  `HelperRegisterState`, `TVSettingsState`), the tutorial (`WelcomeState`: what holds its buttons and when a recorder
  chosen there has answered), what an empty screen says and the words and holds of its buttons
  (`AppModelEmptyScreens.swift`, `AppModel.Offer`), and the guide grid's rules that are not drawing (`GuideGridDay`, `GuideGridScale`, `GuideMark`, `GuideGenre`; the points and the scrolling stay in `GuideGridView`), with the
  words the sheets say alike (`SheetWords`: the rows' labels, the buttons of the question before a delete and of a
  report, and how a mode and a repeat are worded), the settings' words (`SettingsWords`, the recorder's part's on
  `RecorderSettingsState`, the television's and its sheets' on `TVSettingsState`, `TVRegisterState` and
  `HelperRegisterState`, and the words of 番組表を更新 on `AppModel`), the words of the screen that says what the
  television speaks (`TVCapabilitiesWords`), the guide's words (`GuideWords`, the stations' screen's own on
  `ChannelsState`), the tabs' names (`TabWords`), the words the reservations' list and the recordings' say alike (`ListWords`, each list's
  own on `ReservationsState` and `RecordingsState`, a recording's swipe's on `AppModel.TitleSwipe`, a programme's page's on `GroupSheetState`, the job bar's on `BulkJob`, the duplicates' on `DuplicatesState`, and the keyword conditions' list's and form's on `RecorderRulesState` and `RecorderRuleSheetState`), the disclaimer's words (`Disclaimer`) and the tutorial's (`Tutorial`, but for the three that say iPhone or name the
  system's question, which the view keeps); the SwiftUI views lay them out and hand them the reader's presses. The connection to each device -- when it is
  asked, woken, made sure of, looked for at another address and given up on -- is RecorderKit's `DeviceLink`
  with the device's driver (`RecorderDriver`, `TVDriver`); what the link tells the app is told to a host of
  the device's own (`LinkHost`), and what it reaches on the network is the model's to give it
  (`LinkEnvironment`, in `AppModelSession` and `AppModelTV`). What an operation is made of, whichever device it
  is asked of, is the link's too (`DeviceLink.run`): the check before it, which says why a device is not to be
  asked, clearing the line of what went wrong when it goes through, and what each kind of failure says and
  leaves behind. Each device's read of its reservations, which is its driver's, stands on it, and every other
  operation is written on its parts. A device's line is written by the package alone -- the link and the driver
  -- and taken down by its host as it lets the device go; a search for devices leaves both lines as they are.
  What goes wrong with the phone's own cache is on a line of the phone's own (`AppModel.phoneProblem`), and why
  テレビを外す left the television in place is that button's answer (`AppModel.whyTheTelevisionStays`).
  The recorder's host (`RecorderHost`) is made once with the model and its link and kept for as long as the
  model is: the recorder's link is never dropped, and takes a newcomer up in the middle of an attach. It answers
  the link (`RecorderLinkHost`: what only a recorder's link asks -- its cache, its MAC and where it was read,
  another recorder taking its place -- beside what any link asks), holds the recorder's line and the strip's
  flag for another recorder, and holds what the recorder said as one object (`RecorderSaid`: the
  reservations, the recordings, the keyword conditions, the duplicates with their ticks and texts, the strip's
  report), which letting go of a recorder replaces whole (`forgetWhatTheRecorderSaid`). An entry that reads the
  recorder notes the object in play as it begins and keeps what it read on that one, so a list read for a
  recorder let go of meanwhile is kept where no screen reads it. What is the phone's -- the cache, the queue on
  screen, the demo, the settings, the lines of what is under way -- stays the model's, and the host reaches it
  through the model. The television's host (`TVHost`) is made and let go of with the television's link, so
  what a television said goes with it, and nothing has to empty it; the link lets go of its device first
  (`DeviceLink.forgetTheDevice`), so nothing that waits on its clients is sent.
  The recorder's driver sends what waits for it in the phone's queue and deletes a row of it, makes, changes
  and deletes its reservations, and asks what a new one would clash with, as well (`RecorderDriver.reservations`,
  `refreshReservations`, `sendWhatWaits`, `resend`, `deleteWaiting`, `reserve`, `update`, `cancel`,
  `conflicts`), each by the rules a television's driver keeps. Six of those steps are the same on both devices
  -- the list read, the list pulled down, a delete, a change, a reservation, a waiting row sent again -- and both
  drivers answer them through one protocol (`ReservationDriver`, a change and a reservation taking one request
  value, `ReservationTerms`); both hosts' entries for them are one text over it, in the package (`DeviceHost`, in
  RecorderKit's `DeviceHost.swift`), with what still differs between the hosts as a hook each answers for itself:
  where a list is kept, and what follows a reservation and a sending again. Every one of the six opens the cache
  before it asks, whichever device it is for (`openCache`, which each host answers with `AppModel.start`); only the read a connect makes as it reaches a device,
  which may not wait for that, and the one a television's waiting-row delete makes in the queue's turn read with
  nothing before them (`readReservationsNow`). `AppModelReservations` picks the host by the row's device
  (`deviceHost(for:)`) and does nothing else: a reservation goes to the device the programme's sheet named, a
  change (`change`), a delete
  (`cancel`) or a waiting row sent again (`resend`, and `sendAgain` for a screen that says what it came to) to
  the device that holds the row; it puts the two devices' lists together for the screens. A waiting row's delete
  (`deleteWaiting`) is not one of the six: the recorder's is its host's, the television's a step of its driver's
  the model hands what it holds. The recorder's recordings -- the list with the free space, a recording's
  details, protect, delete, playback and power -- and its own keyword conditions, read, added and deleted, are
  its driver's steps as well (`RecorderDriver.titles`, `detail`, `protect`, `delete`, `play`, `powerOn`,
  `recorderRules`, `addRule`, `removeRule`, and `refresh` for a pull-down; in `RecorderRecordings.swift` and
  `RecorderConditions.swift`), by the same rules, and the recorder's host asks for them and keeps what comes
  back; `AppModelRecordings` and `AppModelRecorderRules` keep the sorts and filters, and hand the entries over.
  So is the recorder's side of a run over many recordings -- the bulk delete, the bulk protect and the scan for
  duplicates: when a run may begin and go on, what is asked for one recording, why it stopped and the free space
  as it ends (`beginRun`, `mayGoOn`, `delete(_:in:)`, `protect(_:_:in:)`, `text(of:in:)`, `end`, in
  `RecorderRuns.swift`), and so is the loop with its job (`BulkRuns.swift`), which the recorder's host starts when a
  run may start and gives the app's hold on a step (`RecorderHostRuns.swift`). So is
  the guide fetched by hand and after a connect (`refreshGuideByHand`, `refreshGuide`, in `RecorderGuide.swift`),
  which `AppModelGuide` asks for and puts on screen. And so are the recorder's two runs with no screen, the
  overnight run and the Shortcuts action's sending (`refreshWithNoScreen`, `sendWithNoScreen`, and what each
  says, in `RecorderNoScreen.swift`): the model keeps the entries the system calls, the magic packet and the
  record of what was told (`NoScreenRuns.swift`, handed what a run reaches of its platform, `NoScreenSurroundings`),
  and `BackgroundWork`, `Notify` and `SendWaitingIntent` the task's registration and schedule, the posting of
  notifications and the Shortcuts action.
  A television, once added in the settings, has a link of its own beside the recorder's, with a `TVDriver` and
  its host (`AppModelTV` makes and drops them), so that neither device's silence, trouble or work is the
  other's. Sending what waits in the phone's queue for the television is the driver's too
  (`TVDriver.sendWhatWaits`): the host asks for it when the link says to, and keeps what it came to for the
  strip, which says it after what the recorder's sending came to (`AppModel.queueReport`). So are the recordings
  on the television's USB disk (`TVRecordings.swift`: the list with its disk, whether the two add up, the wait for
  a list that may still be coming, protect, delete, each write going only after the list just read shows the same
  uri, start and title): the host keeps the rows, `AppModelRecordings` puts them with the recorder's in one list
  (`allTitles`) and hands a write to the device that holds the row, and a bulk run is one loop
  (`BulkRuns.swift`) that asks each row's driver (`RunDriver`), holds only the devices it has rows of, and has the
  television's list read as it ends. The screens read
  either host through the model's own names: `problem(for:)`, `isBusy(for:)`, `staleSince(for:)`, and the
  recorder's lists, job and strip under the names they had when the model held them. The app's tests read the
  recorder's host through the same names, and the television's host also directly (`model.tvHost`).
  What the screens say of what waits is chosen in the model, where a test can hold it:
  the device a waiting row names and what the reservations tab says under the rows (`deviceSaid`,
  `whatWaitsSays`, whose sentences are the queue's, `PendingQueue.whatWaits`), and which one line the strip at
  the top of every screen shows, its words and its button, when that is held and what a press and a close do
  (`AppModel.strip`, `Strip.says`, `Strip.offer`, `AppModel.Offer`, in `AppModelStrip.swift`; the view that draws
  it, with its icons, is in `BDBridgeApp.swift`). What
  the app knows of the recorder and of the link to it -- described, unreachable, given up on, being woken -- is
  `SessionState`, which changes only by what happened to it; the screens read it through `AppModel`.
- `BDBridgeTests/` — the few tests that need the app itself: the Keychain's, the guide grid's and the app's
  own (`TheAppsOwnTests`). The model's unit tests are the model package's (`RecBridgeModel/Tests/RecBridgeModelTests`,
  below).
- `BDBridgeUITests/` — the demo's UI tests (`DemoModeTests`, below) and the App Store screenshots, which skip
  themselves unless `BDBRIDGE_SHOTS` is set.
- `project.yml` — the Xcode project is generated from this by XcodeGen, and committed (see below).

The app is called **RecBridge**; the target, the scheme, the product and the bundle identifier keep the name it
was first published under, `BDBridge`. `BDBridge.xcodeproj` and `BDBridge/Info.plist` are generated by
XcodeGen from `project.yml` and committed all the same: Xcode Cloud checks the repository for a project before
it runs any script of ours, and a clone that builds without a generation step is worth the ten lines of random
identifiers that move when they are regenerated. Run `xcodegen generate` after editing `project.yml`, and
commit what it writes. `scripts/icon.swift` draws the icon into the asset catalogue and
is the only place the artwork exists, so run it after changing the drawing.

The app is universal: `TARGETED_DEVICE_FAMILY` is `"1,2"` in every configuration, and a version released with the
iPad cannot go back to iPhone only. On a regular width, which is an iPad's, a row of the guide, the search, the
reservations or the recordings opens in a column beside its list (`.inspector`, put inside the tab's
`NavigationStack`, laid out by `inspectorColumn` and kept by `OpenRow`, in `BDBridge/OpenRow.swift`); on a compact
width, which every iPhone has, it opens in a sheet as before. The row's state is made by the screen and handed to
either form, so a window that turns between the two widths moves it from one to the other as it stands.

## Build and run

```
brew install xcodegen
cd app && xcodegen generate
open BDBridge.xcodeproj
```

## The privacy manifest

`BDBridge/PrivacyInfo.xcprivacy` declares that nothing is collected and nothing is tracked, and names the
one required-reason API in either target: `UserDefaults`, reason `CA92.1` (a defaults database only this app
can see). If another such API is ever used -- file timestamps, disk space, system boot time, the active
keyboard -- it has to be added there.

**Do not put comments in it.** Apple's validator refuses a manifest that is not well-formed XML, with
`ITMS-91056` and a rejected build, and a comment containing `--` is not well-formed. `plutil -lint` accepts
such a file happily; the pre-commit hook parses it strictly instead. Whatever wants explaining goes here or
in `docs/privacy.md`.

## Screenshots for the store

`scripts/screenshots/capture.sh <simulator udid>` takes them, on the same demo the tutorial offers
(RecorderKit's `DemoRecorder` and `DemoLineUp`, turned on in the app by `DemoData`, the model's, or with
`-demoData 1`). No recorder, no real programmes, nobody's recordings. See `scripts/screenshots/README.md`.

## The demo

`DemoRecorder`, RecorderKit's, answers the app's requests out of its own lists, made from the package's
invented stations and their days (`DemoLineUp`), with the XML a BDZ-FBT4100 really sends, and remembers what
is done to it, so a reservation made in the demo turns up in the list. The demo gives it an invented USB disk
with recordings of its own, so that what a home with one sees can be seen there; made without one, as the tests
make it, it is a home with no USB disk. It is in the shipped
build, offered at the end of the tutorial and in the settings, because the first thing the app asks for is a
recorder on the network and not everybody has one to hand — an App Store reviewer least of all. Its guide goes
in `guide-demo.sqlite3`, and ending the demo deletes that file and puts the previous recorder back. Choosing a
recorder from inside the demo — an address typed in — ends it as well, and keeps the recorder chosen rather
than the one from before (`AppModel.adopt`). `BDBridgeUITests/DemoModeTests` is there to keep both true. The
demo's search asks the demo's own two addresses alone, at both ports, where only the invented recorder answers at
its port and the invented television at port 80 (`DemoDevices`), and reads neither the Wi-Fi nor the search's
session, so nothing goes on the LAN and the system's question about the local network is never raised in the
demo; the recorder is listed 使用中, and chosen, the demo goes on. A real device is found once the demo has ended
(`ScanTests`). The demo's dramas list an invented cast in their details, the
same two names a recording's text gives, so the search by a name can be tried without a recorder; the same
tests do. They also read the guide's list at an accessibility text size, where the time goes above the title
and the line under it wraps as one text. The demo's automatic reservations carry the recorder's own creator id,
1100, so the list marks them おまかせ, and one reservation marked 重複 has another at the same hours for its sheet to
name. The tests pin the guide's broadcasting type and the two sort orders with launch arguments
(`-guideBroadcasting td -reservationSort time -recordingsSort newest`), since the app keeps them between
launches and a test that switched to CS would otherwise start the next one there.

The demo has a television too, which it starts without: the default demo, the screenshots' among them, is a
home with a recorder alone, and its screens are that home's. The demo's search lists it, `KJ-SAMPLE` at
192.0.2.64 (`DemoLineUp.television()`: the package's `DemoTV`, on, receiving every station of the demo's guide by
its service id and name, listing what it records under the guide's titles, holding one recording of its
own from the start, as if set with its remote, two days ahead, and with invented recordings on a disk that adds
up, in the shapes a real one gave them). Tapped, it is registered as a real one is with
its panel on, by its number, which the sheet says, since there is no panel to read it from; from then on the
demo is a home with both, and a programme can be reserved on it, its repeat changed and the reservation
deleted, its recordings protected and deleted among the recorder's, or the television taken away again. It is the
model's for as long as the demo lasts, and in memory
alone (`demoTV`, `demoTVCredentials`, `demoTVHost`): the real television's address, MAC, Keychain item and key
file, and what the runs with no screen told of it, are neither read nor written in the demo, and nothing in it
asks the system about notifications for that television. In the demo every request to a television goes
through the model's own `televisionTransport`, which reaches the demo's television at its address and nothing
anywhere else, and which hands the demo's address nothing but silence once the demo is over, so that a link of
the demo's let go of with a request still to make reaches nobody; such a link looks at nothing on the LAN
either. Ending the demo lets go of the demo's link first -- the real one's is made from what is saved right
after, which a link left in place would stop -- and then of the television, its registration and a
registration of it under way; what waited for it goes with the demo's guide, and the real television comes
back connected, with nothing asked of the reader. A launch with the demo on has no television, and opening the
demo's guide deletes what waited for one (`DemoLineUp.seed`). `DemoTelevisionTests` holds that on the model, and
`testTheDemosTelevisionIsFoundReservedAndGoesWithTheDemo` walks it on the screens.

## The model's tests

`RecBridgeModelTests`, in the package, tries `AppModel` as the app makes it at launch with a recorder saved,
without a phone, a simulator, a recorder or the network: `swift test` runs it on a Mac, and the package's
Android check on an emulator. The model takes what it reaches beyond itself as one value, `Surroundings`
(`RecBridgeModel/Sources/RecBridgeModel/Surroundings.swift`): the defaults it keeps the address and the screens' choices in, the folder its
databases go in, how a request reaches the recorder, which network it takes itself to be on, and whether it may
put anything on the LAN by itself -- the magic packet, the look at the local network permission, the search for
a recorder the router has moved, the watch on the network -- or ask about notifications, and how long the
recorder's client pauses before sending a 503 again, a request to the recorder waits at most while another of
the link's clients has one out at the same address (`wireWaitLimit`), and a write to the cache waits for
another connection's.
And what the search begun by レコーダーとテレビを探す reaches: the interfaces it looks round, the transport its requests go
through, the pause between the single requests it makes after a look that was turned away, and where it writes
its log. The app passes `Surroundings.app` and nothing else. A test builds its model on a `Bench`: a defaults
suite and a temporary folder that are thrown away afterwards, no pause before a 503 is sent again, a moment's
wait at most for another client's request at the same address, an invented
recorder as the transport -- RecorderKit's `DemoRecorder`, which answers at once unless it is given the demo's
pace, a `SilentRecorder` that answers nothing, one that is at home or not as the test says and may refuse the
calls named to it, one with a broadcast on its disk twice, something that answers and is no recorder, and
recorders that each say which they are, one of which can start answering as another or stop saying which, be
busy when asked who it is, hold or ignore requests of one kind, or answer a request of one kind as the test
tells it -- a fault with one of the recorder's own codes, a 503, a list a moment behind itself (`answer`,
`beBusy`, `beAMomentBehind`), and say afterwards what it heard and in what order (`heard`) and what the last
request of one kind carried (`elements(of:)`) -- and a network it changes when the phone is meant to have
moved. A bench's phone is on no Wi-Fi until a test puts it on one (`joinWiFi`): a /24 of addresses reserved for
documentation, whose requests go to the bench's `Subnet` -- by address and port, the recorders the test put
there at the recorder's port and the televisions at port 80, and nobody anywhere else, who times out, or
refuses at both ports of the addresses the test names (`refusing`) -- and nowhere else; it says what was asked
of each address, its port and its method (`askedAt`). A test can take the phone off that Wi-Fi again
(`leaveWiFi`) or put it on another; can have the subnet turn every request away at once, as the system may
behind its question, all but those to one address it lets through unasked, as the system does a DNS server or a
proxy on the local network (`turnEverythingAway(but:)`); can hold the requests, from now or once so many more
have gone by, all but those to one address if it names one (`hold(after:but:)`); and can hold the pause before
each single request a search makes after a look that was turned away (`holdTheSingleRequests`). It says what
the one look at the local network permission comes to at an address given for a television -- allowed, unless the
test has the system keep the app off (`permissionLookSays`) -- and holds each wait for the permission that follows
until the test ends it (`permissionComes`), as one does that the permission ends; the app's own surroundings hand
the model the links' look and wait instead.
`Bench.model(recorders:)` puts a device of its own at each address, for a test that chooses another recorder,
and `Bench.modelWithNoRecorder()` is the app at its first launch. `aBench()` hands a test a bench that is
thrown away when it ends, and what the tests wait for and look at over and over is beside it: `untilIdle`,
`untilConnected` and `untilGivenUp`, and `expectEqual` and its kin, which check a value that has to be awaited
in the line that reads it. Nothing leaves the machine. So what the link does on the LAN itself -- the packet
before the first ask, the wait for the local network permission, the search for a recorder or a television the
router has moved -- is tried in RecorderKit instead (`DeviceLinkTests`), where the link is handed a world of
the test's own; the television's search there is the package's own (`TVDiscovery.find`), its requests sent to
the devices the world has at each address, so that which television it takes is decided by the code the app
runs. A television is the package's invented one (`DemoTV`), here and there (`TVLinkTests`,
`TVReservationTests`, `QueueWithATelevisionTests`, `TVDriverTests`, `TVNoScreenTests`). All of these hand the
client a transport of their own; what `URLSession` itself does with an answer -- it sends a request again for a
401 that asks for a password, and follows a redirect, which a television's session does not -- is tried against
a server on the loopback (`URLSessionTransportTests`).

What they try is what went wrong once and was only ever seen on a phone: `start()` and a search returning
while the recorder says nothing, and the first connect finishing with one that answers (the launch that
waited on itself); the line on screen clearing once overlapping work has finished, including the order that
left it stuck; a reservation made while offline going to the queue and to disk without the recorder being
asked; a recorder given up on not being asked again -- by coming back to the app, the network watcher or
a screen's list -- until the network changes; the app reconnecting when the Wi-Fi comes back, whether the
phone's address arrives after the report of it or the Wi-Fi went and came back while a request was out; and
the Shortcuts action sending what is waiting, leaving it where it was when the recorder says nothing, and not
asking the recorder at all when nothing is waiting (`SendWaitingTests`). A test of something that used to wait
for ever fails after a few seconds rather than waiting with it.

`FunnelGateTests`, `ReservationGateTests` and `QueueGateTests` were written as gates rather than rules, and so
were `RunGateTests` and `NoScreenGateTests` after them. The recorder's
operations were to move out of the model and into RecorderKit with the app behaving as it did, and each of
these pinned what the app did then -- what an operation says and leaves behind when it goes through, is
refused or meets silence; how a reservation is found again before it is changed or deleted; what becomes of
the queue of waiting reservations and in what words -- so that the same can be shown afterwards with the
test's body unchanged. That includes behaviour nobody would choose, and a test says so where it holds some.
They ask only what a screen asks and read only what a screen reads, and the sentences they compare with are
written out once, in `Bench` (`Said`): one of them is stored on the rows of the phone's queue and counted by
being equal to it, so a letter changed there is a row no longer counted. A reservation made, kept or changed
on the recorder is asked for through `Bench` as well, by what it does (`reserveOnTheRecorder`, `keptJustNow`,
`changeOnTheRecorder`) and through the entries the screens use, so that when the recorder's operations move
only those bodies change. The recorder's reservation operations have all moved into its driver so -- making
a reservation and keeping it on the phone, changing one, and deleting one, which the gates ask through the
model's own entry (`cancel`) -- and the gates reach the driver through the screens' entries as they did: a row
of another device, which no screen sends the recorder, is put to the driver's own door
(`RecorderDriver.update`), and that is the one branch of those bodies that changed. One assertion went with
the reservation: the one that looked at the side channel a kept row used to be set in for a screen
(`queued`), which is gone. The funnel's own body has moved already, onto the link (`DeviceLink.run`), with
these as they were: what its parts are is tried in RecorderKit (`LinkPartsTests`), and that the app still does
the same with them is what the gates show. So has the sending of the queue: its loop asks the device to send a
row (`QueueTarget`) and its sentences are beside its outcome, both tried in RecorderKit (`QueueTargetTests`,
`QueueSentenceTests`, `DeviceSeamTests`).

Once the recorder's reservation operations had moved, they were brought to the rules a television's keep, a
behaviour at a time, each change a commit of its own whose message says what changes for the reader, what is
sent more or less, and which assertions it rewrote and why. The gates hold the new rules from then on, and
where a gate's doc said it held something nobody would choose "as it is today", the change that ended it
rewrote the doc. New gates were added beside them for each change, seen failing on the code before it where
the code before could fail them; the views' holds (a sheet held while its request is out, the swipes held
while the recorder works) are reached by no test. The bench's recorders answer as the test says in more ways
for them: a list a moment behind after a change as after a delete, a recorder held and let go of one kind of
request at a time (`letGo(only:)`), and a queue that is saved to and cannot be read back (`QueueUnreadable`).

The recordings', playback's, the power's and the keyword conditions' operations went the same way: gates first
(`FunnelGateTests` above all, beside `SessionRuleTests`, `USBDiskChoiceTests` and `WhichRecorderCheckTests`),
then the moves into the driver with no test's body changed, then the rules a commit at a time. The bench asks
these writes through helpers named by what they do (`protectARecording`, `deleteARecording`,
`playARecording`, `turnTheRecorderOn`, `addACondition`, `removeACondition`), which note why one was not done
for `whyNotJustNow`, as the reservations' do. What the driver turns away at its doors, with no app around it,
is tried in RecorderKit (`RecorderRecordingsTests`), and so is playing a recording in standby, whose steps
moved from the client to the driver, with what the steps ask first and say that needs no screen: a single
delete's question, a condition's read before its delete, playback's silence. The views' holds -- a recording's
and a condition's sheet held while its own request is out, the recorder's buttons held while the recorder works,
a recording's sheet closing once its recording is no longer listed -- are reached by no test.

The recorder's work over many recordings, its guide and its two runs with no screen went the same way, and with
the guide the last of the app's funnel went (`AppModel.run`): gates first -- `RunGateTests` for the bulk delete,
the bulk protect and the scan for duplicates, `NoScreenGateTests` for the overnight run and the Shortcuts
action, the guide's in `FunnelGateTests`, and `BenchRecorderTests` for the bench's own recorder, so that no gate
passes because the fake said something other than it was told -- then the moves with no test's body changed,
then the rules a commit at a time. The bench's recorder lets the request of a kind that it has held longest go
by itself (`letTheFirstGo(of:)`), so that a test can stand between two requests of one kind, and can hold a copy
of one broadcast for a scan to find (`haveACopy`); what a night told is read from a record that has each telling
by the time it returns (`Tellings`); and the cache's own table can be put out of reach, for an owner that cannot
be read (`MetaOutOfReach`). A test that holds a file of the guide lets it go in its teardown: the turn for
fetching the guide is the process's, and one left held would keep every later test's refresh waiting.

What the driver decides with no app around it is tried in RecorderKit: a run's asking and one recording's
requests, and the guide's step with its doors (`RecorderRecordingsTests`); the refresh, its turn, which types it
fetches and what cancelling it leaves (`GuideRefreshTests`, `GuideStalenessTests`); a guide's writes against a
cache made over to another recorder (`GuideStoreTests`); that nobody joins a check that has ended
(`LinkPartsTests`); a round acting on a row only as it read it, for either device
(`ReasonWrittenMeanwhileTests`), and what a round that stops counts as held behind its stop
(`HeldBehindAStopTests`); the one attempt a run with no screen makes at the recorder, the packet's place in each
run, the sentences of a round and the rule of what is told once in the recorder's words (`NoScreenReachTests`);
and what a night and an action hand over of it, and keep back once the cache is another recorder's
(`RecorderToldOnceTests`). What the screens go by for a run's buttons is the model's, and held in `RunGateTests`
(`canStartARun`, `canAlterARecording`, `scannedForDuplicates`); the views that read those, the line under what a
run came to in the job bar and the two alerts of 番組表を更新 are reached by no test. Nor is what the app hands the
entries the system calls (below).

`QueueWithATelevisionTests` holds what a television being saved changes about the queue. Its words: each
sentence then says which device the reservations went to, on the strip and in the Shortcuts action's answer.
`Said`'s sentences take the device's word for that, and with none they are the ones the gates compare with.
And the sending: a reservation waiting for the television goes when the app connects to it, as the
television's work and none of the recorder's, in a home whose recorder never answers as well; the strip says
what became of each device's reservations in one line, neither sending writes over what the other's said,
and one close takes both, as leaving the app does; and with only the television's waiting, the recorder's
sending puts up no line and waits for nothing. And the app's side of the two things a reader asks for about a
reservation the television does not hold yet. A programme reserved on the television through its host is the
television's work and none of the recorder's: what it came to is handed back, the list read after it is
kept, the queue on screen is read again, and nothing of it goes on the strip. もう一度送る goes to the device
the row waits for: on a television's row the recorder is asked nothing, the strip says what became of it, the
queue on screen is read again though no round ran, and a reason that is the reader's consent is not taken
off as the recorder's sending again would take it. What the reservations tab needs of the model is held
there as well: what a row sent again from it came to, handed back beside what the strip is told, which is
added to what the strip has unread with no sentence said twice; the device each waiting row says, and what
is said under the rows, by the devices they wait for; and that a television is taken away together with what
waits for it and nothing else, and stays when that cannot be deleted. And which line the strip shows, a
state at a time: in the order it has always had in a home with a recorder alone, the television's lines
after the recorder's, and last the line for a disk that is away while a reservation waits for it. And what
the programme's sheet asks of the model: where a reservation can go, by the devices saved and by what each
holds or has waiting, with nothing asked of a television, and the real one offered nowhere in the demo; the one entry, which
reserves on the device named and on no other, the recorder's through its driver, and answers in the value both
devices answer with; and the yes and the no at the question before a reservation that would stop
another from recording -- the yes the consent to what the question named and silent on the strip for a
reservation asked for just now, the no taking that row off and leaving one that waited before. How a
reservation or a sending to a television goes step by step, and what each way it can stop leaves and says,
is tried in RecorderKit (`TVDriverTests`). And the runs with no screen, on the app's side: the Shortcuts
action's answer for each pair of what the two devices came to; the screens and the action at once making a
television's reservation once; what a run tells, read from the queue as the run left it; all of it forgotten
on a registration again and on the television taken away, but for what a run that waited for the queue's turn
across one registration or two finds, and another device answering kept across 外す for the registration after,
which forgets it, and no registration asked for in what is told once after a round refused for a cookie that had
changed under it, registered again or renewed, whose refusal the action's answer still says and after which the
stop told before is carried on; what a run that learnt nothing carried on, and what a run with no round found,
before a registration forgotten with it, and what such a run found late with no stop told before to carry on kept
under the registration its round began under; a registration the phone could not keep said so, with nothing
forgotten; the warning of rows not yet there forgotten once a sending of the app's own or a reservation made by
hand leaves none of them waiting, a forgetting asked for real before the demo began made of the real queue, and one
asked in the demo not made though the demo has ended by its turn; 外す and the delete of a television's row waiting
for the action's sending, and a row that sending made said as made and not as deleted -- with the app's link unable
to read the list too, and with the row still waiting after its create's answer was lost -- but not one dropped as
over, nor one gone with the television; a recorder's row deleted the same way, waiting for that sending and said
made when the sending made it; and the identifiers of the television's two notifications. What such a run asks of a
television, in what order, and what it tells once, and which of its notices a registration again or 外す takes away
and what they keep, is tried in RecorderKit (`TVNoScreenTests`).

`SessionRuleTests` holds the rules about being connected, one test to a rule, so that the model can be taken
apart without any of them changing: only silence is given up on, not a recorder that answers busy; a recorder
that refuses what is only shown is still connected; a list is read once the recorder has answered, not the
moment it describes itself; silence on any request leaves the app offline, and no screen asks again; a
reservation whose round meets silence before its create is kept to go by itself (one whose create met silence
is held for the reader, `QueueGateTests` and `ReservationGateTests`); one asked for while the
recorder is being made sure of waits for that answer, and is queued unsent when the answer is silence; the
queue is sent when the recorder answers again; the reader asking tries again on the same network; a connect
tries once, and once more when the network changed under it; becoming active without having been away does not
connect; nor does coming back within a minute of an answer. And the rules about choosing another recorder:
another address forgets what the last recorder said -- its description, its lists and their filters, the sets
of copies and their ticks, the job that last ran on it, what the screens were saying about it -- before the
new one is asked; the recorder chosen is read for itself; an address that answers without describing itself is
not taken for the last recorder; the address in use, chosen again, forgets nothing and connects again, spelled
in another case as well; what waits to be sent stays, and is not sent to a recorder that has not said who it
is; pulling the reservations down, and asking for one to be sent again, connect when nothing can be written to
the recorder -- the app not connected, or connected from before a reconnect the recorder answered busy;
another recorder cannot be chosen while the last is being made sure of; silence from the recorder left,
arriving late, is not taken for the one chosen; entering the demo forgets the last job as well; and leaving it
with no recorder to go back to leaves nobody to ask. Each was seen to fail with its rule broken, and the
tests' bodies stayed as they were when the connection moved from `AppModel` to RecorderKit; where a rule was
changed since, the commit that changed it names the lines it rewrote.

`WhichRecorderTests` holds the rules about which recorder is answering, the same way, in a file to each theme
beside the one that holds what they share. A recorder is known by what it says it is, not by the address it
answers at. So the recorder the phone knows keeps what the phone holds of it, at another address as well, and
after silence, a later launch or a check that had to wake it: the texts of its recordings, its guide, the
low-space warning given and when the overnight run last fetched, and the queue, which goes to it as before. So
does the first to answer a phone that had not yet written down whose its cache is, whatever MAC is on record
and wherever it was read: nothing is guessed. A recorder that stops saying which it is is still the one known,
and one that never says is written down as nobody.

Another recorder gets nothing that was the first's: its lists are read for itself, the texts go, what the first
gave of the guide goes and is fetched again where the recorder gives the guide (what the television gave
stays), the warning can be given again, and what was waiting is held with a reason, said on the strip
by whichever connect gets that far, until the reader asks for it to be sent again. That holds for a cache
whose first owner could not be written down, since the app knows its lists were the first one's. Another
recorder answering at the address the first one had, with nobody choosing, is found out at the next connect
and read with the app connected throughout; one answering the check before an operation -- at once, or after
a waking -- is sent nothing: a delete asked for then does not go, a reservation is neither sent nor queued, a
job under way is stopped -- and one in front hears the check out before its next step -- with the newcomer
taken up once it has ended, and the screens are told to close what they hold of the last one. That another
recorder answered with nobody choosing it is said on the strip until the reader leaves the app or chooses
one. A cache that cannot be made over to the newcomer is not connected over, and leaves nobody to ask: a
programme reserved then waits. With no screen, the Shortcuts action's sending and the overnight run leave a
recorder the cache is not of alone -- nothing sent, nothing fetched, nothing taken up -- and say so only when
something was waiting, and once. One that answers and cannot be told from the cache's own -- it did not
describe itself, or whose cache this is could not be read -- is left alone too, and not said to be another.
The demo leaves the real recorder's cache as it was.

`ScanTests` presses レコーダーとテレビを探す, which no test could while the search reached for the device's interfaces, the
permission and a session of its own: a press finds the recorder and the television on the bench's Wi-Fi, each
as it answers -- the television while the recorder's answer is still to come -- or nobody, having asked each
address once of each kind, a recorder's description at its port and a television's interface at port 80,
through neither device's link; or says there is no Wi-Fi and asks nobody. What is said is the recorder's own
sentence when recorders are all it found, the television's when it found televisions alone, both in one, or
neither with five causes, the television's among them. With the permission given, a press looks through the
addresses at once, with nothing asked before the look -- no wait, no request to an address fixed beforehand --
and says at once what it found, whatever the app's phase did meanwhile, with no pause and no other request. The
app's own surroundings hand the search a pause that lasts as long as the search asks, and the real session's
transport, where the bench's defaults take no time and reach nobody.

A look that got out and found nobody -- every address silent, or some refusing and the rest silent, or most out
and a few turned away, as when the permission comes while the look goes -- is said at once, with no pause and
no other request, and so is a look that found the recorder though most of it was turned away. (That the
permission can come while a look goes is expected, not seen; if the recorder's request was among the few turned
away before it, nothing found is said, and a press finds it.) The first press
on one phone, as its log had it, is a test of its own: a look of which 252 requests were turned away at once
and one refused, by the address the subnet lets through unasked. It says nothing red: the notice goes up, the
button is live, and the search asks again after each pause, at an address the look saw turned away and never at
the one that refused; when a request gets out the notice comes down, the addresses are looked through again
with the search shown going, and the recorder is found without another press. So it is where the address let
through is silent on the port rather than refusing. That stops after a hundred and twenty such requests, with
the notice up and nothing said, and a press then starts over; the Wi-Fi going meanwhile is said, the phone
moving to another subnet has the look made again there in place of that turn's request, with nothing more asked
of the old one, and a look there that gets out takes the notice down and says what it found; and the screen
going away ends it. The button is held back only while a search is under way with no notice up, and a press
behind the notice starts over. Once a search has said there is no Wi-Fi, or has given up, no search is under
way, which the tests read off the log. The tests tell the model the app's phase as the first screen does
(`activeChanged`, `wentToBackground`): nothing goes by it but the log. One reads the lines the phone's case
writes for the log, the whole course of a first press, and holds that none has an address in it -- not the one
the search asks again -- or anything the recorder said of itself; the phone's case holds how its single
requests came back, in a code or a status, the first turned away and the one that got out.

The same case in a home with both: the address let through refuses the recorder's port and answers port 80
with a page of its own, and the look, counted over both kinds together, is turned away as before. The single
requests are the recorder's, a GET at its port, to an address turned away there, and once let out one look lists
both. Where that address is the first asked and fails at port 80 with a code read as turned away before anything
else has come back, it is still never the address asked again, and no single request reads as let out while
everything else is turned away: the address asked again is kept from the recorder's requests alone. A look that
found a television is said at once whatever its counts, as one that found a recorder is, and the log names no
address and nothing either kind said of itself. A television tapped while the look goes on -- what the sheet
asks of it first -- leaves the look going, and a recorder further up the subnet is listed beside it; a recorder
chosen then stops the look and clears the recorders' list, and the television stays listed. Entering and leaving
the demo clears both lists and what was said, and leaving it stops a look still going there. In the demo a press
asks the demo's own two addresses alone, where only the invented recorder and the invented television answer,
reads no interface, makes no session and takes no way to a television, lists the recorder 使用中 and the
television to be added, with no notice and no pause, and choosing the recorder keeps the demo. And a television
found can be tapped only while none is saved, the saved one listed in use.

`TVLinkTests` holds an address typed for a television while the system keeps the app off the local network: where
nothing answers and the look says the app is kept off, the sheet's notice goes up in place of the address not
answering, and the model waits; once the permission comes the address is asked again by itself, and what the
television hears after that is what a registration sends and nothing else. Closing the sheet during the wait takes
the notice down, and a permission that comes after it has the address asked nothing more. With the permission
given, an address that answers is asked nothing of the permission, and a silent one is said at once, after one look
that does not say the app is kept off and no wait; and in the demo nothing is looked at or waited for.

`DemoTelevisionTests` holds the demo's television beside a real one saved before the demo -- its address and
MAC, a registration it knows, and a record of what the runs with no screen told of it, with rows -- whose
registration is kept in a store that writes down each call made to it, as the Keychain item and its key file
stand in the app: with nothing saved, "as it was" would hold whatever the demo did. In the demo the demo's
television is found at its address, turns a wrong number down and is registered with the one the sheet says;
its own recording is listed under the guide's title and marked in the guide; a programme of the guide reserved
on it is listed under the guide's title, its repeat changed and the reservation deleted, and a reservation
waiting for it is sent; and テレビを外す takes it, its registration and what waits for it away. An address of the
real television's, typed in the demo, says nothing at once. Throughout, the real television hears nothing, its
registration's store is not called, a read included, the bench's way to a television is taken for no address
(`Bench.televisionTransportsMade`), the permission is not looked at, and what is saved of it is as it was --
what was told of it too, which a sending of the app's own would otherwise take a warning away from. Ending the
demo takes its television, its registration, what waited for it and a registration of it under way with it,
and takes none of the real one's into it; the real television comes back connected with no number asked, and
the demo's address reaches nothing, through no way to the LAN. Started again, the demo has no television and
its search lists the demo's to be added. A launch with the demo on has none, and nothing waits for one; and the
demo's television receives every station of the demo's guide.

The wait itself is the package's to try (`LocalNetworkAccessTests`). On connections the tests play: one that is
answered or refused is allowed, and so is one left unanswered until its handshake ran out, with nothing said of
the permission; one kept waiting for the permission is said to be, and stayed on until the system tries it
again, when what it comes to is the answer; one that has come to nothing when the time it is given is up is
said to be held back, once, and still watched, and what it comes to afterwards is the answer, while the time
given ends with the wait, answered or cancelled; one that fails outright is made again a second later, a
hundred and twenty at most, and then the wait gives up, blocked when the last was denied and without a yes when
none came to anything; a wait that is cancelled ends its connection; and no path for another reason ends it
without a word of the permission. Every wait a test awaits has a limit of its own, so that a fault of the wait
fails a test rather than leaving `swift test` waiting. And on this machine's loopback, with the wait's own
connection: refused at once at one address, and at another left unanswered until the two seconds its handshake
is given are up, and not taken for allowed before then, though its path was satisfied from the start; never
made over the mobile network; and ended when it is stopped. The search no longer waits; the link's two watchers
do. The link's one look at the permission is tried there too. On connections the tests play: the first thing
its connection comes to that says anything is the answer -- answered, refused or left unanswered until its
handshake ran out is allowed, kept waiting for the permission is blocked whatever the connection comes to after
it, and no path for another reason is neither --; a path while the connection is set up or on its way is not
taken for one; nothing by the time the look is given, or a connection gone first, is no answer; and a look that
is cancelled says nothing, even with an answer to hand; whichever way it ends, its connection and the time it was
given end with it, and it writes one line for the log: what it read, in the words of the wait's readings, or that it
came to nothing, in its time, before its connection had gone or before it was cancelled, and how long it took. And
on this machine's loopback: allowed at once at the address that refuses, and at the silent one once the handshake
has run out, within the time the look is given by default, which is longer than the handshake. `ScanTallyTests`
holds the rule for a look turned away, by most, case by case: the phone's look, an address let through that is
silent on the port rather than refusing, two such addresses, every address refusing, a look with the permission
given, and each way back as the only request made. It holds the reading of the one request a search sends again, by
the same rule, where a refusal is the request let out, with the status or code it came back with for the log; and
the one address a tally keeps -- the first the system turned away, never one that refused, none in a tally just
made, and in none of its counts; and `URLSessionTransportTests` that a silent address comes back through the real
session as a request that was out: timed out, or cancelled when the search ends it first.

No test here puts a screen up. Where the settings hang the sheet for adding a television -- on the form, and not
on the television's section, where a sheet hung on each of the section's rows went by itself at the first press
(`TVSection`'s comment says so) -- is held by the demo's UI test instead
(`testTheDemosTelevisionIsFoundReservedAndGoesWithTheDemo`), which taps the demo's television in the search's list
and finds the sheet still up two seconds later, as the section under it turns from one form to the other. A test
hosted by the app would have to find a row by its words, and SwiftUI tells UIKit nothing of a row's words until
accessibility is on, for which the system has no public switch there; a UI test finds them in the supported
way.

`TVCredentialStoreTests` and `TVHelperTokenStoreTests` are the only tests that reach the simulator's own: its
Keychain, under a service of the test's own, and key files in a folder of the test's own, all removed when the
test ends; the app's own items and key files are never touched. The first holds where and how the registration is kept
(below, under what works): sealed, the key gone as a deleted app leaves it, the plain item of earlier builds, a
key file that cannot be read, one of another length, and one that cannot be written. The second holds the same of
the helper's token as far as it is the token's own -- sealed, the key gone, the plain token of earlier builds --
and that the token and the registration are removed apart. Not the key file's protection: the simulator enforces
none, and reports the default whatever the file was written with. That, a read before the first unlock, a deleted
app and a restore are a phone's to show.

What they cannot reach is what the model keeps off the network in a test: the magic packet itself -- the
wait for an answer after one is tried, by the tests that save a MAC --, the look at the local network
permission itself and the link's wait for it, and the search for a recorder or a television the router has
moved. The sheet that adds a television reaches the same look and wait through its surroundings, which a test
answers for: what the model does around them is held, not they.
Nor what a screen decides for itself: what sets its list loading,
closing what it holds of a recorder whose lists have gone, and the first screen telling the model each change
of the app's phase. Nor what the app hands the entries with no screen (`NoScreenSurroundings.app`: its own
defaults, folder, sessions, Keychain and notifications), nor the magic packet going onto the LAN, which the tests
put a way of sending of their own in the place of (`NoScreenSurroundings.sendPacket`, `sendingPacketsBy:`), so that
they see it go to both MACs and nothing goes on the network they run on: the entries themselves are tried with
the bench's handed in (`NoScreenEntryTests`: nothing done in the demo or with no recorder saved, the night's order
and the time the settings show, what is posted before what is kept, the packet to both MACs, and the television's
part taken away or out of time; the night's fetch of the television's guide in `GuideSourceTests`), and the work
behind each with its client and cache handed in (`BackgroundWork.refresh`, `BackgroundWork.sendWaiting`, and in
RecorderKit `RecorderDriver.refreshWithNoScreen`, `sendWithNoScreen` and `TVHelperGuide.refreshWithNoScreen`).
The task's registration, its handler and its expiry are in front of those entries, and out of reach.

```
cd app/RecBridgeModel
swift test
```

The few that need the app itself are in `BDBridgeTests` (the Keychain's, the guide grid's and
`TheAppsOwnTests`), which run inside the app, so the app leaves out its own start while it hosts them
(`BDBridgeApp.hostingUnitTests`, from XCTest's `XCTestConfigurationFilePath`): that start would connect to
whatever recorder the simulator last saved, and the overnight task would be registered. The UI tests launch the
app as a process of its own, without the variable, and it starts as it does for anybody.

```
cd app
xcodebuild test -project BDBridge.xcodeproj -scheme BDBridge \
  -destination 'platform=iOS Simulator,id=<simulator udid>' -only-testing:BDBridgeTests
```

The test bundle does not link RecorderKit or the model itself. It uses the copy linked into the app it is loaded into
(`TEST_HOST` and `BUNDLE_LOADER`, which XcodeGen sets from the dependency). A second copy in the bundle would
put two of every RecorderKit type in the process, and the model would not take a `RecorderError` thrown by a
test's recorder for its own.

## Checks against a real television

A television the app does not work with can be read from the app itself: the television's settings have
対応状況を調べる, which asks it, changing nothing, for its model, its power and recording status, whether it
gives a MAC to wake it by, and the versions and methods of each service the app sends to (`TVCapabilities`,
`ScalarClient.capabilities`), and shows them as text to copy and send on. An older television answers error 12 to
a version it does not have -- a 2014 set to version 1.1 of `getStorageList` -- and this says what it has in place
of it. A method listed may still not answer (a television lists `getScheduleList` 1.0 and answers it with error
7), so with the registration the app holds, the app's reads are tried as well, in every version the app may send
them in: the disk, the reservations, the recordings, the stations of each kind of broadcast, and the question a
reservation is checked with, asked of one as the app writes it, which makes nothing. For each it says whether it
answered, how many rows came and how many the app's reader takes, each field with its type, and the forms of the
start and the uri: what the rows are made of, never a title, a station, a time or a MAC. That is what support for
a model is built on; whether its writes go through is not tried there. `LiveTVTests/testWhatTheTelevisionSpeaks`
reads the same from a television on the LAN, with `TV_JAR` for the reads.

What the app relies on of a real television is tried from RecorderKit, by the client and the transport the
app sends with and not by another tool (`LiveTVTests`, every test skipped unless `TV_HOST` names a
television). What is at an address, the registration and the two reads behind it are there, and the look a
connect makes for a television that did not answer where it was saved
(`testFindingTheTelevisionByItsMAC`, the television in standby, which says whether it was found at the address
given, how many addresses were asked and how many seconds that took). So are the
checks with which the three requests that reserve on a television -- its stations, the question of what a
reservation would stop from recording, the create -- meet a real one for the first time: nine of them, run
one at a time in a sitting with the television's owner, in the order written at the head of that file with
what to look at for each. One more is for a television that is switched off. It sends one waiting
reservation the way the app is to send what waits for a television -- through the queue's own flush and the
round the package has for it (`ScalarClient` as a `QueueTarget`, tried in `TVRoundTests`) -- then flushes the
same reservation a second time, which is to find it on the television and send no create, and takes it off.
The app sends those three requests in that round and nowhere else: when a reservation waits in the phone's
queue for the television (below, under the reservations made away from home), as one does once a programme
has been reserved on the television from its sheet.

That check asks for no length of time off, and is one short sitting at any time of day. A television was
seen to answer alike minutes after it was switched off (a script made and deleted reservations on it and
read its stations) and more than five hours after (this client read what needs no registration, the disk
and the list, and renewed its registration), and the app deleted a reservation on one that was off. What
the check adds is the round that ships sent to a real television that is off, by the app's own client and
transport, with the owner looking at the panel, the lamp and the disk. Run about a minute after a
television was switched off, it went through: the first flush had the disk, the list, the stations, the
question, the create and the list each answered and made one row, read back as sent; the second sent the
disk and the list alone and found the row there; the television said it was in standby at the end, and the
owner saw nothing change. Not seen on a real television: one asked for a kind of broadcast it lacks, the
list of stations answered with a code that says a state it is in, and the round's refusals and stops,
which are tried on the invented one.

A check that writes to somebody's television keeps to rules that are written once, in `TVSitting`. It makes
nothing unless it was given leave by name (`TV_WRITE` set to the name of the one test that is run) and the
television says it is on. Before every create it asks the television what the reservation would stop from
recording, and it sends no create that would cost the household a reservation. It reads the list before and
after each create, takes for its own the recordings whose ids are new and that are on the channel it sent
the create for, and deletes exactly those: never by programme, time or title. A row it made stays its own
only while the list has its channel and its programme under its id: an id that has gone to another
reservation is sent no delete, and the check ends with its entry left open. It writes what it is about to
make in a ledger, a file kept out of the repository, before the create is sent, and strikes it out once its
delete was answered and the list shows nothing of it; an entry left open fails every check after it, until
somebody has looked at the television. After silence on a create it sends nothing again: it reads the list
once, deletes a row of its own found there, and reads the list once more to see it gone. It reserves only a
programme twenty hours or more ahead with nothing listed within three hours either side, chosen from a file
of picks written from the recorder's guide beforehand. The viewing reservation two of the checks are about
is the one the owner names by its start (`TV_REMINDER`), never one a check picks for itself. And it says
counts, statuses and codes: never a title, a station's name or an id.

The check for a television in standby makes nothing unless the television says it is in standby, and keeps
the rest. Its create is the round's to send, so the ledger is written before each flush and the list read
before and after it. Which rows are its own goes by a narrower rule than the other checks': the new
recordings on the channel that are of the programme it queued, and none at all after a flush that sent no
create or took none, so that whatever else somebody set meanwhile is left alone and the entry left open.
Whether a flush sent a create it reads from the line described below and not from the queue's word: a row
the round passed over reads the same there whether a create went for it or its question was answered with
an error code and none followed. The question before the create is the round's, which sends none when the
television names any row. It reserves no programme that starts between midnight and five in the morning,
when a station may be off the air: what a television answers a create for those hours has not been seen,
and the check is not for finding that out.

Of each flush it says what was sent, a request at a time: its client is built on a line (`TVLine`) that
keeps the method of each request and the kind of its answer -- answered, an error's code, an HTTP status,
no answer -- and nothing else of either. A second flush that sent a create fails the check, which the
queue's own word cannot show: a row found on the television reads the same there whether a create went for
it or not. Of what the queue said it says the counts and why the round stopped: a reason the round wrote on
a row has the titles of the household's reservations in it, and is said by its kind. As it ends it asks
once more what the television says it is and says that, which fails nothing; after a request that met no
answer it does not ask.

Every check is rehearsed first, in the same order and by the same code, against the package's invented
television (`TVSittingTests`, an ordinary test that needs nothing set), which answers what a real one was
measured to answer the same requests. The household's reservations are put just outside the slots the checks
use and on the very programmes they reserve, and the line to the television can be cut at one request. The
rehearsal fails if a check leaves a row, deletes one it did not make, sends a create a second time or without
the question before it, makes something without leave, or names a programme, a station or a row.

Three more checks are for changing a reservation the television holds, which the app does from a reservation's
sheet (below, under changing a reservation): the request it sends for that (`ScalarClient.changeSchedule`,
`addSchedule` in the version that takes the list's id, with the row sent back as the list gave it and only its
repeat new) meeting a real one, held with the television on. One makes a reservation and changes its repeat a
request at a time -- through every repeat a sheet offers, the same one twice, and a weekday's code that is not
its programme's -- reading each back; then it deletes it and sends the change once more for the id just
deleted, by the path a create goes, which a television was seen to refuse without making anything. One
changes, and changes back, a reservation the owner made with the remote and named by its start, which it never
deletes and which is to read as it began. And one adds a daily repeat by a change to a reservation the day
before two others at its time, to see whether the list marks what that costs on the later day and whether the
question names it. A change writes nothing in the ledger, since it makes nothing; it is sent to no row but the
check's own and the one the owner named; and after silence nothing is sent again. They are rehearsed like the
others, on an invented television that takes a change only as the app writes one: the row as it holds it,
scalar for scalar, a repeat it takes, and a programme id only on a row that has one. Two of the three were
held with the television on. The change in place went through for every repeat a sheet offers, with the id,
the count and every other value of the row kept; another weekday's code was refused with error 7, the row left
as it was; the id just deleted was refused with 41200 and nothing was made; and a daily repeat added by a
change to a reservation the day before two others at its time left the first-made of those two marked in the
list as the one that loses. The check of a reservation made with the remote was not held, there being none to
change, so a reservation made by its times is not changed by the app yet.

One more check changes a reservation with the television switched off, to see whether the app's change goes
through in standby with the panel left dark. It makes one reservation once, changes its repeat to its
programme's own weekday by what the app's change sends -- the list, the change, the list, on the app's own
client -- and back to once, and deletes it. Before anything and after every request it asks what the
television says it is, which is the one reading of the panel there is from the check; it goes no further than
taking off what it made once that is anything but `standby`, and fails then. Its last two lines say whether the
change was taken in standby and whether the television said `standby` throughout. It is rehearsed like the
others, and has not been held yet.

## On a real iPhone

The steps below hold for an iPad as well.

**Only ever done here with a paid membership.** Everything below was carried out with an Apple Developer
Program team, so read the free-account paragraph as an expectation rather than a report.

Apple documents on-device testing with a free Apple Account, at
<https://developer.apple.com/support/compare-memberships/>: ten App IDs, three devices, three apps per
device, and provisioning profiles that expire seven days from issue, so the app has to be built and
installed again each week. The same page says advanced app capabilities need a membership, without saying
which capabilities those are. Nothing here asks for an entitlement — the overnight refresh is the
`UIBackgroundModes` and `BGTaskSchedulerPermittedIdentifiers` keys in Info.plist rather than a capability,
and the local network is a prompt the reader answers — so a personal team ought to be able to sign it. That
has not been tried.

1. Put the team identifier in `app/Signing.local.xcconfig`, which is gitignored:
   `echo 'DEVELOPMENT_TEAM = ABCDE12345' > Signing.local.xcconfig`. Xcode > Settings > Accounts shows
   it once an Apple ID is added there.
2. On the phone, Settings > Privacy & Security > Developer Mode, then let it restart.
3. `xcodegen generate`, open the project, pick the phone, and run it once from Xcode. That first run is
   what registers the device and asks for the certificate; after it, the command line below works.
4. **The first connection needs the recorder awake.** Waking it takes its MAC address, and the recorder is
   the only place an iOS app can learn that from, so a phone that has never reached it has nothing to send
   a magic packet to. After the first connection the address is kept and the app wakes it by itself.
   Somebody who knows the MAC can type it on the settings screen instead and skip the wait.
5. The phone has to be on the same Wi-Fi as the recorder. iOS asks for the local network the first time
   the app looks for it, and the search, turned away behind the question, asks again until it is let out.
   Refusing leaves the app with nothing to talk to; it says so, with a button to its own page in the
   Settings app, where Local Network puts it back, and it carries on by itself once that is switched on.

Once installed:

```
xcrun devicectl list devices
xcrun devicectl device install app --device <udid> <path to BDBridge.app>
xcrun devicectl device process launch --device <udid> jp.hiroaki.bdbridge
```

A device takes the same launch arguments a simulator does, but they have to come after `--` or devicectl
reads them as its own options.

**Going back to an older build.** A build from before a waiting reservation said which device it waits for --
every tagged version up to v0.3.1 -- knows only the recorder. Run on a phone whose queue holds reservations
for a television, it sends them to the recorder. Before putting such a build on a phone that has been
reserving on a television, delete what waits for the television on the reservations tab, or take the
television away in the settings, which deletes it.

**Coming from an earlier TestFlight build.** The builds before the registration was sealed (below, under what
works) kept it in the Keychain as plain JSON. This build reads that item as no registration and leaves it as it
is, so a phone with a television registered says 登録が必要です once: 登録する, with the television showing a
broadcast, asks for the number on its panel once, and the registration made then is sealed over the old item.
The television then lists a second 「RecBridge」 beside the first. An earlier build put back reads the sealed item
as no registration in its turn, and asks for the number again.

The helper's token was kept plain until a later build sealed it as well, and goes the same way: a phone registered
with the helper reads that token as none after the update and is registered again under ヘルパーに登録, with the
number the helper shows. Until then nothing asks the helper, so where the television gave the guide beside a
recorder that gives one, the guide is the recorder's again. The helper lists a second 「RecBridge (iPhone)」 (「RecBridge (iPad)」 from an iPad) beside
the first until that one is taken off there with 取り消す.

## TestFlight

Two scripts, each documented in its own header, and nothing about Apple's websites here:

- `scripts/testflight.sh` archives, signs and uploads from a Mac. It reads the team from
  `Signing.local.xcconfig` and an App Store Connect API key from `TestFlight.local.env`, both gitignored,
  and uses the minute of the upload as the build number.
- `ci_scripts/ci_post_clone.sh` is what Xcode Cloud needs, and it has to sit at the root of the repository:
  it installs XcodeGen, regenerates the project from `project.yml` so a cloud build matches the definition,
  and writes `Signing.local.xcconfig` from the workflow's `DEVELOPMENT_TEAM` and `CI_BUILD_NUMBER`.
- `ci_scripts/ci_pre_xcodebuild.sh` runs `swift test` in each of the two packages, RecorderKit's and the model's,
  before an archive, and a failure fails the build, so nothing goes to TestFlight that the package's tests would
  have stopped. The app's own few tests and the demo's UI tests need a simulator; a Test action in the workflow, which is set up in App Store
  Connect, runs both through the scheme.

`ITSAppUsesNonExemptEncryption` in `project.yml` is what keeps every upload from stopping to ask about
export compliance. The build number comes from the xcconfig rather than `project.yml`, because a setting on
the target would outrank it: `Signing.xcconfig` holds 1, and whatever writes the included file wins.

## Driving it without tapping through it

Four launch arguments exist so that the app can be checked without tapping through it. They do nothing
unless passed, and nobody installing from the App Store can pass them.

```
xcrun simctl launch <device> jp.hiroaki.bdbridge \
  -recorderHost <recorder ip> -startTab search -searchFor ニュース -searchScope recordings

xcrun devicectl device process launch --device <udid> jp.hiroaki.bdbridge \
  -- -recorderHost <recorder ip> -startTab guide
```

`-recorderHost` fills in the address, which is what a fresh install needs before it can do anything;
`-startTab` opens `guide`, `search`, `reservations`, `recordings` or `settings`; `-searchFor <word>` fills
in the search box and `-searchScope guide|reservations|recordings` picks which list it searches.

**A launch argument pins the value for that run.** Anything passed this way lands in `UserDefaults`'
argument domain, which outranks what the app saves, so the address typed into Settings appears to do
nothing while `-recorderHost` is in force. Launch without the flag to use the app normally.

The overnight guide refresh is not one of these. Pause the app in Xcode and, in the console,

```
e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"jp.hiroaki.bdbridge.guideRefresh"]
```

which runs the real task the real way rather than only its body.

## What works

Finding the recorder and the television: one button, レコーダーとテレビを探す, in the tutorial and in the
settings, looks through the subnet the device is on and offers whatever answers as a recorder and whatever
answers as a television, so no address has to be typed. Each address is asked both at once
(`DeviceSearch.scan`): the recorder's `description.xml` at 64220, and the television's `getInterfaceInformation`
at port 80, which needs no registration and carries no cookie; a television is what says its category is `tv`.
At an address where nothing lives each costs its timeout, so together an address takes as long as the slower of
the two, and a look about as long as the recorder's alone: 253 addresses took about six seconds on one phone,
2026-10-06, for the recorder's alone; with both, 48 addresses at once and so 96 requests out, that is still to
be read on a phone. Each kind is listed as its own request answers. The first tap is also what makes iOS ask
about the local network, and the search does not stop at that question: it looks at once, and when what it sent
was turned away behind the question it says nothing of having looked and asks again until it is let out -- so
that one tap finds the recorder and the television.

What a home with a recorder alone sends beyond what it did is one POST of about 80 bytes to port 80 of each
address of each look, its own recorder's included, a port never asked on a BDZ before; what the recorder makes of
it, and whether one in network standby stays so, is to be read on a phone. A router's, a printer's or a NAS's page
on port 80 answers it and is listed as nothing. The search's session is the one every request to a television
goes through (`URLSessionTransport.withoutCookies`), which keeps no cookie and follows no redirect, so a 3xx from
such a page is an answer and nothing goes to an address or a port the search did not choose.

Recorders and televisions are listed apart, 見つかったレコーダー and 見つかったテレビ, each in the order it
answered. A recorder is chosen as before, which stops the search, and in the tutorial closes it once the recorder
answers. A television is tapped while none is saved, and its sheet opens going straight on to テレビに接続 --
the number on its panel when it is on -- the search going on behind it, so that a recorder further up the subnet
is still listed; the tutorial stays up, its button 閉じる once the television is saved. With a television saved,
the found ones are listed and cannot be tapped, the saved one 使用中, and the foot says another is added after
テレビを外す. A choice of recorder leaves the televisions listed, so that one the tutorial found is still there
to register in the settings after the tutorial closed. The テレビ section, with none saved, offers
アドレスを入力して追加 for a television the search did not find.

What the first tap did on one phone, on 2026-10-06, its log says in counts and codes. The search then waited
for the permission first, on a connection to the subnet's first address, which is usually the router; that
connection was refused within ten milliseconds, which the wait read as the local network reached. The search's
own 253 requests came back in under a quarter of a second: 252 turned away (-1009) and one refused (-1004), and
it said レコーダーが見つかりませんでした behind the system's question. The technote names the traffic let
through without the permission: "If your device's DNS server is on a local network, traffic to it doesn't
require local network access." and the same of a proxy on the local network. Which of the two the one address
let through was is not known, and the mend aims at neither; every check of the permission the app had made
until then was aimed at that address. With the permission given, the same search came back in about six seconds
with one answer, most of the rest timed out and a few refused, and nothing turned away.

So the search no longer waits, and asks nothing of a fixed address. Its own requests are the check, read as the
technote says to for what cannot wait for connectivity: "add appropriate retry logic". (A session that waits
for connectivity does not end at an address that refuses, `docs/porting.md`, so the search's requests cannot
wait.) A look was turned away when the requests the system turned away -- failed with a code of the system's
that is none of a timeout (-1001), a cancellation for outliving its time (-999), a refusal (-1004) or a drop
(-1005) -- outnumber all the rest together, answered ones included. By most and not by all, since an address
let through unasked comes back as it would with the permission given: it refused on that phone, and one silent
on the port would time out. With the permission given nothing is turned away (the technote, below), and neither
of that phone's looks with it had a request turned away: the addresses where nobody lives time out. So a subnet
where every address refuses at once is not turned away either. A look that found a recorder is said, whatever
its counts. A look turned away says nothing. The notice goes up, with its way to the Settings app, and stays up
while the search asks again once a second, with a request of its own kind, at the first address the look saw
the system turn away -- never one that refused, nor one fixed beforehand; the search keeps that address in
memory for the look and the requests that follow it, until the next look or the end of the press, and writes it
nowhere. That a request to an address the system turned away is turned away while the permission is in the way,
and let out once it is given, is what the technote says of every operation, "If your program has local network
access, the system allows the operation. If not, the system blocks it."; it has not yet been seen on a phone
for a request asked again. When a request gets out -- refused, timed out or answered -- the notice comes down
and the search looks again, and reads that look the same way. The Wi-Fi is read again before each of those
requests: gone, that is said; on another subnet, the look is made again there in place of the request. A press
comes to a hundred and twenty such requests at most, and then ends with the notice up and nothing said. What
this cannot catch is requests the system holds behind its question until they time out, which read as a home
with nobody in it; that has not been seen. The other way round, a look can be read as turned away with the
permission given: a session that does not wait fails at once when "the device might require a VPN connection but
none is available" (Apple, `waitsForConnectivity`), and then the notice stands through the hundred and twenty
requests and after, until a VPN comes up or the Wi-Fi goes. Not seen either. A home whose permission is given
sees one look, said at once, with no handshake before it.

The wait (`LocalNetwork.waitForAccess`) is the link's alone now: its two watchers, the recorder's and the
television's, call it when a request of theirs has run into the permission, aimed at that device's own
address, which is not one the system lets through unasked. It is written from the technote as well. Nothing
reports the permission ("There's no general API that returns whether the current process has local network
access"), and the technote names no event for the reader answering the question. What it gives is a sign to
read off a connection: without access it "enters the NWConnection.State.waiting(_:) state and the current path
lists an unsatisfied reason of NWPath.UnsatisfiedReason.localNetworkDenied", and once the reader allows it "the
system automatically retries the connection". So the wait opens one connection, never over the mobile network,
and reads its path only when the connection has come to something. Waiting with that reason is the permission
in the way, and the wait stays on that connection for as long as it takes. Ready or refused is an answer from
the local network. Unanswered for the two seconds its handshake is given is taken for the local network
reached as well, since nothing tells it from an address where nobody lives. A connection that has come to
nothing by four seconds is written to the log and still watched: that was written for the search, while it
waited, and the watchers give it nothing else to do.

The wait as it was written for 0.3 read the path the first time there was one, before the connection has tried
anything. That path is satisfied on a Mac's loopback, and is taken to have been satisfied on the phone
whatever the permission; nobody has read it there, and a wait that answered "no path, and not for the
permission" would have let the search through just the same. Either way, on an iPhone the search ran behind
the question and said レコーダーが見つかりませんでした while the question was still up, and 許可 started
nothing. The rule added after that -- hold an empty result for a second, and search once more if the app had
stopped being active since the tap -- rested on a guess, did not fire on a phone, and is gone. The wait that
followed read the connection's state, and was still aimed at the address that, on the phone, was let through.

Nothing goes round without end. The single requests are a `for` over the hundred and twenty a press may make;
each turn makes at most one request and at most one look, and nothing gives a turn back, so after its first
look a press makes at most a hundred and twenty single requests and as many looks. The link's wait is a `for`
over the connections it may make, each turn one connection, going round again only when that connection has
gone without an answer.

レコーダーとテレビを探す is held back, with its spinner, only while a search is under way and the notice is not up
(`AppModel.scanHoldsTheButton`, which both screens read); behind the notice a press starts over. Closing the
tutorial, choosing a recorder or turning to the demo ends a search wherever it has got to. Leaving the
settings tab does not, as it never did.

None of this can be seen off a phone: the simulator has no local network privacy, and a Mac lets what is run
from a terminal through unasked. Still to be seen, on an iPhone the app has been deleted from and installed on
again, the recorder on, with the phone's iOS version written down beside each result: behind the system's
question the app's notice and 設定を開く, and no red line; at 許可, the search starting by itself within a couple of
seconds and finding the recorder and the television, the log saying "search: ... turned away", then "single
request: got out", then a search with "recorders 1; televisions 1"; the look's seconds with two requests an
address, and whether any came back with a code other than a timeout or a refusal; after 許可しない, the notice
staying, and Local Network switched on in the Settings app within the two minutes starting the search by
itself; the question left up longer than that, and a press then starting over; what the app sent to the
background under the question shows when it comes back; the Wi-Fi dropped while the question is up; and whether
the system ever holds the requests behind its question until they time out, which the search cannot tell from a
home with nobody in it. And an address typed for a television with Local Network switched off in the Settings app:
the notice in the sheet and not 応答がありません; キャンセル, the switch on, and a minute later no number on the
panel; again with the switch off and then on, the number on the panel with no second press; and the log's look and
wait lines for each. `docs/porting.md` has the list in full.

A search also writes its course to the system's log, so that a first tap on a phone can be read afterwards:
subsystem `RecorderKit`, category `scan`, at the default level, which the system keeps for a while (`ScanLog`).
The press; how long each look took, how its requests of both kinds came back -- answered by status, timed out,
failed by the system's code (`ScanTally`) -- and how many recorders and televisions it found; a look turned
away, a single request that got out, with the status or code it came back with and after how many, and the code
of the first turned away, a look made again on another subnet in place of one, and the single requests used up;
each change of the app's phase while a search is under way, which nothing goes by; and what was said. The
link's wait writes there as well: what its connection came to, with its path each time, and what ended it; and
so does the link's one look at the permission, in one line when it ends: the first thing its connection came to
that says anything, in the wait's words, or that it came to nothing, and how long it took. Counts and codes
only: no address and no name is written, the address the search asks again included. It is read with Console on
a Mac the phone is connected to, or from an archive taken with `log collect --device`, by `log show --predicate
'subsystem == "RecorderKit" && category == "scan"'`.

How the waiting is done, what the technote says and what is still to be seen, and what the app says when the answer
is no, is in `docs/porting.md` under the local network permission. A recorder that falls silent because the
permission was taken away is not woken, since no magic packet could leave the phone either; the app says what is
wrong and connects when it is put back. A television kept off so is said the same way: its driver gives the
permission as the reason a delete, a change or a waiting row was not sent, the strip offers 設定を開く in place of 再接続,
and Settings and the first screen show the notice. The look that decides this (`LocalNetwork.access`) reads as the
link's wait does: one connection of the wait's kind towards the device's own address, read only once it has come to
something, the first thing it comes to that says anything of the permission being the answer. Its path is not read
while it is set up or on its way, where the look once read it. It is given three seconds, a second longer than the
connection's handshake, since a recorder that is asleep is silent and its connection comes to something only when
the handshake runs out, as seen on a Mac's loopback at an address where nobody answers and not yet on a phone;
nothing by then is no answer, and the recorder is woken. What a connection to a device's own address comes to while
the question is up, or after a "no", has not been seen on a phone; the technote says that without the permission
"the connection enters the `NWConnection.State.waiting(_:)` state and the current path lists an unsatisfied reason
of `NWPath.UnsatisfiedReason.localNetworkDenied`".

An address typed for a television, in the sheet that adds one, is read the same way. Nothing answering there may be
the system keeping the app off the local network, behind its question or after a no, which looks the same as an
address where nobody is. So the sheet then looks at the permission once at that address, with the links' look
(`AppModel.findTV`), and when the look says the app is kept off it shows the notice and 設定を開く in place of
応答がありません, waits with the links' wait, and once the permission comes asks the address again and goes on by
itself -- to the number on the panel of a television that is on, with no second press. Closing the sheet, by
キャンセル or by swiping it away, ends the wait (`AppModel.stopFindingTV`, and the sheet's step cancelled): the
address is not asked again, so no registration is asked for and no number is put on a panel after the sheet has
gone, a permission given after it included. The address field is held while a step is under way, so that the
number goes to the address that was asked. With the permission given, an address that answers is asked nothing of
the permission, and one that says nothing costs the look -- about two seconds at a silent address, as seen on a
Mac's loopback -- before 応答がありません. Never in the demo. The same goes for a television tapped in a search's
list, whose sheet takes the same step. What the look and the wait read at a television's own address behind the
question has not been seen on a phone; if the look comes to nothing in its three seconds there, the sheet says
応答がありません, as the recorder's connect would say nothing of the permission.

The recorders and the televisions found stay in the order they answered, the scan's end adding only what had not
arrived yet, and the recorder the app is set to -- by address, or by UDN once the router has moved it -- is marked
使用中, as is the television saved. A scan that finds nothing lists the likely reasons: an iPhone on a guest
network, a recorder left off long enough to leave the network, a television switched off, which some models or
settings may leave unfound, a device not on the network at all, and a recorder that is not one of Sony's BDZ
series or a television that is not Sony's. It does not say that a recorder in standby cannot be found: one in
network standby answers. Of a television it says "may": the one television measured answered in standby.

Typing in a recorder's address and connecting to it, fetching all four broadcasting types' guides and logos
into the on-device cache, browsing a day's programmes as a list or as a time-by-channel grid with the station
logos and genres, opening a programme, and listing the reservations the recorder holds. Verified against a
BDZ-FBT4100 from the simulator.

What is typed as the address is tidied before it is used: full-width characters and the Japanese keyboard's
。 become what they stand for, spaces and line breaks go wherever they are, and so do `http://` in front and
`/` behind. The recorder's ports are its own, so a port typed after the address is not used, and the field
says so rather than dropping it without a word. An address no URL can be built on is refused before anything
is sent (`RecorderKit/RecorderAddress.swift`). The client used to force such a URL open and crash, and since
the address is saved as it is set, it crashed again at every launch, before the settings could come up to
correct it.

Whether the app is connected is decided by the recorder's description alone. The firmware version, the MAC,
the free space and the disk in the USB slot read after it are only shown; one the recorder refuses, or
answers in a shape the app does not know, is left unknown rather than failing the connect. Only the
BDZ-FBT4100 has been tried, and the rest of the series need not answer the same.

Choosing a recorder in the tutorial closes it as soon as the recorder answers, not once its guide is in: the
first guide is four broadcasting types and their logos, and takes a while. The guide screen says it is being fetched, and
shows each broadcasting type as soon as it is stored, starting with the terrestrial one it opens on. This has
not yet been seen with a real recorder.

The grid mirrors the web app's: an hour ruler down the left and the channel names across the top, genre
colours, the elapsed part of what is on air shaded up to a red line at the current time, and a time axis
that pinches. Today opens at the current time, and pinching keeps the hour under the fingers where it is.

A programme can be reserved: the sheet offers the recording mode and the repeat, asks the recorder which
reservations share its hours (時間が重なる予約, not 重複: the recorder has more than one tuner, so hours in
common do not by themselves mean a programme will be missed), and creates it behind a confirmation. Beside a
reconnect, whatever the disk, the clash check waits for the reconnect to attach the recorder (Recording to the USB disk).
The mode starts at 既定の録画モード in the settings, and choosing another on the sheet is for that reservation only;
the keyword conditions start from the same setting. Reserved programmes are tinted and labelled in both
views. A reservation can be deleted from any of the three places it shows up: swiped in the list, from the
reservation sheet the list opens, or from the guide's own sheet. It is 削除 in all three, as it is for a
reservation waiting to be sent, and each asks first. The swipe is held while the reservation's device works,
the recorder's while any line of the recorder's is on the strip, so that a row still listed while its delete is
out cannot be deleted twice. A reservation the recorder marks 重複 names, on its
sheet, the other reservations at the same hours, since the recorder does not say which one it clashes with.
While the recorder cannot be asked -- given up on, not connected, or connected from before a reconnect it
answered busy -- a programme's sheet asks nothing about clashes, and the recorder's list stays on the
reservations tab and says when it was read,
「レコーダーの予約は〈N 分前〉に読んだものです」, as a television's does: one rule for both (`DeviceHost.staleSince`).

The guide's broadcasting type and the orders of the reservations and the recordings are kept between
launches. The filters -- genre, watch state, kind of reservation -- are not: a list opened narrowed, with only
a filled-in icon to say so, reads as recordings or reservations gone missing.

Creating and deleting have both been done against a real BDZ-FBT4100 from the app and the recorder followed
along, 42 reservations before and 42 after.

The guide is fetched again overnight on its own, a little after the recorder rebuilds its own guide files, so
the morning's eight days are current without opening the app or being at home. iOS decides whether to run it:
never while the app is force-quit, Background App Refresh is off, or the battery is in Low Power Mode, and
nothing breaks when a night is missed. The settings screen shows when it last succeeded. When the system's
time for it runs out, the task is completed there and then, and the work stops before the next file -- a
broadcasting type's guide, or its logos -- rather than going on to the end. The night fetches every type
whatever the cache's marks say; a connect only what is behind.

All of that is where the recorder gives the home's guide. One device does, for the whole household
(`GuideSourceChoice.of`): the television, through the helper on it, where a helper is registered and either no
recorder is saved, or the recorder is known to give no guide, or the reader chose テレビ under 番組表の取得元; the
recorder otherwise. Whether the recorder gives a guide is what it said of itself (`EPG_CAP` in its description)
as an attach last took it up, written down either way (`DefaultsKey.recorderGivesAGuide`) so that it is known
before a connect and to the night: a recorder never heard counts as giving one, and the demo's invented
recorder writes nothing there. Beside a recorder that gives none there is nothing to choose, and 番組表の取得元
is the one line テレビ, as in a home with a television alone, the choice saved left as it was. The first connect
that hears such a recorder, where that makes the television the source, fetches what is behind of the
television's guide (`AppModel.recorderSaid(givesAGuide:)`), and a helper registered there fetches all of it at
once. With no helper registered such a recorder gives the guide, as it always has, and an empty guide says that
it has none (`GuideEmpty.notCapable`, said only where the recorder gives the guide). The other device is asked
for no guide by itself. Where the television gives it, a connect to the recorder reads the reservations and the
lists and starts no refresh (`AppModel.guideIsStale`), and the night wakes the recorder, sends what waits and
reads the slot and the free space, and asks for no guide file (`RecorderDriver.refreshWithNoScreen`, told by the
entry, which reads the four facts from what the screens saved, `BackgroundWork.guideSource(in:)`). A night that
reads the slot a second time, for a USB disk known that the slot first answered as none, used to read it once
after the guide, which gave a disk just woken its while to come up; with no guide
to come after, it waits for the slot as the app does before it sends something that names it
(`RecorderDriver.settle`). Where the recorder gives the guide, nothing asks the helper, at night or by day.

The television's guide is fetched as the app starts or comes to the front, an hour or more after the helper was
last asked, and at night. The night's television's part sends what waits for the television first, which is the
part with a deadline, and then asks the helper what it has and fetches what is behind by the television's rule,
as the app's fetch at start does and by the same steps (`TVHelperGuide.refreshWithNoScreen`), with no line on
any screen: the types behind fetched in the guide's one turn, a type the television does not have emptied
there, each type's mark noted, so that a night after which the helper's copies have not changed asks for no
file. The helper was measured answering through the night with the television in standby; nothing wakes it.
Once the task's time is up the fetch stops between files and notes nothing more. Nothing is posted of it: a
helper that is silent or refuses is said by the screens' next fetch, writes nothing, and leaves the rest of the
night as it was. The Shortcuts action asks the helper nothing. The settings' 最終自動更新 is when a night last
fetched a guide, from whichever device gives it (`AppModel.lastOvernightRefresh`), written when a type was
answered for, and the task is completed as having stored a guide when either device's was. An app kept alive
behind the night reads the cache again as it comes back to the front within the hour of the helper's last
check, as a connect to the recorder reads it (`AppModel.refreshGuideFromTVIfBehind`); past the hour the check
finds nothing behind. 番組表を更新 asks whichever device gives the guide.
What the helper's last fetch had to say stays under the settings' 保存されている番組表 until the next fetch,
as a line of its own in red, as what any device said is shown there; where there is a source to choose, it is
under the note that says what the choice changes (`SettingsWords.guideSourceFooter`), not part of it.

When the device that gives the guide changes, what the cache holds stays until the new device's comes in, a
type at a time: the change empties nothing by itself. The cache keeps which device gave each type's
rows, written with them (`GuideCounts.givenBy`; the recorder, in a cache from before this was kept), and each
device's rule of what is behind counts a type the other gave as behind, whatever its marks say: the recorder's
at a connect (`GuideRefresh.staleTypes`), the television's when the helper is next asked what it has
(`TVHelperGuide.behind`). So the guide comes round to the device that gives it by that device's next fetch,
whichever way the device was changed: the choice in the settings and a helper registered where テレビ is chosen
already, which also fetch at once (`AppModel.adoptGuideSource`), a helper's registration taken away, a recorder
added to a home that had a television alone, テレビを外す. A type the new device does not have is emptied of
what the other gave -- its channels, programmes and logos, with its marks -- rather than left the other's for
good: as the recorder answers that it has no file of it (`GuideStore.noteNoGuide`), which is also what a
recorder without 4K tuners comes to over the television's BS4K, the television's channels not being ones it
gave; and, for the television, once the helper has said what it has (`TVHelperGuide.notHad`,
`GuideStore.empty`) and the fetch has the guide's turn, by what the cache holds then, so that a refresh of the
recorder's that was out before it cannot put the type back afterwards. A recorder empties nothing until it has
given a type itself: one that says it gives a guide and has no file of any type answers so for every type, and
added to a home that had a television alone, where it gives the guide until テレビ is chosen, it leaves the
television's guide as it is; one that says it gives none, added there, leaves the guide to the television. The
guide then says of an emptied type what it says in a home with that device alone. Which stations the reader
hid, and their order, stay.

Connecting fetches only the broadcasting types that are behind the recorder's last rebuild, each judged by
when the recorder last answered for it -- with its file, or with none to give (`GuideStore.noteNoGuide`). A
type that fails, such as the 500 the recorder answers for a file it has not built yet, is passed over, said on
screen a line per type, and fetched again at the next connect; only silence stops the refresh
(`RecorderKit/GuideRefresh.swift`, shared with the overnight run).

番組表を更新, on the guide's tab and in the settings, fetches every type, and says what it came to where it was
pressed, in an alert: a line for each type that failed, that the recorder did not answer, or why nothing was
fetched. The guide's tab shows no line of what went wrong while a guide is on screen, and a press that failed
there would seem to have done nothing. Pressed while the app is connected and nothing can be written to the
recorder -- after a reconnect it answered busy -- it connects first, as pulling a list down does, and then asks
only for the types that connect has not fetched. With the app not connected its buttons are not live. Both are
held while the recorder works, and by nothing the television does.

The guide is the recorder driver's to fetch (`RecorderKit/RecorderGuide.swift`), by the rules a write keeps,
though it only reads: what is fetched stays in the cache, and the files' own server names no recorder. So it is
fetched only from a recorder that has said which it is, and not after a check that heard the recorder busy or
faulted. It goes only into the cache of the recorder it was fetched from -- the cache's writes ask whose it is
inside their own transaction -- so another recorder taken up while a file is out gets nothing of the last one's
guide. And one refresh runs at a time in the whole app, whoever asks: the screens and the overnight run each
have a client of their own, and would otherwise ask the recorder for the same files at once. A refresh waits its
turn behind the one that is out -- a connect's after the connect, under 番組表を取得中, to fetch then only what is
still behind. The connect ends once its reservations and lists are in, so that Settings says 接続済み and the
first screen's choice is over while the guide is still to come. It starts none where its reads lost the recorder.
The refresh it started holds a second connect off while it is out, as a job does, and one asked for meanwhile is
made once it ends -- unless the recorder is let go of first, which lifts that hold at once, or silence meets it
first, which gives the recorder up and drops what was owed. From the screens that is, in practice, 再接続 or a
pull-down in the few turns after a refresh that met silence has taken its line down, which, asked for after that
silence, is made; a return before its line is up, or after a refresh that went through, finds the recorder's
last answer fresh and asks for nothing, and while 番組表を取得中 stands, no 再接続 is offered and a return only
looks at the network.
The wait can be as long as the refresh in front and a file can take minutes, so the recorder is made sure of once
the turn has come and again before each later file, a type's logos included, by the asking a bulk run makes before
each recording (below), a connect's refresh as any other. The night looks at its time and at whose cache it is as
its turn comes. The files go to the client in hand once the turn has come. A reconnect made while a refresh is out
has a client of its own: the refresh ends before its next file, or as a file out on the client before meets
silence, saying only which types had failed, and a connect that goes through fetches what is behind in its turn.
The recorder's own busy answer, which stops a refresh or a run, can be about the app's own overnight run, on its
other client.

A cache that cannot be opened, at launch or as the demo begins or ends, and a guide that cannot be read from it,
whoever asked for the read, are said on the phone's own line (`AppModel.phoneProblem`), which nothing a device
answers takes away: a read of the cache that goes through does. Where a guide would be -- the screen that says
the recorder is not connected, the guide's empty state -- it stands in front of the recorder's line while there
is no cache, and behind it, shown when the recorder's is empty, while the cache is open (`whyNothingToShow`);
Settings shows it under the recorder's. With no cache the app sets no connect going by itself, so that is where
it is read. In the demo, whose connect goes through without the cache and whose empty guide explains the demo, it
is in Settings alone.

The cache is in `Application Support/Guide/`, a folder left out of the phone's backups: the guide is some
28 MB that the recorder hands over again every night. The same file keeps the channel settings and the
reservations waiting to be sent, which a restore to another phone therefore does not bring back either. A cache
an earlier build left in Application Support itself is moved in, write-ahead log first, the first time the app
opens it. Both the screens and the overnight run open it, and a write waits up to five seconds for the other's
rather than failing with "database is locked".

The television's registration -- the client id the app made, which gets a cookie from the television with no PIN,
and the cookie -- is one Keychain item, readable once the phone has been unlocked after a restart, so that the
overnight run and the Shortcuts action can send with the phone locked, and kept on this device only
(`KeychainTVCredentials`). The item holds the credentials sealed (AES-GCM, CryptoKit) with a key kept in
`Application Support/television.key`, outside the guide's folder, so that it is backed up with the app's data.
Deleting the app deletes the key with the rest of its data. What becomes of a Keychain item when its app is deleted
Apple documents neither way; one that stays opens for nobody, the app installed again included, which asks for the
number on the television's panel again, and the television keeps the earlier 「RecBridge」 in its list until it is
deleted there. A restore to the same phone brings back the item and the key; on another phone there is no item, and
the number is asked. Reading changes nothing: before the first unlock neither can be read, which reads as no
registration with both left as they are; an item that does not open with the key reads as none and is left for the
next registration to write over. A save with no key writes the key first and the item only once the key is on disk,
and a key file that cannot be read holds both as they are. テレビを外す deletes the item and the key.

The helper's token -- which lets anything on the LAN read the television's guide and what the helper tells of the
television and of itself, and nothing else -- is kept the same way and by the same code (`SealedKeychainItem`): a Keychain item of its own under the same service, readable
once the phone has been unlocked after a restart, so that the overnight run can fetch the television's guide with
the phone locked, and kept on this device only (`KeychainTVHelperToken`). It is sealed with a key of its own, in
`Application Support/television-helper.key`, because the two are removed apart: ヘルパーの登録を解除 deletes the
token's item and its key and leaves the registration as it is, and テレビを外す deletes both items and both keys.
An item that stays after the app is deleted opens for nobody here too, so the app installed again has no token,
and is registered with the helper again by the number the helper shows on the television; the helper goes on listing the
earlier registration until it is cancelled there with 取り消す. A restore to the same phone brings back the item and
the key; on another phone there is no item. What is said above of reading and saving holds for the token as well,
and a plain token, as builds before the seal wrote it, reads as none and is left for the next registration to write
over.

Searching, over any of three lists: programmes still to come, whose title, description or details contain the
words, across every broadcasting type and all eight days; the reservations the recorder holds; and the
recordings on its disk. The guide half reads the cache, so it works away from home. A result opens the same
sheet its own screen would, and a programme that is already reserved says so. Words separated by a space
must all be there, in any of the three lists.

The details are where broadcasters list the cast, so a performer's name finds their programmes. The guide's
results come named-for-it first -- title, then description, then details -- and by time within each, and the
ordering is done in SQL so that the 300 kept are the best 300 rather than the next 300 to start; when more
matched, the list says so at the top and asks for another word. A programme found only in its details has a
line quoting them around the word found (詳細：…出演　…), since its title and description would not say why
it is there. A cache written by an earlier build, whose search text had no details, is brought up to date in
place once when the app opens it (`GuideStore.updateSearchText`, marked in `meta`), rather than by a new
schema version, which would throw the guide away where it cannot be fetched again. The server's search is
left as it was: its keyword auto-reservation rules match against the same column, and a name in the cast
would start reserving programmes nobody asked for.

Reservation and recording rows carry the station's logo, in the same place the guide's rows do, with the
space held even where a station has none so that the names line up.

Reservations are shown under the day they record on, and can be narrowed to the ones an app put in or the
ones the recorder's own automatic recording did. Sony's app splits those into two lists as well; the recorder
marks its own with `reservationCreatorID` 1100 and will put one back after it is deleted, which the app says
before it deletes.

The recordings screen lists what the recorder holds, on its own disk and a USB disk alike, as a flat list or gathered
into programmes, with the free space, the genre counts, a sort and a watch-state filter (The USB disk's recordings,
below). A recording opens a sheet that plays it on the television,
protects it against the recorder's own tidying, and deletes it behind a confirmation. A delete asks the recorder
first whether the recording is still there, as a bulk delete does, since the recorder answers a delete of one it no
longer has as done: one it no longer has is taken out of the list with nothing sent, the alert saying that it was
deleted already. The sheet closes once the recording is no longer in the list, after a bulk delete as after its own,
once its own request is back and its alert closed.

Playing a recording is one tap even when the recorder is in network standby, which is how it is found
whenever nobody is watching it. The recorder answers the play with 880; only then does the app turn it on,
wait for it to say it is on, with the seconds counting on the sheet, and play again. The power state is not
asked beforehand, which would cost a request on every play of a recorder that is already on. The recorder
cannot be told where to start -- `play` begins at the beginning whatever position is sent -- so the button
on a recording watched partway says 最初から再生. Silence on a play, a pause, a stop or the power is said as
something sent that may have arrived, pointing at the television's screen; it is not sent again.

The duplicate copies of one broadcast can be found: recordings with the same title and nearly the same
length are candidates, and asking the recorder what each one is about confirms them. Where the text agrees,
the copy to keep is suggested with the reason and the rest come ticked for deletion. Whatever is left
unticked is marked as kept, and a delete that would leave a set with no copy at all is refused, naming it.
Some programmes carry one text every time -- a daily three-minute show, a mini anime -- so a text shorter
than twenty characters, or one the cached guide shows with the same title on two or more broadcast days, does
not confirm anything: such a set says 説明文が毎回同じ（内容は未確認） and nothing in it is ticked. A re-run of
one episode within the guide's eight days looks the same and is left unticked too.

A programme's recordings can be worked on together: select some of them, or the whole programme, and delete
or protect them. The recorder takes one request at a time, so the run shows its progress and can be stopped,
and it lives outside the sheet that started it: closing the sheet neither stops it nor hides the stop button.
Leaving the app pauses it rather than breaking it: the step under way is finished under a background task,
the job waits before the next one until the app is back, makes sure of the recorder, which has had all that
time to fall asleep, and goes on. The job bar says so. Nothing reconnects while a job or the duplicate scan
is running, since a second client beside the one in hand would be answered 503; a connect asked for meanwhile --
a return to the app after more than a minute away, or a look that finds another network while not connected;
再接続 is grey during a job -- is made once the job has ended, unless an attach, a let-go of the recorder, silence
met by the job or by anything else, or the app's leaving has come in between. After silence the job's line
stands and the recorder stays given up, as after any silence, until the network changes or the reader presses
再接続. Nor does a run begin while a connect is under way, and the entries behind the buttons that start one ask
what the buttons ask: a press from a confirm or a menu left open after its button went grey starts nothing and
says nothing.

What a run asks of the recorder, and when, is the recorder driver's (`RecorderKit/RecorderRuns.swift`), by the
rules a single delete or protect keeps. Before each recording, and before the delete that follows the question
asked first, the run asks whether it may go on (`RecorderDriver.mayGoOn`): a check of the recorder that is out
is waited for, a waking with it, and heard; nothing goes to a recorder that has not said which it is, after a
check that heard it busy or faulted, or once the recorder the run began with was let go of. A check that has
ended is joined by nobody, so a run that waited for one which heard the recorder busy asks for itself, and goes
on where the recorder is free again. A run that stops says why, under what it came to in the job bar, in the
sentence a single delete would be turned away with. Silence is said on the line of what went wrong like any
other, and only then does the bar say that the recorder stopped answering. A recording the recorder was too busy
for is passed over and the run goes on, and so is one whose question -- is it still there -- failed: the
recorder answers a delete of something it no longer has as done. One still being recorded, or protected, is
passed over in the words the single delete's door has. The free space is read after a run that deleted something
and that the recorder did not stop, and only where a check would have nothing to ask; otherwise the figure stays
as it was until the recordings are next read. 中止 tapped on the way out of the app ends the run after the
recording that was out, without waiting for the return or waking the recorder for it. The buttons that start a
run are held while the recorder works or a connect is under way, and a single delete or protect while a run is
under way; playback and the power are not, so that a playback begun before a long scan can still be stopped. The
duplicates' screen says that there are none only after a scan the recorder did not stop, and goes on saying it,
with what it could not read, across later jobs and the bar's ✕, until the recorder is let go of: that a scan has
looked is kept with what the recorder said. A scan, and a bulk run, read and write what the recorder said as they
began, to their ends, and stop before anything more is asked once that recorder has been let go of.
An episode opened from a programme's recordings comes up over them, and closing it goes back to them.

Waking the recorder, without being asked to: a BDZ-FBT4100 leaves the LAN on its own after a while and
then answers nothing at all, which is below the network standby that `X_PowerControl` can reach. A magic
packet is the only way back, and the recorder both says it takes one (`X_WakeupOnLAN` in its description)
and hands over the address to send it to (`X_GetPrivateIp`), so nothing has to be typed in — which matters,
because iOS cannot read an ARP table. Connecting sends the packet itself when the recorder answered nothing
at all, and waits for it to come back: measured at eleven seconds from launching the app to the recorder
answering again. Nobody has to know their recorder left the network.

The address is a DHCP lease, and a router restarted or a power cut can give the recorder another. When the
waking comes to nothing, connecting looks once through the Wi-Fi subnet the saved address belongs to for the
recorder with the MAC the app keeps -- which is the tail of the recorder's UDN, so an installation from before
this recognises it too -- and moves to wherever it now is. It never looks on another network, in the demo or
in the background, and it looks once per connect, not in a loop. The empty guide, reservations and
recordings offer a quieter レコーダーを探す under 再接続 for the times it finds nothing.

A television's address is a lease as well, and it is followed the same way, by the MAC it wakes on, which its
registration wrote down (`TVDriver.findElsewhere`, through `TVDiscovery.find`). A television is never woken,
so a connect looks for it once its first ask meets silence -- or meets something that is not the television
saved: another television, by its MAC, or a device that is no television, by an answer no television gives a
method that needs no registration (an HTTP status other than 401, 403 and 503, an answer it cannot read, an
error code the client does not know), such as a router's or a printer's page on port 80, which is the ordinary
way a lease handed to another device shows itself. That device is sent nothing that carries the cookie, and
the connect reads it as the television's silence. The look asks each address of the same subnet one
`getSystemSupportedFunction`, 48 at a time, with テレビを探しています on the strip, and stops at the television
with the MAC saved. Found, the address moves -- the settings, the overnight run and the Shortcuts action use it
from then on -- and it is attached there, its MAC asked before anything carries the cookie. Not found, the app
gives up as on silence, and the line says what answered at the old address, or that nothing did. A call for a
PIN (401) at the first ask is looked past the same way while a MAC is saved: that ask needs no registration, a
television has been seen to answer 401 only to a registration with its panel on, and a router's or a camera's
login answers so. Found elsewhere, the television is followed; found where the 401 came from, or not found,
the registration is wanted, as it is with no MAC saved, and nothing is given up. A 403 is not looked past. Since a
television is looked for after any silence,
one that is silent in standby would cost a look through the subnet at every launch, return and pull; so a look
that found nothing is not made again on that network until the television answers, or the app is launched
afresh. Never in the demo or in the background, and never from the check before an operation, the overnight
run or the Shortcuts action. Every request to a television, the look's included, goes through a session that
keeps no cookie and follows no redirect (`URLSessionTransport.withoutCookies`): a 3xx is an answer, so nothing
goes to an address or a port the app did not choose.

The check before an operation asks which television answers as well (`TVDriver.check`), by the same one
request, in place of the `getPowerStatus` it asked before, of which it read nothing but that an answer came.
The address can change hands while the app stays connected -- the lease handed to another device, the phone
on another Wi-Fi with the same subnet -- and what the reader asked for would go there with the cookie. So the
cookie goes only once the television saved has said, by its MAC, that it is the one answering. Another
television is sent nothing of what was asked: the television's line says another device answered
(`TVDriver.anotherAnswered`), and the app is no longer connected, so nothing that needs the registration is
asked and nothing that carries the cookie reaches it. Something answered, so nothing is given up: the next
connect asks again and looks past it, while the check itself never looks. Any other answer but silence says
nothing of which device gave it, and nothing that carries the cookie is sent on its strength
(`DeviceLink.heardInstead`, which the recorder's driver reads as well). A 401 or 403 is read as the registration wanted, as a connect with no MAC saved
reads it (one with a MAC saved looks past a 401 first; the check never looks). Any other
refusal or fault -- a 503, 40005, an HTTP 500 or a 404 page, an answer that does not read -- is said as itself,
in the line a connect gives it, and not as another device, which would send the reader to テレビを外す over
what may be a passing fault of the television's own. Neither is given up on or taken for another device: the
next operation checks again however lately the address answered, and sends once a check hears the television
say which it is. A television not known by its MAC -- none saved, or one that gives none -- is taken for the
one saved, as a connect takes it.

The check is not made before every operation. Within 90 seconds of the television's last answer
(`LinkRules.dozeAfter`) an operation goes without one unless the network has been seen to change while the
app was connected and not busy, as a recorder's does; a change while the television was busy, or another
Wi-Fi that gives the phone the same address and mask, is not seen. An address handed over inside that window
would be sent that operation, cookie and all. The window is left so: closing it costs a request before every
operation, or a check at every change of network, which is the link's rule for both devices and would probe
the recorder at each change too. A connect begun meanwhile does not widen it for the client it makes: a list
read whose check passed just before is not sent to that client until its attach has heard which television
answers there. One begun just before a connect has made its client still goes on the client the last attach
heard.

Another television is never taken for the one saved: not at a connect or at the check before an operation
(above), and not at a registration,
which reads the MAC first and refuses another before anything that registers is sent to it
(`ScalarClient.enrol(expecting:)`), so no PIN comes up on its panel. The sheet says that another television is
added after テレビを外す, which asks about what waits for the one saved and deletes it. A television that gives
no MAC is taken for the one saved, as a connect takes it. A registration the phone could not keep is not taken
for one made: the Keychain's save says nothing of how it went, so the client reads back, for its client id, a
cookie the store did not hold before the save, by the cookie or when it arrived (`ScalarClient.keep`; not the
cookie alone, which a television giving the same value again would match, nor only the one saved, as the link's
own client may renew the same registration in between), and the sheet says
「テレビへの登録をこの端末に保存できませんでした。もう一度登録してください。」, with nothing
forgotten, saved or connected afresh: every request still sends the cookie kept before. A renewal not kept leaves
that cookie in hand, renewed again at the next connect. And the tutorial comes up at a launch only while
nothing is set up (`AppModel.welcomes`): a home with a television and no recorder is not shown it every time.

Which recorder is answering is decided by its description, not by the address: the recorder says which it is
(its UDN), and the app writes down whose the cache on the phone is (`GuideStore.owner`). The same recorder at
an address the router has moved it to finds everything the phone keeps as it left it. Another recorder --
chosen in the settings, or found at the address the first one had -- gets nothing that was the first's: its
lists are read for itself, the first's programme texts and guide go and the guide is fetched again, the
low-space warning can be given again, and the MAC kept for waking is let go of unless the new recorder carries
it. What the television gave of the guide is not the first's, and stays as it is, type by type
(`GuideStore.claim`); where the television gives the home's guide that is the guide, and the newcomer is asked
for none. The check before an operation hears who is there too, and an operation meant for one recorder is not
sent to another; a sheet left open on a recording or a reservation of the last one closes itself, and the strip
says that another recorder answered and the lists were read again, on whichever screen is in front. A cache
from a version before this was kept does not say whose it is, and is taken for the first answerer's as it
stands. The queue is the reader's, and what becomes of it is under Reservations made away from home.

Tapping the guide tab while it is already showing goes to what is on at this minute, and to today if
another day was open. The tab bar's own answer to that tap is the top of the broadcast day, which is four
in the morning; there is no declining it, so the screen waits for it and then goes where the tap meant.
The days follow the broadcast day rather than the calendar: until four in the morning the first of them
is still yesterday's, whose late-night programmes are on air. Nothing announces four o'clock, so the
days move on when the app starts, comes back to the front or is taken back to now. The date menu has 今
as well, for anyone who would not guess the tab. The list marks what is on air with 放送中 and dims what
has ended, as the grid does, redrawn each minute.

Which channels the guide shows, and in what order, is set for each broadcasting type on
チャンネルの表示と並び順, reached from the settings and from the guide's channel menu: a switch for each
channel and a handle to drag, saved in the cache's own `channel_prefs` table as each changes, and put
back to the order of the device that gives the guide, with everything shown, by a reset that asks first
and names that device (レコーダーの順に戻す, or テレビの順に戻す where the television gives the guide;
`AppModel.guideDeviceName`), as an empty guide's and an empty list's sentences do. The list, the grid's
columns and the guide's search follow it; the reservations and the recordings do not, and the recorder
is not told. A list narrowed to a channel lets go of it when it is hidden, and when the broadcasting type
changes, rather than staying empty with no way back in the menu.

An empty guide says why, in the list and the grid alike: every channel hidden, with a way to the channel
settings; the list narrowed to a channel with nothing that day; a broadcasting type or a day the demo does
not cover; a recorder with no guide; a broadcasting type the recorder gave no file for; or a guide not
fetched yet. It used to point at the refresh button whatever the reason.

The recorder's own keyword conditions (おまかせ・まる録) are read, created and deleted, and never changed:
the list the recorder gives leaves out the channels its own screen can narrow a condition to, and writing a
condition back erases them. A condition on every wave carries the chosen mode for the 4K waves as well,
where the recorder otherwise records at DR, and its row shows that mode. The screen says 読み込み中 while the
list is on its way and 条件を読み込めませんでした with the reason when it could not be read, rather than that
there are none; with nothing read and the recorder not to be asked, the reason is that the app is not
connected. A condition's add or delete keeps its line up until the list read after it is in. A delete the
recorder refused with 892 -- what it answers for a number it holds no condition under, as when its own screen has
edited and renumbered one -- has the list read after it and says the condition was not in it; any other refusal
reads nothing after it and is said in the alert and on the line. Since the recorder renumbers a condition its own
screen edits, a delete also reads the list first and sends
nothing for a condition not in it as the screen showed it -- by its number and everything else -- saying so,
the list on screen being the one just read, or for a list that could not be read.

At the larger text sizes every row wraps as lines of text do, rather than squeezing its small print into
columns: the station's logo is set inside the line, and at the accessibility sizes the guide's list puts the
time and the length above the title. The orange that says reserved, waiting to be sent or clashing is
#C93400 in light mode, the shade iOS itself uses under Increase Contrast, which reads against white where the
system orange does not. VoiceOver reads a grid block as its channel, start, length, title and marks, and the
buttons that are only an icon have names. None of it has been heard with VoiceOver actually speaking.

Two things are worked out once rather than every time they are drawn: a recording's programme, which
`Series` keeps by title, so 1,300 recordings group in about 1.4 ms on a Mac rather than 35; and the grid's
columns and decoded logos, made when the guide screen makes the grid rather than on every frame of a scroll.

### Changing a reservation

Quality and repeat can be changed on a reservation the recorder already holds, from its own sheet -- the
guide's sheet sends you there rather than growing a second set of pickers -- and so can its disk, while there is
a USB disk to move it to or from (below). Everything else goes back unchanged, the programme id included, so a
reservation that follows its programme goes on following it. A recording in progress and a programme already
over are shown but not editable, by the driver's rule (`RecorderDriver.whyNot(changing:)`), which a change sent
from a sheet left open as the recording began, or past the end, meets at its door as well: 「録画中の予約は
変更できません。」 or 「放送が終わった予約は変更できません。」, with nothing sent.

The reservation is found again in a list read just before the change is sent, because the recorder renumbers
the reservations its own automatic recording made, in blocks; the same reason a deletion does it. Its id is it
while the row under it is still the same programme on the same channel; an id on another programme is not
written to, and the sheet says the recorder had updated it (a repeat moved on to its next programme under the
same id answers so too, and the reader presses again from the list just read). An id that has gone is looked
for by channel and start among the rows of its own maker with its programme id -- the recorder's own, which it
renumbers -- and a reservation an app made whose id has gone has gone (`[Reservation].target(of:)`): looked
for by channel and start alone, a reservation the reader deleted on the recorder's own screen was found again
as the recorder's own reservation of the programme, and that one changed or deleted in its place. A read
before the change or the delete that does not go through sends nothing and says why. One that lists the
reservation nowhere says it was not found -- a list of 200 can miss one -- rather than deleted. After the
change, the list read again is looked at too: a mode or a disk not as sent says
「変更がレコーダーの予約一覧に反映されていません。一覧を更新しました。」, and the reservation gone from it says
the recorder answered the change and the list does not have it. The repeat is not compared, a change of it
never having been seen in the very next read. Where that read does not go through, the row shows what was sent.
A recorder's change or delete answers in a value with its sentence (`Altered`), and the sheet says it in its
alert and closes, as a television's does, but for a change not sent for a disk it cannot have, whose sentence
asks for another on that sheet's picker.

A television's reservation is changed from the same sheet, and its repeat is all that can be changed: a
television records in its one mode. Its 毎回録画 is a picker over what the driver offers
(`TVDriver.repeats(changing:)`) -- until the programme begins, by its start, the repeats a programme starting
then is sent, with the row's own after them where it is not among them -- and the sheet has no rule of its
own. A reservation made by its times is not offered a change, nor is one whose repeat has no name here. The
programme's sheet offers 予約を変更する in its テレビ section on the same terms, which opens this sheet. The
change is one request, `addSchedule` in the version that takes the list's id, sent the row as the list just
gave it with only the repeat new (`TVDriver.update`): the programme is never left unreserved. The rules are
asked again of the row as listed before anything is sent, and the list is read after it to see the repeat
there. What it came to is a value with its sentence (`Altered`), said in the sheet's one alert: made with
nothing to add closes the sheet; made and leaving a recording marked as losing is said under テレビの予約, the
changed row itself in the create's sentence and any other by its name; anything else is said under エラー,
and closing that closes the sheet, whose list may have been read again on the way. Silence is said as for a delete -- it may
have arrived, and is not sent again -- and the television is given up on. While the change or a delete is out
to the television its line is on the sheet, nothing on it can be pressed and the sheet cannot be closed. The
model has one entry for a change on either device (`AppModel.change`): a television's row goes to its host
and the recorder is asked nothing; the recorder's goes to its driver (`RecorderDriver.update`), which hands back
the same value. While a recorder's change or delete is out, its line is on the sheet in the same way.
A change asks the television nothing first about what it would stop from recording and is never kept on the
phone to go later, as the recorder's change does not and is not.

### Notifications

What happens with nobody looking at the app is what it can notify about: the reservations that were waiting
have gone to the recorder, some of them were refused or their programmes had finished, one is held because the
recorder stopped answering as it was made, they were left unsent because another recorder than the one the
phone knows answered at the saved address, one that starts before the next overnight run has not reached the
recorder, and the disk is filling up. The overnight run can say all of them, and the Shortcuts action the ones
about the queue; the notifications make no sound and do not light the screen, and wait in Notification
Centre.

The order of the overnight run and of the action's sending, and what each tells, are the recorder driver's
(`RecorderKit/RecorderNoScreen.swift`); the app posts what it is handed. A night reaches the recorder, waking it
if need be, sends what waits, reads the USB slot and the free space and fetches the guide, telling each thing as
it finds it, so that the queue and the disk are told before a guide that can outlast the task. It ends at its
first silence, having told what it had found: whatever came next would wait the same silence out again. A night
whose one silence passed gives up what it had not come to -- the free space, the guide, the time the settings
show -- until the next connect or the next night. Once the system's time for it is up it asks nothing after the
request that is out, but for the round of what waits, which is finished row by row, and tells only what became
of the waiting reservations, when that is news: a run the system has ended writes no mark and nothing of what
was told, though the queue's rows are settled. Once the cache is another recorder's -- the screens took one up
meanwhile -- it tells nothing at all. The action tells what its round came to whatever its task says.

What a round with no screen tells is the queue's sentences, with two things the queue cannot say for a recorder
(`RecorderDriver.tells`). A round that stopped at silence at a reservation's create says that the reservation is
held -- the sentence written on its row -- where the queue would say that the rest goes the next time the
recorder answers: that reservation may have been made, and nothing sends it again but the reader. It is said
also when nothing else happened, and also once the night's time is up. And a round with news that passed over a
reservation held so by an earlier round ends by saying how many there are, 「レコーダーに届いたか確かめていない予約が N
件あります。予約一覧で確かめてください」: one notification takes the place of the last, and the one that said the reservation was
held would otherwise be gone. A round that itself stopped at a create's silence does not: its own sentence says
that a reservation is held, and where to look. The strip keeps the queue's own clause for such a round, beside
the line of what went wrong, which says the held sentence.

Two things are told once, by the rule the television's runs have (`ToldOnce.after`, in the recorder's words,
`NoScreenWords.recorder`), decided, posted and kept inside the queue's turn, as the television's are. That another
recorder answered is told when something waits and it was not what was told last, not every night and every arrival
home. And a reservation that starts before the next overnight run, carries no reason and has not reached the
recorder is warned of in a notification of its own (`not-yet-sent`), 「レコーダーにまだ届いていない予約があります（…）」, with what stands
in its way: another recorder; the recorder not answering -- nobody reached, a round that silence stopped, or a
recorder that could not be told apart; or nothing known, when opening the app sends it. The warning is of every
such reservation whenever one is new, the first by its title and start and then how many more, and is taken away
once none of them waits to go -- by the next run, or in the queue's turn after a sending, a reservation made by
hand or a delete of the app's own, made in the demo or not and of the cache in play as it was asked, so that one
asked before the demo began is made of the real queue. What was told is kept between runs
(`DefaultsKey.recorderTold`, apart from the television's), written whether or not a notification could be heard, and
forgotten with the cache when another recorder is taken up, at once and again in the queue's turn. Nothing of it is
handed over or written once the night's time is up, or once the cache is another recorder's than it was as the run
began.

Permission comes in two steps. Once the app has reached a real recorder it takes provisional permission,
which shows no dialog -- so nothing lands on the local network question that comes up around the first
connect -- and lets the notifications reach Notification Centre quietly, where the reader can keep them or
turn them off. The system's dialog comes the first time a reservation is queued -- after it has been saved,
and once the reservation's line is down, for either device, and only for a row that goes by itself, with no
reason on it, since a row held for the reader is sent by no run that notifies; never in the demo -- or when the reader asks for it in the settings,
which say where permission stands and open the app's notification settings. Neither the reservation nor the
app's work waits on the reader's answer: while the dialog is up, a connect the app makes as the reader comes
back to it, or on a new network, can send the row just kept, and the sheet then says it was kept while the
strip says it went. Asking only when a reservation was queued, as the app used to, meant that somebody
who only used it at home never heard about the disk. The low-space warning is said once per fall below the
line, not once a night, and only counts as said when notifications were allowed to carry it. A recorder that
does not say how big its disk is -- an answer in a shape the app cannot read, or a size of nothing -- is not
warned about: reading such an answer as no room at all warned about a full disk that was not.

A USB disk registered on the recorder is warned about in the same way, under a notification of its own, so
that neither takes the other's place, and with a mark of its own that says which disk was warned about: another
disk put in the slot, already low, has not been warned about yet. While there are two disks the internal
disk's notice names it 「HDD」, the recorder's word for it, and the USB disk's names the disk as the recorder
does; with no USB disk the notice says what it always has. The settings then list the free space a row to a
disk, in the words the television's USB disk is described in.

Whether a USB disk is there is read once at every attach and in every overnight run (`X_GetMediaInfo`), and by
nothing else the screens do in a home with no USB disk; with one known, it is read again with the free space and
before a recording of that disk is written to or played (The USB disk's recordings). Of the calls looked at, it is the only one that told: with a disk connected the
recorder listed no other destination, and its capacity call answered with the internal disk's figures whatever
it was asked; its DLNA tree has not been looked at for one. So a home with no USB disk pays that one request and
sees nothing else new. An attach reads it after what waits has been sent, so that a slot slow to answer or
silent holds back no reservation, and an overnight run that meets silence there stops rather than wait it out
again for the free space and the guide. Only a disk the recorder has registered counts
(`RecorderDriver.usbDisk`); a refusal, an answer that cannot be read, and a disk with no registration are all
no disk. With the disk unplugged the slot answers as it does right after a wake, so one read cannot tell the two
apart, and the rule below holds for both; plugged back in, it answered the same disk at the first read. What it
answers from a recorder that never registered one has not been seen; it was read once in network standby, and
answered as with the recorder on.

Read once right after a wake, the slot answered as if no disk were registered, with one connected, and
answered the disk later: timed once with the slot read every five seconds, by the read five seconds after the
recorder first answered. The waking attach is the app's common one, so a disk known is not let go of on one answer
of none: it stays, shown as it was read, and the slot is read once more thirty seconds later (the five seconds
measured, with room for a slower disk). Only a second answer of none lets it go; a disk answered, the same or
another, is taken at once. The read again is one request in a task of the link's own (`DeviceLink.readLater`) and holds
back nothing. Only an answer settles it, a refusal included: silence, and a recorder still busy with another
client's request after the client's tries, change nothing, and an answer that comes back once the link asks
through another client, a connect under way, is left. It goes with the recorder: another answering, the recorder
let go of. The app leaving ends it too, and a return that makes no attach leaves it for later again, so that a
disk gone is not kept for as long as the reader comes back inside the minute in which a return does not
reconnect. The disk known is kept with the recorder's cache, so that the first attach after a launch has one to
keep, and goes where the cache goes. The overnight run never lets it go either. When it reads none while the
disk known takes recordings, the internal disk's notice still names its disk, and the slot is read once more
after the guide, the USB disk's notice following if the disk answers then: one request more on such a night,
none in a home with no USB disk.

### Recording to the USB disk

While the recorder has a USB disk that takes recordings -- registered, mounted and of some size -- a new
reservation on the programme's sheet has a 録画先 picker under 予約先: 「HDD」, the recorder's word for its own
disk, first and chosen on every sheet, then the USB disk under the name the recorder gives it
(`AppModel.diskChoices`). The clash check is asked for the disk the picker shows, and the question before
reserving names the disk on its second line. The reservation's sheet has the same picker beside the mode and the
repeat. A reservation moved is sent with the disk it was moved to; one not moved is sent with whatever disk the
recorder holds it on when the change goes out, so that a disk changed on the recorder's own screen meanwhile is
kept. A reservation on the slot whose disk is no longer offered -- gone, or there and not mounted -- can still
be moved to the internal disk. The recorder takes a move either way, keeping the reservation's id and its
following of the programme. A keyword condition's sheet has the same picker under 録画モード in 絞り込み, and
the condition is made to the disk it shows; like every condition it is never changed afterwards, so its disk
is changed by deleting it and making it again. The recorder takes a condition to the slot and lists it back
there, and its own screen calls the slot 後面ＵＳＢ, by its port rather than by the disk's name.

A disk kept through an answer of none right after a wake is offered as one answered is, as the settings show it:
the recorder answered the disk seconds after the wake when that was timed, and a picker that waited for the read
again would turn up under the reader half a minute later. But nothing that names the slot is sent on the strength
of a disk the slot has not answered since the recorder last answered. That holds from the start of a connect with
a disk known in the session, whose recorder may be waking while it is asked, and from the moment an attach finds
the recorder answering with a disk known -- in the session or kept with the cache -- before it sends what waits,
through the attach's own read of the slot and the half minute before the read again, and after a read again that
met silence or a busy recorder and so left the disk kept with nothing more to read; it ends when the slot answers,
a disk or none (`SessionState.usbDiskUnanswered`). Meanwhile a reservation to the disk, a change that goes to it
(moved there, or of a reservation on it), a condition to it and a clash check asked for it each wait for the slot
first, once the recorder has been made sure of: it is read, and while it answers none, read again every two
seconds for at most ten, twice the five seconds timed (`RecorderDriver.settleTheSlot`). Meanwhile the strip says
「録画先のディスクを確かめています」, and a sheet says it as it says a waking, its buttons held as during any
request; the condition's sheet puts up its 「レコーダーに登録中」 from the press, before the recorder is made sure
of, so that its button is held throughout and a second press cannot make a second condition. A disk answered is
taken as the read again would take it, the read again is ended, and the request goes if the disk takes recordings.
None throughout sends nothing, leaves the disk and the read again as they were, still waited for, and is said as a
disk no longer offered is (below), the sheet going back as it does then; so is a disk answered that takes no
recordings. Silence loses the recorder, as a read's does, and a reservation then goes to the queue, nothing having
been sent. The slot is read only on the client the recorder was attached on (`DeviceLink.clientIsAttached`): a
connect made meanwhile (a return to the app, 再接続) makes a client of its own that has yet to hear which recorder
answers it, and while a connect is under way whose own client has yet to attach the recorder, the wait reads
nothing, looking every two seconds for about fifty-four -- the connect's probe, the screens' waking, the waking's
last probe and the attach's describe, each with as long again for its wait for the wire behind the client before
(`SlotSettling.connect`) -- and gives up on one still under way past that. A wait that gives up by itself keeps a
reservation on the phone, as one pressed during a connect is kept, to go with the next round that sends what
waits, which waits for the slot itself; a change and a condition are not sent and say the wait was given up, and so
does a reservation whose asker gave up first. It waits the same way while the
check before another operation is out, whose probe can meet silence and go on to wake the recorder. What a read met
on the old client is not the recorder's answer and is neither kept nor said; it counts among the reads all the same,
and when the last of them was met so, the wait, the slot still unanswered once the connect has attached the
recorder, ends as given up. Once the connect or the check has attached the recorder, the wait goes on on its client,
one request at a time with that attach's own -- unless the slot has answered by then, a disk or none the read again
confirmed, which is then the slot's answer. A connect or a check that does not attach the recorder (silence, a
waking that gets no answer, something else at the address, the permission), or a connect that loses it after, has
said why: the wait ends there as silence, with nothing read or said, and its caller says nothing over that line; a
reservation goes to the queue, as when the recorder is silent at that moment. A check by another operation that
hears something in place of the recorder saying which it is -- busy with somebody else, a fault, something else at
the address -- ends the wait with nothing more read and nothing withheld, and each then answers as after such a
check: a reservation is kept with what was heard on the line, a change and a condition are not sent and say it. A
let-go ends the wait too, nothing of it put down for the newcomer. With the disk answered since, and in a home with
no USB disk, the slot is not waited for and no request is added. A clash check, whatever the disk, then asks on the
client the link holds, and only once the recorder has been attached on it: the check before it lets a connect under
way through at once, so while a connect has yet to attach the recorder, or the check before another operation is out,
it waits as the slot's wait does, for about fifty-four seconds at most, and asks once the connect has attached the
recorder. For the USB disk it asks nothing while the slot has still not answered it. A connect or a check that does
not attach the recorder, or loses it after, has it ask nothing and say nothing, as that time going by does; nothing
is asked once the recorder has been let go of.

Each sheet hands the model the disk the reader picked, and it is sent as picked or not at all. A USB disk
let go of between the choice and the press -- or one the slot did not answer while it was waited for (above) -- is
refused before anything is queued or sent -- a reservation, a move or a condition -- with a line that names it:
sending the internal disk in its place would make a reservation or a condition the reader did not agree to. Where
the sheet has another destination to offer, the line asks for it (`RecorderDisk.chooseAnother`), and the
programme's sheet and the condition's go back to the internal disk, named, the programme's with the television
beside it under 予約先 where it can take the programme. A reservation on the internal disk has nothing else to
offer on its own sheet once the USB disk has gone, its picker going with the disk, so a move of it refused says
where it stays (`RecorderDisk.stays`) rather than ask for a choice the sheet does not show; the recorder's driver
says which, by the rule the sheet offers its disks from (`RecorderDisk.choices(keeping:on:with:)`). On the
programme's sheet a disk picked and let go of while it is open stays shown under 録画先 as a value and is asked
nothing: no clash check is asked for it, and its row shows none, and 録画予約する refuses it at once, as 予約する would,
without the question before reserving, which would promise a registration that is about to be refused; a question
already up when the disk is let go of goes, as one does when the recorder is let go of. While the disk picked is
offered, and in a home with no USB disk, the sheet asks as it always has, and checks as above.

A reservation or a move to the USB disk that the recorder turns down is said as the recorder not taking a
reservation to that disk, naming it, and asks for another destination, with the recorder's code kept for
looking it up (`RecorderDisk.turnedDown`). It does not say that the disk was refused as a destination: the code
does not say so. A refusal that names a cause of its own, which another disk would not change -- 831, a channel
the recorder cannot receive; 401, an action the recorder does not have; 501 and 701, no such item; 804, an id
that is no longer the reservation's -- is said as it always was, and so is a refusal to the internal disk, and a
condition turned down, whose line comes from the link's own refusal.

A reservation made while the recorder is away keeps its disk on the phone -- the queue's table has a column for
it, which a row from an earlier version reads as the internal disk -- and is sent with it, and the recorder's
answer decides: it was seen to take a reservation to the slot with the disk unplugged. While a USB disk is kept
with the cache, though, a row to the slot waits for the slot first: before the first such row of a round -- at an
attach, a pull on the list, もう一度送る, the night run or the Shortcuts action, each of which often comes right
after a wake -- the slot is waited for once, as the screens wait for it, and read as they read it. A disk answered
that takes recordings sends the slot's rows. None throughout, or a disk that takes no recordings, sends none of
them and gives each a reason of its own (`RecorderDisk.waitingRowNotAnswered`):
「録画先のディスクが応答しませんでした。つなぎ直してからもう一度送るか、この予約を消して別の録画先で予約し直してください」,
without the disk's name, which the row gives on the line above. Passed over with nothing written, the row could
wait until its programme was over: the runs with no screen never let the disk known go, so a disk really gone
would have the row passed over every night unsaid, and in the app nothing sends it again when the disk answers
later. With the reason it is held for the reader as a refused row is, and told as one is -- on the strip, in the
notification and in the Shortcuts action's answer, 「…理由は予約タブにあります」, a round where nothing else
happened included -- with もう一度送る, which waits for the slot afresh and sends the row if the disk answers now,
and 削除 beside it. Silence while the slot is waited for ends the round there, with nothing written, as silence
anywhere in a round does; a run given up on while it waits passes the row over. A row on the internal disk is sent
in that round all the same, the wait the most it is held. With no disk known the slot is not read and the row is
sent, and the recorder's answer decides. So no row is held back unsaid for its disk: it is sent, turned down by
the recorder, or told (a row passed over for a busy recorder or an answer with no code is passed over as any row
is). The round reads the disk from the cache, which the runs with no
screen have too (`RecorderClient`'s round, opened with the cache to hand), and knows nothing of what the screens
have read: it reads the slot whatever they know, which is one read more where the disk has been answered already,
as for もう一度送る while the app is connected. A row off the internal disk that the recorder turns down, by the
same rule of codes, carries a reason of its own (`RecorderDisk.waitingRowTurnedDown`): a row that waits cannot
change its disk, so it says that the recorder did not take a reservation to this destination, and to delete the
row and reserve again choosing another. It names no disk, since what sends it does not know the disk's name, and
the row names its disk on the line above it. A row on the internal disk, and one turned down for a cause of its
own, carry the recorder's sentence as they always did. Once the recorder takes a reservation it is the recorder's,
and the app checks nothing about the disk at recording time.

A recorder's reservation, waiting row or condition off the internal disk names its disk -- on the reservations
tab and in the search after the device, last on a condition's line, on the sheets as a 録画先 value -- by the
name of the disk known, or 「USBHDD」 once none is (`AppModel.diskShown`, over `RecorderDisk.shown`). A
television's row never names one. In a home with no USB disk no picker is drawn and no disk is named, and every
request carries the internal disk as it always has. `USBDiskChoiceTests` holds the model's side of all of this
on the bench, with the slot's answer given through its recorder; the sentences, the reason a waiting row is
given, and the wait for the slot, the screens' and the round's, are RecorderKit's to hold (`RecorderDiskTests`,
`PendingQueueTests`).

### The USB disk's recordings

The recordings tab is one list of both disks, as the reservations tab is one list of both devices. The recorder's
empty criteria gives the internal disk's rows alone, so a read is two: the internal disk's list, then the USB disk's
by its id, handed to the host as one list with the disk it holds the rows of (`RecorderDriver.titles`). The USB disk
is read only while the slot has answered a disk that takes recordings, so a home with none sends what it always did,
and right after a waking, when the slot answers none with the disk in it, it is waited for first as for anything else
that names it. Whatever keeps the rows from being read -- no disk through that wait, a refusal, a recorder busy with
somebody else -- leaves the internal list standing with nothing said, and with it the rows held of a disk still in the
slot, so that a pull-down that met a busy recorder neither empties a list narrowed to that disk nor undoes a set of
copies; silence is said as any read's. Such a list is read again, by a read that waits for the one out rather than
being folded into it (`RecorderDriver.titles(afresh:)`): the screen asks as the list is handed over, with that read
still out for the free space.

While there is a USB disk the filter menu has 録画先: すべて, HDD and the disk by the name the recorder gives it. The
list, the groups and the genre counts follow it, and so does 残り in the title bar, which with すべて is the internal
disk's, as it always was. A disk that leaves the slot takes the filter with it, for good: back again, it does not
narrow the list by itself. A row off the internal disk names the disk it was read from, on the list, on the sheets and
among the duplicates, by the rule the reservations' rows go by; a row on the internal disk is drawn as it always was.
Protecting, deleting, playing, the bulk work and the scan for duplicates all work over the one list, the free space
being read again for both disks after a delete.

A recording's id means something only on its own disk, so each USB row keeps the disk it was read from
(`RecordedTitle.readFrom`), by the identity disks are told apart by. Once the slot holds another disk or none, a
protect, a delete or a play of that row is refused with why, in the result alone and with nothing sent
(`RecorderDriver.whyNot(altering:usb:)`, `whyNot(playing:usb:)`), and a bulk job or a scan stops at it; the screens
ask the same rule, and read the list again, which takes such rows out and closes a sheet open on one
(`AppModel.usbListOutdated`). That also brings in a disk that has turned up, or one a read could not read. Not while
the slot has yet to answer a disk known, nor while a job walks the list. Nothing tells the app that a disk was swapped
or unplugged -- a run holds off the connect a return would make, and a check asks only who answers -- so the slot is
read once for each USB row, before anything is written to it or it is played (`waitForTheDisk`), and what it answers
is kept. That comes before a recording's details are asked for, since a recording on a disk unplugged would answer as
one deleted. Rows of the internal disk ask the slot nothing, and 一時停止 and 停止 go whatever the row. An id of a
recording in progress on the USB disk goes as the recording ends (seen once; whether the internal disk's do has not
been seen, and they are left as they were), so such a row is neither protected, deleted nor played, a run passes over
it, and it is no candidate for the duplicates (`RecordedTitle.idChangesWhenItEnds`).

Whether two USB disks give out the same number has not been seen, so what is held of a row past the read that gave it
goes by `RecordedTitle.listKey`, the disk's registration and the id: its programme text, kept for good, a selection
and a row picked on a sheet, a sheet held on it; a tick goes with its row. A row of the internal disk's key is its id,
so the texts already on phones stand. `RecorderUSBTitlesTests` holds the driver's side, and `USBDiskTests` the model's,
on the demo's disk.

### Coming back to the app

The recorder leaves the network after a quarter of an hour or so, which is shorter than the time an app
spends in the background between glances -- measured over twelve hours it was answering for a quarter of the
time, in a dozen stretches (`docs/porting.md`). So returning to the front checks again rather than trusting what
was true when the app was last looked at: if the recorder has gone, the magic packet goes out and the screens
fill in when it answers, and anything queued goes with it. A check within a minute of the last answer is
skipped, so flicking between apps does not send a packet each time. Only a real trip to the background
counts: Control Centre, Notification Centre, the app switcher and a system alert make the app inactive for a
moment without taking it anywhere.

The recorder also leaves while the app is open. Silence from any request -- a list, the conflict check, a
reservation, a deletion, a bulk job -- leaves the app where a connect with no answer does: not connected, and
given up until the network changes or the reader asks, rather than looking connected while each screen waits
out a timeout of its own. Before anything is sent to a recorder that has said nothing for more than ninety
seconds, the app sends a magic packet and a five-second probe with the client it already holds, and falls
back to the usual waking; a recorder that is up answers in milliseconds. A change or a delete that met
silence is not sent again, since it may have arrived all the same: the line says so, and keeps saying it
through the reads that were waiting behind it and through a reconnect that does not bring the recorder back.
A reservation goes to the phone's queue first and is sent from there (below), so a create that met silence is
held there for the reader with a reason that says it may have arrived, sent neither at the next connect nor by
the overnight run, since a reservation sent twice can be made twice. When the check before an operation hears
the recorder answer without saying which it is -- busy with somebody else, a fault, something that does not
read -- nothing is written on that answer, as for a television: a reservation is kept on the phone, a change
or a delete is not sent, and the line says what was heard; the next operation checks again.

A change of network is news, but iOS reports it before it has finished happening: on a network with IPv6 as
well, the new path is usable, and reported, before the phone holds its IPv4 address there, and nothing more
is said when the address arrives. The app tells networks apart by those addresses, so a report is followed
by looks at them over the next half minute until one of them sets a try going. What the app saw since the
last try is kept too: the Wi-Fi gone and back while a request was out is a network the silence was met on,
though the phone is on the same Wi-Fi before and after it.

### Reservations made away from home

The guide is on the phone and the recorder is not, so a reservation made away from home has nowhere to go.
It is kept instead: the programme, the quality and the repeat exactly as asked for, in the phone's own
database, and shown on the reservations tab under 送信待ち where it can be deleted. The next time that
recorder answers -- a launch at home, a pull on the reservations list, the overnight refresh -- what is
waiting is sent, by one set of rules in `RecorderKit/PendingQueue.swift` that the screens and the overnight run
share. The queue holds the order and what becomes of each row; how one row is sent is the device's own
(`QueueTarget`, in `DeviceEndpoint.swift`), and the queue reads only what it came to. The recorder's way is a
round of its own (`RecorderClient` as a `QueueTarget`). It reads the recorder's list once as it opens, when it
has a row to send, and a row a reservation there answers for leaves the queue unsent, as there already -- the
same programme, by broadcasting type, service and programme id, on a repeat that is all the row asks for, and
not a reservation the recorder made for itself (`ByProgram.lists`, the match a television's round and both
devices' deletes of a waiting row use); a row held for another recorder is left out of that look. Then one
create a row: silence ending the round, a refusal with a reason written on the row -- over the reason it was sent
with alone, so that one another recorder's arrival wrote while the create was out stands -- anything else passed
over -- the create and what its failures say being the ones a device with a create alone is given
(`QueueTarget.sentByCreating`, `ReservationTarget`) -- with the USB slot waited for before a row to it while a
disk is kept with the cache, and a reason written when it does not answer (above). A row whose create met silence
may have been made all the same, and is held for the reader with a reason that says so
(`RecorderDriver.heldAfterSilence`, stored on the row and matched by its letters, so a rewording keeps the old
ones recognised): it goes again only when the reader sends it again, and then only on a list known to be whole --
fewer than the 200 one read lists, and no more said to be there -- that does not hold it. Otherwise nothing is
sent, it keeps its reason, and the answer says whether the list was too long or could not be read.
That recorder, and not whichever answers at the address: the app knows a recorder by what it
says it is, and another one taking its place -- chosen in the settings, or found at the same address after
a replacement or a new lease -- holds what was waiting with a reason on each row and a line on the strip
saying how many, until もう一度送る sends one to the recorder in play. With no screen, the overnight run
and the Shortcuts action leave such a recorder alone and say so in a notification, once, when something was
waiting; opening the app settles it. A programme that has already finished is dropped rather than sent; one that is
on air is still sent, since the recorder records what is left of it. A reservation the recorder refuses
with a reason of its own (a SOAP fault with an `errorCode`, such as 831 for a channel it cannot receive)
keeps the reason on the row and is not sent again until the reader asks, with もう一度送る on the row or
on the programme's sheet; a 503 or an answer with no code says nothing about the reservation, so that one
is simply sent again next time. (The client itself sends a request answered 503 twice more, half a second to
a second apart, before it gives up on it.) Only one flush runs at a time in the app, whoever asks, so the
screens and the overnight run cannot both send the same reservation. A round reads the queue once, as it
begins, and reads a row again in the turn it acts on it, for either device: before the device is asked for it,
and before it is taken out as found there. A row gone meanwhile is left alone and counted nowhere; one that
carries another reason than it was read with -- another recorder's arrival writes one on every row waiting for
a recorder -- is neither sent nor taken out, and is counted as held. The read comes before the device's own
steps for the row, so a reason written while a recorder's round waits for its USB slot is not seen.
Each row says which device it waits
for, and a device is sent only its own: whose rows a client takes is said by its kind (`QueueTarget.slot`).
The guide, the search results and the programme's sheet mark a waiting reservation 送信待ち, and the
sheet offers to send it again or delete it rather than the reservation form. What became of the queue is
said in one line at the top of the screen when the app sent it, and in a notification when the overnight
run did. The sentences are beside the queue's outcome (`PendingQueue.Outcome.summary`, `says(naming:)`). In
a home with a recorder alone they name no device. With a television saved the reader has two, and the app
has each sentence say which device the reservations went to (`said(withATelevisionSaved:)`): on the strip,
in the notification and in the Shortcuts action's answer, the last two saying of a recorder's round what a
round with no screen tells (above, under the notifications).

A reservation waiting for a television is sent by the television's driver (`TVDriver.sendWhatWaits`), in the
round RecorderKit has for it: when a connect has reached the television, in the background as well, and
when the reservations are pulled down, before the list is read. The phone's queue is looked at first. With
no row to go the television is asked nothing and no line goes up: a row with a reason on it waits for the
reader, and one whose programme is over is dropped unasked. While rows are sent the strip reads
テレビに送信待ちの予約を送信中, which holds back the television's buttons and not the recorder's. A round
that stopped is said on the television's own line where it is the link's to say. Silence loses the
television, and at the request that makes a reservation it has a sentence of its own, since the reservation
may have been made: it is not sent again, and the next sending reads the television's list before it sends
anything. A television that no longer takes the app's registration is said to need one at once, and is not
lost. A disk that is away, and answers that say nothing, leave the link and its line of what went wrong
alone, and the reservations go by themselves later. Silence is said once: a connect that meets silence
leaves on that line the sentence a create or a delete that met silence put there, which says the request
may have arrived.
What a round saw of the disk is written into what the app knows of the television, both ways: away when the
round stopped for want of it, and there again once a round got past the read it begins with. The settings
read it from there, and while it is away and a reservation with no reason on it waits for the television,
the strip says so as the last of its lines:
録画用の USB HDD が見つからないため、テレビへの予約は送っていません. What the reservations tab says under
what waits ends with the same sentence.
What became of the television's reservations is kept by its host and said on the strip after what the
recorder's sending said, each sentence naming its device; closing the line takes both, and so does leaving
the app. What each device's sendings say is added to what that device's half holds unread, no sentence twice
(`AppModel.adding(_:toUnread:)`; the recorder's count of rows held for another recorder alone comes first and is
said afresh each time), and with a television saved the line is shown in full, where a home with a recorder alone has it cut at three lines:
what making a reservation did to another comes last, and would be the first to go. The strip shows one line
at a time, and which is the model's to choose (`AppModel.strip`): work under way, another recorder having
taken over, this report, the demo, the local network permission, the recorder given up on, and then the
television's own -- to be registered, given up on, its disk away. The recorder's sending leaves a
television's rows alone, and with none of its own to go -- no row of the recorder's with no reason on it whose
programme is not over -- it asks the recorder nothing and puts no line up, as a television's does, so that it
does not wait its turn behind a television's round, nor flash 送信待ちの予約を送信中 at every connect for rows
held for the reader. When it has one, the recorder is made sure of first, under that line, and a recorder that
has dozed off is woken rather than sent creates it does not hear. A pull-down sends what waits and then reads
the list once, as a television's does. A row for a television is made by the programme's sheet (below).

The overnight run and the Shortcuts action send a television's rows as well (`TVDriver.sendWithNoScreen`, from
`BackgroundWork.sendToTheTelevisionNow`), beside the recorder's part and whether or not a recorder is saved, with
no link and once. The queue is read first, and with no row of the television's that goes by itself nothing is
asked. Then the MAC, with no cookie, held against the one saved as a connect holds it, and the round the screens
send. Nothing renews the registration, reads the power, wakes, deletes or writes to the Keychain, and a row held
for what it would stop from recording waits for the reader. What a run found is told in notifications of the
television's own (`tv-queue-flushed`, `tv-not-yet-sent`), each thing once (`ToldOnce`, kept under one key of the
defaults): what became of the rows, as the recorder's run tells it; the disk away, a registration wanted, another
television, when that is not what was told last; and a row that starts before the next overnight run and has not
reached the television, once, with what stands in its way, taken away again once none of its rows waits. Whenever
such a row is new, that warning names every such row still waiting, so that it does not take the place of one about
an earlier row that is still late. A sending of the app's own, a reservation made by hand or a delete that leaves
none of the rows warned of waiting takes the warning away and tells of them no more
(`ToldOnce.afterTheScreensSent`): the next run may come after their programmes have begun. A registration again,
and taking the television away, forget all of it and take the warning away at once -- a registration again in the
queue's turn once more -- and the notice of what became of the rows as well when the stop told last was a
registration wanted, so that a notice asking for the registration does not outlive it; a registration again takes
it away as well when that stop was another television answering, whose notice asked for the television to be added
again: only the one saved can be registered, and the one that answers the registration is saved as it. Taking the
television away leaves that notice, which is still so, and keeps that stop alone, with no rows and under no
registration: the television added again, by its address or from the search as the notice asks, is registered, and
that registration takes the notice away. What is kept does not say which notice carried the stop: one told with a
row found late is in that warning alone, and the notice of the rows a registration then takes away is an earlier
one, which may still be so. Which notices go, and what is kept, is RecorderKit's to say (`ToldOnce.withdrawn`,
`ToldOnce.kept`), and the app does as it answers. A run that forgets a registration wanted with nothing of the rows
to say in its place -- nothing waits, its round got as far as a row and has nothing to say of it, another stop
stands in the way that the warning carries, or its round was refused for a cookie that had changed under it --
takes that notice away itself (`NoScreenNotices.withdrawsQueue`): it is no longer so, and with nothing kept a
registration after it would leave it. A television that does not answer is said only there and in the action's
answer, never on its own, as a recorder that does not answer is said by its run only at the end of such a warning.
A run whose time ran out tells only what the queue says, less its sentence for a round that silence cut short, and
keeps nothing: a request the suspension cut would read as silence, which is inferred and not seen. What a run tells
once is read, decided, posted and kept inside the queue's turn: the turn of its round, just after the round
(`PendingQueue.flush(client:store:consenting:only:now:then:)`), or one of its own where it has none; what the
screens forget is forgotten in the turn too, in a task the screens do not wait for, since an attach asks for it and
is not to stand behind a round of their own on the client it has just retired, in the demo or not and of the cache
in play as it was asked. So a sending or a forgetting of the screens' in the turn, and another run's telling, come
wholly before a run's telling or wholly after it; a registration again and a cache made over also forget at once,
outside the turn, and once more in it, which comes after any telling the first fell inside. A registration's
forgetting in the turn leaves what a run whose round began after the registration has kept, under its cookie or a
later one, when it learnt something or had no stop told before to carry on: a run keeps, with what it tells, the
registration that was learnt under (`ToldOnce.registration`), and a round refused for its cookie once the cookie
has changed under it, registered again or renewed, asks for no registration in what it tells once; the action's
answer says the refusal, as it did. Such a round, if it got no further than a row -- nothing sent, found there,
turned down or passed over -- has learnt nothing of the television as registered now, and carries on the stop told
before, the disk away or another television, but not the want of a registration: the cookie changed under it, and a
renewal is the television taking the registration as good, so that stop is forgotten, kept under the round's
registration, the notice that asked for it is taken away, and the next want of one is told. A run with no round
keeps the cookie in the store as it began, before the queue was read, so that what it found before a registration
is forgotten with it, unless it learnt nothing and a run whose round began after the registration kept something
before its turn; and a run that learnt nothing carries a stop told before on under the registration it was told
under, so that a registration made since forgets it and takes its notices away. With no stop to carry on, what such
a run keeps is the reservations it found late, under the registration its round began under, or under the one kept
before where that is later: one whose round began after the registration keeps them, and its warning of them
stands, and so does what such a run kept when one with no round that began before the registration comes to its
turn after it. With a television saved, the settings' footers about notifications and arriving home speak of both
devices.

Reserving a programme on a television is the driver's as well (`TVDriver.reserve`), and it makes nothing by
itself. The reservation is written to the phone's queue first, for the television and in DR, and the queue is
asked to send that one row: the round is the one way a reservation is made on a television, whether at a
connect, a pull-down or because the reader asked. What it came to is handed back as a value with its sentence
in it (`Reserved`): made, with whatever the television's list showed it did to other reservations; held,
because it would stop reservations from recording that the reason on the row names; kept on the phone, because
the television could not be asked or its round stopped; or neither made nor kept. A television that cannot be
asked is not connected to for it, and what is turned away before anything is sent -- a repeat a television
is not sent, a programme that is over -- is said in the result and leaves the television's line
alone. The host (`DeviceHost.reserve`, with the television's `afterAReservation`) keeps the list read after a
reservation that was made, reads the queue on screen again and takes the warning of rows not yet there away
once none of them waits; it puts nothing on the strip, since the result is what says it.

A reservation on the recorder goes the same way (`RecorderDriver.reserve`): under 予約を送信中, once the recorder
has been made sure of and the USB slot waited for where it names the USB disk, it is written to the phone's queue
and that one row is sent in a round of its own, which reads the list first. A programme the recorder lists
already is made with no create sent, and said so: 「レコーダーにはこの番組の予約がすでにありました。」. What it
came to is what the round says, in the same value: made; turned down with a reason of the recorder's own -- 831,
or a 402 on the internal disk -- kept with that reason for the reader, the sheet saying 送信待ちにしました with it
and the line left as it was; passed over -- busy, standby -- kept with no reason, to go by itself
(「レコーダーがほかの操作中かスタンバイ中で受け付けなかったため、予約をこの端末に保存しました。…」); silence at
the create, held for the reader with the reason above, which the line says too; silence before it, at the list,
kept to go by itself; a programme over by the round's turn, dropped. A refusal that the USB disk picked could be
behind keeps nothing, and the sheet that offers the disk asks for another. The round is the queue's turn, which
every sending in the app takes, so a sheet's 予約を送信中 can wait behind a television's round or a run with no
screen for as long as that takes. A recorder given up on, and one that has not said which it is -- a connect
under way, a reconnect it answered busy -- has the reservation kept at once, and one the check before it hears
busy has it kept too, nothing sent; a recorder let go of on the way -- another answering a connect, another
address chosen -- has nothing kept or sent for it, and the result says another recorder answered, unless its
round made it, or did not see the row: another sending took it first, and may have made it on the recorder let
go of, so the result says that it could not be confirmed, as without the arrival. A create that met silence once
the recorder had been let go of keeps nothing either, but it may have arrived: the line and the result say so in
the sentence a change or a delete that met silence says (「送信の途中でレコーダーの応答がなくなりました。…」), and the newcomer is not
given up on. The system's question about notifications comes only for a row that goes by itself, and never in
the demo.

もう一度送る goes to the device the row waits for (`AppModel.resend`). On a television's row it is the
driver's (`TVDriver.resend`): that one row is sent, under テレビに送信待ちの予約を送信中, and the strip says
what became of it. A reason the television gave is taken off first, so that the row goes with the rest from
then on. The reason for what the reservation would stop from recording stays on the row:
sending the row again is the reader's consent to that sentence. The television is asked again all the same,
and the reservation is made only when the reason on the row in the turn it is sent, and the sentence the
television's answer makes, are both the one the reader pressed on, letter for letter. A consent is for one
round: a row it left unsettled loses the reason and is asked about afresh. A television that cannot be asked
is connected to, since the reader asked. What the row came to is handed back as a reservation's is
(`Reserved`), for the screen the reader asked on (`AppModel.sendAgain`). The reservations tab says in an
alert whatever the row itself does not say (`Reserved.besideItsRow`): why a held row was not sent, how a
freed one goes by itself, the reservations a fresh answer names as the ones it would stop. Of a row that was
made it says nothing more: the row leaves what waits, and the strip says so. On a recorder's row it is the
recorder's driver's (`RecorderDriver.resend`), the same way: that one row, under 送信待ちの予約を送信中, its
reason taken off once the recorder has been made sure of -- the check may wake the recorder, whose attach sends
what else waits, and the row then goes in a round of its own after it -- and a recorder given up on connected
to. A row held after silence at its create keeps its reason, which is the reader's consent to send it once more
(above), and goes from here once a connect has made the recorder one that can be asked. Any row sent again while
another recorder arrives keeps the reason that arrival writes on it, whatever its create is answered with, and
is answered as a reservation is: that another recorder answered, unless its round made it -- or, for a row
another sending took first, that it could not be confirmed, and for a create that met silence, that it may have
arrived. What it came to is handed back in the same value, and a row another sending took first is answered from
the list read after its round: made, or 「予約できたか確かめられませんでした。予約タブで確かめてください。」. On that tab each waiting row says
its device once a television is saved, what is said under the rows goes by the devices they wait for, and a row
is held back from もう一度送る and 削除 while its device works -- the recorder's while any line of the recorder's is on
the strip -- and at the question before the delete as well, for work begun while it was up
(`AppModel.deleteWaiting`).

The programme's sheet is where a reservation on a television is asked for. With a television saved, 録画予約 says
first where the reservation goes (予約先), among the devices that can still take the programme
(`AppModel.destinations(for:)`): those that neither hold it nor have it waiting, so that one programme can be
reserved on both. Both free is a choice, which opens on the recorder; one free is a fixed line; a home with
one device has no such row. Under it is what the device takes: the recorder's rows as they have always been,
or the television's one mode (DR) and the repeats it is sent for the programme (`TVDriver.repeats(for:)`),
with no row about clashes, since the television is asked nothing until the reader reserves. The repeat goes
back to しない whenever the section becomes the television's. The question names the device its section showed
when 録画予約する was pressed and reserves on no other, whatever the lists read meanwhile; and with two devices the
section is not read afresh until the answer has been closed, since falling back to the recorder under a
television's answer would have the recorder asked what would clash on account of a reservation that was the
television's.

One entry reserves for both devices (`AppModel.reserve(_:on:quality:repeating:)`) and answers in the one value
(`Reserved`); the recorder's is its driver's (`RecorderDriver.reserve`, above). Under a request of its own to
either device -- a reservation, a row sent again, a delete of a reservation -- nothing on the sheet can be
pressed and the sheet cannot be closed, and the request's line (テレビに予約を送信中, 予約を送信中, 予約を削除中 and
the rest, the recorder's naming the recorder once a television is saved: レコーダーに予約を送信中) is a section of its own: what the request came to is said in the sheet's one alert and nowhere else.
On the recorder that can be more than a minute: a waking, or a wait of about fifty-four seconds for a connect or a
check, and the slot's reads after it. A delete of a waiting row waits for the queue's turn with no line up, so the
sheet counts those, and while the count is not nought it cannot be closed, and either device's 録画予約する,
もう一度送る and 予約を変更する and the recorder's 予約を削除 wait: a reservation on the recorder waits for the same
turn as the delete, which would come back first and close the sheet under it. Made closes the sheet, after what the
device had to say of it (レコーダーの予約 or テレビの予約). A reservation that would
stop others from recording comes back as a question, それでも予約しますか？, put as the row's reason without its sentence
about もう一度送る. それでも予約 is the held row sent again (`AppModel.consent`): the consent to that sentence, with
nothing said on the strip, since the row never waited, and an answer that names others asks again. キャンセル takes
the row off the phone (`AppModel.decline`), so that nothing was made and nothing waits. Kept says 送信待ちにしました
and closes the sheet. But a row left with a reason that is not what is being said -- consented to, and not
sent because the television could not be asked -- is said under 送信待ちのままです and the sheet stays open on it: it
does not go by itself (`Reserved.leftForTheReader` says which row that is). Not done is said under エラー.

The sheet has a waiting section for each device a row of the programme waits for, under the device's name once
a television is saved (テレビ・送信待ち). もう一度送る on a television's row there is answered by the same alert, with two
differences: a row that still waits is said under 送信待ちのままです, and キャンセル at the question leaves the row as it
was. That button and the row's delete are held back while the row's device works, and the delete goes through
`AppModel.deleteWaiting` as the tab's does. A recorder's row there is answered the same way.

A programme that has begun is sent to a television as it is to the recorder. The sheet offers the television
for it, `TVDriver.reserve` lets it through, and the round sends a waiting row whose programme has begun as it
sends any other, until the programme ends and the row is dropped. What a television that is switched off does
with a create whose start has passed -- whether its panel lights, what it answers -- has not been seen yet:
the first use of this build is the measurement.

Taking the television away in the settings takes what waits for it as well, unsent
(`AppModel.takeTheTelevisionAway`). The question says how many reservations that is, counted on the phone,
and when they cannot be deleted the television stays and the footer 外す was pressed under says why, above the
television's own line when that stands (`whyTheTelevisionStays`): the answer of the button, which goes at the
next press, with the television or when the app is left, and not the television's line, since the television
said nothing. It is not offered while the
television works, when a sending may have one of those rows in hand. And 外す is held to the count its
question gave: where that is no longer what waits -- a sending came and went while the question was up --
nothing is taken away, and the question counts again the next time. 外す and the delete of a waiting
row do their work in the queue's turn (`PendingQueue.betweenFlushes`), so that a sending under way
is over first, the action's and the overnight run's included, which the television's own busy state does
not show: the wait is one round at most. That the action shares the queue is Apple's word, not seen on a
phone: it is an intent in the app's own target, which Apple's session "Dive into App Intents" (WWDC22) says
needs no coordinating "across processes" and is run, in the background, by the app itself launched "in a
special mode without scenes"; its article "Creating your first app intent" has the other way, "You can also
place your app intent types in an app extension, and run them in a separate process from the rest of your
app." The delete reads the television's list in its turn, before it deletes anything. Where the list holds the
row's programme -- though the row still waits, as one does whose create the television took and whose answer
was lost -- the row is taken out of the queue as a row made, and the reader is told that it was made before the
delete and where to delete it, not that it was deleted (`TVDriver.madeBeforeItsDelete`:
「「…」は、削除する前にテレビに予約されていました。取り消すときは、テレビの予約を削除してください。」). So is a row a sending took meanwhile whose programme is not
over, though the list cannot be read: while the television is in play, nothing else takes such a row out but
the app's own delete, and a row has one delete at a time -- a second, asked for while the first waits its
turn, comes back at once with nothing said. What the delete cannot tell: a row whose create the television
took and whose answer was lost is deleted unsent, with nothing said, when the app's own link cannot read the
list -- likely, since a television silent to the action is usually silent to the app as well -- and the
television keeps the reservation. A recorder's waiting row is deleted the same way
(`RecorderDriver.deleteWaiting`): in the queue's turn, said made when a sending made it first, and said made too
when the recorder's list holds its programme -- but for a row held for another recorder, which was never sent to
the one listing it. That list is read in the turn only while the recorder can be asked with no check before it
-- it answered lately, no check is out, nothing was heard in its place -- and on the client in hand, never
through the check: a check can wake the recorder, whose attach sends what waits, which waits for the very turn
the delete holds, and neither would ever end.

Arriving home does not send it by itself: iOS wakes no app because a network has come. For that there is a
Shortcuts action, 送信待ちの予約を送る (`BDBridge/SendWaitingIntent.swift`), for an automation on joining the
home Wi-Fi, which since iOS 17 can run without asking; the settings say how to set one up. It runs in the
background and reads the queue before anything goes on the network, so that the arrivals with nothing
waiting -- most of them -- do not wake the recorder. Otherwise it wakes it, sends through `PendingQueue` as
everything else does, one flush at a time with the screens, and says what became of it in a notification,
as the overnight run does. The television's rows go beside that (above), not after the recorder's waking.
Run by hand it answers with the recorder's sentence and then the television's, and with
送信待ちの予約はありません。 once when neither had anything to send.

A reservation that the recorder answers and turns down is kept with its reason, as a waiting row turned down
is, and waits for the reader; one it answers busy goes again by itself; one whose create met silence waits for
the reader to look. Only a change or a delete is never kept: what it came to is said, and the reader asks again.

### The remote

A round button at the lower right of each tab's screen opens a remote for the recorder and for the television,
once there is either (`remoteButton`, `AppModel.offersRemote`; `BDBridge/RemoteView.swift`). It is put on the
screen's own content, on the list's side of the column an iPad opens beside it, so that it is never over the
column; the pages pushed from a screen have none. A list leaves room at its end for it, a bar at the foot of a
screen's content lifts it (`liftsTheRemoteButton`), and it stays down behind the keyboard. In the guide's grid
the zoom buttons, which had that corner, stand to its left. On an iPhone the remote is a sheet; on an iPad it is
a popover from the button, which stands to the button's leading side, over the list, and leaves an open column
as it was (the system takes the edge asked for from iPadOS 18.1 on, and puts the popover where it likes before).

The remote is laid out from its state alone (`RemoteState`, one for each opening): the device it is turned to,
in a row of its own where there are two; the one line it speaks in, beside the power's button; the page's
buttons; and the three pages at the foot. The line is beside the power's button, and not in a row that comes and
goes, so that the keys stay where they are under the finger; at the accessibility text sizes, where there is no
room beside the button, it goes under that row. The remote has no strip, which a recording's sheet has: the strip
says whatever the app is doing, and came and went above the keys. Its own line says the recorder's line while
the remote waits on the recorder for what takes seconds -- for it to come on, after 電源を入れる or the power's
button, or for a press whose check met silence and which waits while the recorder is woken. A press out to a
connected recorder says nothing, whatever else the app is doing with the recorder. A device known
to be in standby has its buttons drawn fainter and pressable all the same, and a press on a recorder in standby
asks before the recorder is switched on.

## What is missing

Finding the recorder over SSDP. It needs a multicast entitlement from Apple, and the scan it would replace
looks through the subnet in about seven seconds, so it has not been worth asking for.

Keyword reservations made from the guide, as the server's rules do. The recorder's own keyword conditions do
the same with the app closed, so they have not been needed.

Taking a recording anywhere: the app does not copy, export or dub recordings, to the phone or to a disc. It
plays them on the television the recorder is connected to, and that is all.
