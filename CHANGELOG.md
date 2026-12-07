# Changelog

Notable changes to Eavesdrop, newest first. Entries under **Unreleased** are the
draft release notes for the next submission — when a version ships, that heading
becomes the version number and a fresh Unreleased section opens above it.

Two numbers move independently, both set in the Xcode target:

| Setting | Shown as | When it changes |
| --- | --- | --- |
| `MARKETING_VERSION` | Version, e.g. `1.1.0` | Patch for fixes, minor for features, major for a rewrite |
| `CURRENT_PROJECT_VERSION` | Build, e.g. `4` | Every build submitted to App Store Connect, never reused |

Written for a reader deciding whether to update, so entries say what changed for
them rather than which file moved.

## [Unreleased]

### Added

- **Add an episode with one tap.** On a show's All Episodes list the round
  button on an episode you do not have yet is a plus rather than a play button,
  so taking one is a single tap on the row you are reading rather than opening
  it first. It shows a tick for a moment and then becomes a play button, because
  by then the episode is yours. On a show set to download new episodes, adding
  one downloads it too — which is now true wherever you add an episode yourself,
  rather than only when a feed refresh finds something new.

- **Slide along the tab bar to change page.** A thumb dragged across it takes
  the selection with it, the way a finger dragged across a segmented control
  does, so moving two or three pages is one gesture rather than one tap per
  page. Tapping a tab is unchanged, including tapping the page you are on to
  return to its top.

- Diagnostic Logging, in Additional Settings. Off by default; records what the app
  is doing to a file you can share.

- Trim Silence, in the audio sheet and per podcast. Shortens the pauses between
  sentences, so an episode takes less time to hear while chapters, bookmarks and
  the transcript stay where they were.

- Trim Silence in Podcast Defaults, so it can be set for the whole library at
  once. The page lists every show against that default, and says which ones are
  following it.

- Catch Up cards open beside Discover on iPad instead of over it.

- Time saved by trimming, in Listening Stats.

- Go to Podcast in the press-and-hold menu in Playlists and Latest, and the cover
  beside an episode opens its show.

- Go to Podcast, when you hold a Continue Listening card.

- An app icon picker, in Appearance.

- Every icon has a light and a dark drawing, and iOS swaps them with the phone.

- The launch screen opens in whichever icon you picked, in the right drawing for
  the appearance.

- **iPad, properly.** Not a stretched phone. A bottom bar of its own, and a side
  panel so opening a show doesn't take the library away — it opens beside it, and
  the folder you came from is still there behind it. Home has three arrangements,
  deciding which two sections stand side by side, with your own section order
  still deciding what comes first. Discover and Latest are laid out for the
  width, and density follows the orientation. The player is a panel rather than a full screen: the cover pinned
  above, with chapters, Up Next and the notes swiped beneath it.

- **Catch Up**, a carousel at the top of Discover, for the seasons a library
  forgets. Three cards a day, one to a show — a season you added months ago and
  never started. Capped, because shows that put a whole run in season one turn
  "Season 1 · 110 episodes" into a wall. A show rests a fortnight after it
  appears, and the day's three are written down, so relaunching doesn't deal a
  fresh hand.

- **Add or download a whole season**, from the menu on a podcast's page when a
  season is selected.

- **Skip Trailers & Promos**, under New Episodes. Episodes whose titles announce
  something — trailer, teaser, promo, introducing — stay out of the queue and the
  downloads. Matched conservatively and word-aware: "preview" is not on the list,
  because a football show's season preview is the season preview, and "promo"
  does not match "promotion". They still appear in the feed and still play if
  chosen.

- **Cancel on the setup sheet**, which undoes a follow rather than closing on it.
  The sheet appears after the show is already in the library, so the tap that
  opened it is the tap that added it.

- **Latest**, a tab of its own. What the shows you follow have published in the
  last fortnight, newest first and grouped by day. Every other screen is keyed to
  something you did — Continue Listening to what you started, Up Next to what you
  lined up — and none of them said what arrived. A show you are working through
  from years back while also taking each new episode was invisible in all of them.
  It opens on the shows set to follow new episodes, and swiping a row from the
  right dismisses it. Played and dismissed clear an episode; queued does not,
  because lining something up is not being done with it.

- **Transcripts**, from the player's actions menu, for shows whose feed carries
  one. Publisher-provided: nothing is generated and nothing is sent anywhere. The
  list follows playback and stops the moment you scroll, tapping a line seeks to
  it, and there is a search box. The entry appears only when there is something
  to read.

- **Alert Delivery**, under New Episodes in Settings. Reports each of the four
  things that have to be true before a posted notification is seen — permission,
  banners, Notification Centre, and whether Scheduled Summary is holding it —
  names the first one that is wrong, and sends a test notification five seconds
  out so you can lock the phone and watch it arrive.

- **Background Refresh says what is stopping it**, on the same screen. Whether
  iOS is holding a request to wake the app, and when it last did. Where it is
  holding nothing, the two switches that would explain it are now read and named:
  Background App Refresh being off or restricted for Eavesdrop, and Low Power
  Mode. Neither was checked before, so "Not queued" could not tell a switch you
  can go and turn on from iOS simply not having got round to it.

- **Plain Backgrounds and True Black**, in Appearance. The first drops the
  ambient colour behind every screen for a flat one; the second takes dark all
  the way to black, which an OLED display leaves unlit.

- **A folder suggestion when you follow a show**, on the card that appears, based
  on the show's own category — the same rule Smart Folders sorts by, asked one
  show at a time.

- **Storage**, in Settings, replacing the Downloads tab. Grouped by podcast and
  largest first, each row carrying a bar drawn against the biggest, so what is
  taking up the space is legible before a number is read. The total sits against
  the free space on the phone, since a size on its own answers nothing. Swipe a
  show away to delete its downloads, or open it for its episodes, biggest first.

- **Delete Played Episodes**, on that screen, with its count and its size on the
  button. Deleting what you have already heard is the one sweep nobody regrets,
  and it cuts across shows in a way that grouping by podcast cannot.

- **A downloads button in the Home toolbar**, present only while something is
  transferring. It opens the transfers in a sheet, where each row carries one
  button for whatever is stopping it — Download for a transfer held back from
  cellular, Retry for one that failed — so a single episode can be taken over
  cellular without releasing the rest. Swipe a transfer away to drop it.

- **New episode alerts.** A notification when a show you follow publishes. Off by
  default, per podcast, and posted by the app itself — nothing about what you
  listen to leaves your phone. It arrives promptly: the app is nudged to go and
  look shortly after shows publish, rather than waiting for iOS to decide it is
  worth waking, so an alert usually turns up within the half hour. The nudge
  carries nothing — only that somebody, somewhere, has published — and the app
  works out whether any of it is yours here on the iPhone. Needs Background App
  Refresh switched on, and iOS limits how often any app can be woken this way,
  so several shows publishing at once may arrive together.

  The show's own cover shows where the app icon normally sits, so an alert is
  legible without opening it. Because that only happens for a notification told
  as a message from someone, this kind of alert also breaks through your
  scheduled notification summary rather than waiting in it.

- **Smart Folders**, from the folder button on Home. Sorts your library into
  folders by each show's own category, and shows exactly what it would do first —
  which folders, how many shows in each, with any of them untickable. It warns you
  when one category would swallow a third of your library, because that folder has
  the same problem the library had.

- **Dissolve Folders**, alongside it. Removes folders and leaves every podcast in
  your library, unfiled.

- **CarPlay.** Four tabs — Home, Playlists, Latest and Downloaded — with covers on
  every row, and nothing in any of them you have not already chosen: Home lists
  only the shows with something added or downloaded, and opening one shows only
  those episodes rather than its whole archive. Pinned shows come first, in the
  order you pinned them — the answer you already gave on the phone about which
  shows you come back to is the one a car needs. Latest shows the same fortnight,
  filtered the way you set it on the phone.

  Downloaded is shaped like Home — shows first, then their episodes — and is the
  one tab where every row will play with no signal at all. Only Latest is a flat
  list, because what arrived is a single sequence rather than a set of shelves.
  Choosing an episode opens CarPlay's own Now Playing screen, with the queue one
  tap away on its Up Next button.

  The CarPlay player carries speed and both voice settings. Speed is the system's
  own rate button; the rest sit behind one button, as three rows that cycle when
  touched with their current value beside them — a row you can hit at a junction
  rather than four small segments to aim at.

- **Voice Levelling**, alongside Voice Enhancement in the player's audio sheet and
  under Voice in Settings. Brings quiet or distant speakers up and loud ones down
  as the episode plays, so two people in the same conversation sit at the same
  volume instead of one of them being a reach for the volume control. It levels
  *within* an episode — it measures the last fraction of a second and moves the
  gain slowly, so it needs nothing scanned in advance and works on streams as
  well as downloads. Loudness matching *between* episodes is a different thing and
  is still not offered.

  It works both ways: a quiet passage is lifted and a loud one held back, each
  toward the same target. The three levels are how much of the gap they close.
  **1** corrects half of it, **2** seventy per cent, and **3** ninety — everybody
  at much the same volume whatever they did to get there, which on a noisy
  recording brings the noise up with them and is the trade rather than a fault.
  Each level has a limit on how far it will go, and throughout, holding a talker
  back is capped lower than lifting one: a loud speaker is already audible, and the
  job there is only to stop them dominating.
  Every level holds the gain steady during pauses rather than swelling the silence,
  and a ceiling means lifting a quiet talker cannot clip.

- **Voice Enhancement has three levels too.** Level 1 is exactly what shipped
  before, to the decibel. 2 and 3 add the move it never had: a dip in the low mids,
  which is what "muffled" actually is — 300–400 Hz piling up from a close mic, a
  small room or a phone line. Taking that out does more for a distant speaker than
  lifting the top does. Each level also cuts a little more rumble and brings
  consonants a little further forward. The scale stops where it does deliberately:
  a stronger curve was built, judged too much on anything decently recorded, and
  dropped rather than kept for the rare show that might survive it.

  Both are off by default, remembered per podcast, and take effect on the next
  fraction of a second — so a level can be judged against the passage playing
  rather than the next episode.

  On a show delivered as a live stream both controls are greyed out and say why.
  There is no audio file to work on in that case, only a feed of it, and a setting
  that silently does nothing is indistinguishable from a broken one.

- **An actions menu in the player** — mark as played, bookmarks, go to podcast,
  delete download.

- **Artwork Colour**, in Appearance. Folder and playlist pages take their
  background from the covers inside them. Switch it off for the same neutral wash
  a podcast's page has.

- **Voice Enhancement**, from the player's audio button or a podcast's settings.
  Cuts rumble below 80 Hz and lifts the range consonants sit in, so a quiet or
  distant speaker is easier to follow. Off by default and saved per podcast — a
  show that needs help says nothing about the rest of your library. Deliberately
  gentle: a well-produced show should sound much the same.

- **Search the podcast list when building a folder**, the same field the playlist
  editor has. Picking four shows out of a hundred meant scrolling all hundred.
  Shows already in the folder stay visible while you search, so ticking one off
  doesn't make it vanish under your finger.

- **Continue Listening**, a row across the top of Home for picking up where you
  left off. One card per show, six shows, most recent first, and a show untouched
  for a month drops out rather than lingering as a reproach. What each show offers
  is the episode you are part-way through, or else the *next* one after the last
  you finished — not the newest, which is the wrong answer for anyone working
  through an old season. Turn it off in Appearance, or from the layout card.

- **Speed & Trim**, one button on the player where speed and trim used to sit
  separately. The trim was only ever a label there — it showed the numbers and
  could not change them — so setting it meant leaving the player and finding the
  show's own settings. Now both are in the sheet behind the speedometer, and both
  save to the podcast that is playing.

- **Your own library is searchable from Discover.** A podcast you added by
  pasting its RSS URL — a members' feed, anything self-hosted, anything Apple
  never listed — could not be found by typing its name, because only Apple's
  directory was being searched. Library matches now come first, appear as you
  type rather than after the search request, and are still there when the network
  is not. Norwegian names match however they are typed: ø, æ, å and the rest work
  spelled properly or spelled plainly.

- **A region for the charts**, from the globe in Discover. Browse another
  country's top shows without changing anything else about your phone. Follows
  your device region until you pick otherwise.

- **Open Player on Play**, in Settings › Playback. Off by default, so starting an
  episode from a list still leaves you in the list. Turned on, the full player
  opens when you start something — but never when the queue moves on by itself,
  and never when you simply resume what was already loaded.

### Changed

- **Trim Silence is now a single switch, and shortens pauses instead of hurrying
  them. It no longer clips the word after a pause.** It was Off / 1 / 2 / 3 and
  played a pause faster, which could not be made exact: the change of speed
  reached the ear at a different moment through speakers, Bluetooth and AirPlay,
  and the word after the pause was sometimes caught in it. Now the pauses are
  shortened in the episode before it plays, to a natural beat rather than
  removed, so nothing that is said can be touched whatever it is played through.
  Episodes are measured again to match — soft words and breathy starts are better
  protected, and shorter pauses are found. Chapters, bookmarks, the transcript and
  your place all stay where they were, and the time left counts what is actually
  left to hear. Switching it on or off partway through an episode pauses for an
  instant.

- **A trim longer than a minute is said in minutes.** Intro and outro trim
  read as plain seconds however long they got, so an outro of 70s was a number
  to work out rather than read. Past a minute it now says 1m 10s, and a whole
  minute says 1m.

- **Up Next lives directly beneath Now Playing, in one continuous scroll.**
  It was a capsule button that opened the queue as a screen of its own. Now
  swiping up over the artwork scrolls the player up and the queue into
  view, the way scrolling any page reveals more of it, with a header naming
  how many are waiting and a Clear beside it that empties the queue without
  touching what is playing. Swipe a row to remove it, or hold and drag to
  reorder, the same as the Up Next tab.

- The menu on a podcast page is grouped rather than listed. The actions that work
  on every episode at once are under Add & Download, Mark and Remove, which leaves
  Unfollow on screen instead of below the fold.


- **The player says what show you are listening to again**, under the artwork and
  above the episode title. It went when the player was made quieter and the header
  it sat in was removed, which left nothing on the screen naming the show. Tapping
  it opens that podcast — the same place the actions menu's Go to Podcast goes,
  two taps closer.

- **The audio sheet fits on one screen.** Each voice control is one row — its name
  beside its Off/1/2/3 — rather than a stack of name, control and caption; speed
  and trim share a heading, since they are the same question asked twice; and the
  standing explanation under the voice controls is gone, kept only for the shows
  where a control is greyed out and the reason is not guessable.

- **Playlists and Latest open a page beside the list on iPad**, the way Home
  already did. Tapping an episode in Latest, or a playlist in Playlists, opens it
  in a panel on the right and leaves the list where it was — so you keep your
  place in a fortnight of arrivals instead of losing it to look at one episode.
  Anything opened from inside the panel stays inside it. Starting the full player
  takes that column, and what the panel was showing moves across to the left
  rather than closing; it returns when the player does.

- **Holding the mini player's play button asks where your thumb is.** The
  question rose from the bottom of the screen, while the same question in the
  full player hangs off the button that raised it. It now does that in both
  places.

- **The player is quieter and larger.** The show's name and the minimise button
  are gone — swipe down on the artwork to put it away — and the artwork fills the
  space they held. The transport is bigger, the times are more legible, and the
  controls are pulled back off full contrast so the artwork holds the eye.

- **Up Next is a plain list**: swipe to remove, hold and drag to reorder, nothing
  else. It decides what plays next, not what is in your library, so the download
  and add buttons are gone. The player's own queue works the same way.

- **Folders and playlists have no icon or colour picker.** They take their
  character from the shows inside them instead, which needs no choosing and stays
  right as the contents change.

- Season tabs on a podcast page list only the seasons the visible list has. On
  Downloaded & Added they were offering every season the show has ever published,
  so most of them led to an empty list.

- The tab bar is Home, Playlists, Latest, Up Next, Discover. Downloads left it
  for Settings; Latest took the slot.

- **The sleep timer is a wheel** rather than a row of presets. The presets covered
  six durations and the one wanted was regularly not among them, so the timer got
  set to whichever was nearest and topped up afterwards.

- **Episodes no longer show their download size.** What matters on an episode is
  that it is on the phone; how much room it takes is a question about the library,
  and Storage answers it where it can be acted on. A podcast's settings no longer
  reports its total either.

- Folders are listed in name order everywhere, sorted the way the language you
  read sorts them.

- The player's actions open above the row they came from rather than over it, and
  its controls sit on white capsules over a light backdrop and barely-there ones
  over artwork.

- The Downloads tab is gone. A screen for finding out why the app is taking up space belongs where
  you go when the phone is full, not beside the ones used every day.

- The Discover tab and the screen it opens are both called Discover. The tab said
  Search, which is one of the things that screen does rather than the whole of it.

- Cleanup says which rules it will apply rather than only its name.

- Refreshing every feed on launch is off by default, and the switch is now
  **Refresh feeds when opened**, under Network in Settings. The same sweep already
  runs on a scheduled background wake, and doing it at launch was the most visible
  stutter in the app. The footer says what happens when it is off, which the old
  wording left you to work out.

- The "fetching episodes" banner appears only when somebody asked for the sweep —
  a pull-to-refresh, or the minutes after a restore, when the library would
  otherwise look finished and oddly empty. A scheduled wake is supposed to be
  invisible, and a banner announcing it is the app talking about its own
  housekeeping.

- Playback speed moves in 0.05 steps rather than 0.01.

- Trim is one row everywhere it appears — the player, a podcast's settings and
  the global Trim page — with intro and outro side by side and the sliders gone.
  They cost a row each to set a number that moves in five-second steps, which put
  the outro under the fold. The row stacks by itself at large text sizes, where
  two steppers no longer fit across.

- Grid tiles show the podcast's name and nothing else. The author underneath was
  small enough to be unreadable at three or four across and rarely what anyone
  was looking for — the cover already says which show it is. List rows and the
  podcast's own page still show it.

- The time remaining in the player counts to the end of the episode, not to
  where an outro trim stops it. Counting to the trim point made the trim
  invisible — the clock reached 0:00 at the very moment playback stopped, exactly
  as it does with no trim at all, so a working thirty-second outro was
  indistinguishable from a broken one. An episode now visibly stops with the
  trimmed time still on the clock, and the stretch that will not play is marked
  on the scrubber.

- Switching genre on Discover no longer empties the list first, reshuffles it, or
  moves the region button. A genre you had not already opened made all fifty rows
  animate out and the section collapse upwards before the new ones arrived — and
  a genre you had opened swapped instantly, so the list behaved differently
  depending on where you had been. The outgoing chart now stays put, dimmed,
  until the new one is ready, and neither the list nor the region button beside
  it moves while that happens — a show trending in more than one category used
  to be read as having moved rank rather than the whole list being replaced, and
  the region button visibly slid as the spinner beside it came and went.

- Discover shows the **top 50** rather than the top 30. No extra requests: the
  chart still arrives in one call and every show in it is resolved in one more.
  The rows are now built as you scroll to them, so a longer chart does not mean
  fifty artwork downloads at once.

- The **Most unplayed** sort is now called **Most to listen to**, which is what it
  actually does. It ranks shows by the same number as the badge on the artwork —
  unplayed episodes among the ones you have downloaded, added or queued — not by
  everything unplayed in the feed, which would have sorted by how long a show had
  been running.

- **Remove All from Added**, in a podcast's toolbar menu, for when a shelf has
  filled up with more than you meant. Clears what was added or queued and leaves
  downloads alone — deleting files is what Delete All Downloads is for.

- **Mark This and Older as Played**, from an episode's long-press menu. Catching
  up on a show you've fallen behind on is one tap instead of dozens. "Older"
  means published earlier, so the command means the same thing whichever way the
  list is sorted.

- Category filtering on Discover. A scrolling row of chips under the search field
  swaps Top Shows to the chart for that category — True Crime, News, Comedy,
  Sports and fifteen more — with All showing the overall chart as before. The
  seven common genres sit in two rows, with More revealing the other thirteen.

- A progress screen for OPML import that stays up through all three stages —
  adding subscriptions, fetching episodes, preparing artwork — so the heavy
  first-run work finishes before you start using the library, instead of
  underneath you. Shows which show it is on, ends on a summary you dismiss
  yourself rather than vanishing, and can be stopped without losing what has
  already been added. Importing into an existing library only warms up the shows
  it actually added.
- Feeds that couldn't be imported are now named. The summary's failure count
  expands to show which shows failed and why, and a warning appears during the
  import rather than waiting until the end.

### Fixed

- **New episodes arrive even if you were on cellular when they did.** A show set
  to download new episodes skipped them entirely when the refresh that found
  them happened on a cellular connection with Wi-Fi-only downloads on. They were
  not downloaded, which was intended, but they were also never added, never
  listed as waiting, and never picked up on the next Wi-Fi — by then they were no
  longer new, and nothing offers an episode twice. They are now added and
  queued, and the transfer waits for Wi-Fi like any other.

- An episode that starts playing from somewhere other than the queue itself — a
  playlist, a podcast row, Continue Listening, CarPlay — no longer goes on
  showing as queued. It stayed marked queued and listed in Up Next behind
  whatever was actually playing, unless it had been reached by working through
  the queue in the ordinary way.

- Playing an episode in CarPlay lines up what follows it in the list you tapped.
  Nothing queued anything in the car before, so every episode ended in silence
  and the Up Next button was always dimmed.

- Playing from Continue Listening lines up the rest of the show, the way playing
  from the podcast page already did. Resuming from a card played that one episode
  and stopped, so whether the queue filled depended on which way in you took.

- Catch Up no longer shakes as it changes card.

- Discover says when there is no internet connection, rather than reporting the
  charts as unavailable.

- A genre you opened without a connection loads once the connection is back. It
  used to stay empty for good.

- Skip intro and skip outro now apply to the episode playing. Changing either
  mid-episode did nothing until the next one, so an episode a minute from the end
  played to the end and the setting looked broken rather than late.

- **The player no longer draws into the top half of the screen.** Coming back
  from the background could leave everything correct but sized to half the
  window, with the rest blank, and moving between tabs would not put it right —
  only reopening the app did. The app measured the space it had been given and
  then held itself to that measurement, so a size read at a bad moment stopped
  being a stale number and became the layout.

- Listening no longer keeps the library redrawing behind a dark screen. The
  playback position was written every five seconds, and each write quietly set
  the shows on the tab behind it drawing again — for as long as you listened,
  screen off, to no purpose. It is saved every thirty seconds now, and always on
  the way out of the app.

- The launch screen no longer shows a faint edge around the icon.

- Scrolling stays smooth while the app checks feeds after you open it.

- The episode page's buttons match the size used everywhere else.

- The Playlists tab opens immediately instead of pausing on the way in.

- Up Next opens faster the first time you go to it after opening the app.

- The switches on the podcast settings screens respond immediately.

- Voice Enhancement no longer crackles.

- Voice Levelling holds the stereo image still.

- The voice settings show their full names.

- Pull to refresh on Latest no longer leaves the list parked below the top.

- **Home remembers how you sorted it.** The sort chosen from the toolbar lasted
  until the app was next opened and then went quietly back to Title, while every
  other choice of that kind was remembered. It now persists — and CarPlay reads the
  same answer, so the library is in one order wherever you look at it.

- **The lock screen, CarPlay and the watch now show whether audio is actually
  playing**, rather than whether it was asked to. The app sets its own playing flag
  the instant you tap play — which is right for the button under your thumb, since
  it must not flicker back while a stream fills its buffer — but that intention was
  also what got published to the system. A stream that took a few seconds to start
  left CarPlay showing a play button over a stopped clock, and one that never
  started left it that way for good. What is published now follows the player's own
  answer.

- **Background checks could stop for good, and opening the app did not restart
  them.** Each check queues the next one, so the chain runs itself — but the only
  other places it was ever started were a cold launch and leaving the app. Reboot
  the phone, take an update, or switch Background App Refresh off and on again,
  and iOS is left holding nothing; returning to a still-running app went through
  neither path, so it stayed that way indefinitely and no amount of opening the
  app or toggling the switch put it back. Coming to the foreground now re-queues
  a check when there isn't one — and only when there isn't one, since asking again
  every time would push the next check half an hour further out on each visit.

- **Leaving the app reset the half-hour countdown every time, which starved the
  check on a phone opened more often than that.** The same fix above was applied
  to the foreground side but not to backgrounding, which kept submitting
  unconditionally — so a phone opened and closed every ten minutes never went
  half an hour without a fresh countdown starting over, and the check it was
  counting down to never arrived. Leaving now re-queues a check only when
  nothing is already queued, the same rule the foreground side already followed.

### Performance

- **Refreshing uses far less data.** Every feed is asked whether anything has
  changed, and most answer in a few hundred bytes when nothing has. A handful
  ignore the question and send the whole feed back regardless — measured on one
  library, seven feeds of ninety-nine, 5.4MB a sweep downloaded and thrown away
  unread, which was more than everything that had genuinely changed. Those few
  are now asked once an hour instead of every fifteen minutes, and go back to
  the full rate as soon as they return anything new. Pulling to refresh still
  asks everything, every time.

- Building a playlist is no longer painful. The matching-episode count read every
  episode in the library and compared it against every selected show, from a
  computed property — so it re-ran on every keystroke, tick and scroll, and typing
  the playlist's name triggered a full scan per character. Measured at 17 seconds
  of work in one short editing session; now well under a tenth of one.

- **The first playlist opened after the app has been closed a while now slides in
  like the rest.** It arrived with no animation at all, and only ever the first
  one. Working out what a playlist holds happened on the main thread, in the same
  moment as the page being pushed, and the first time it runs is the only time it
  has to read from disk — so the transition had nothing left to draw with and the
  page simply appeared. It now happens elsewhere, and only the episodes actually
  listed are built rather than every one considered: measured at 310ms of work on
  a cold start, of which the screen now waits for 5.

- Opening a podcast rebuilds its episode list once rather than four times. The
  list was rebuilt on every library-wide change, which includes each of the dozens
  of iCloud change notifications that arrive in a burst — measured at four
  rebuilds in four seconds on one visit, landing on the navigation animation and
  the first scroll. Changes you make yourself still take effect at once; the rest
  are coalesced.
- Season tabs are no longer re-derived on every keystroke in a podcast's search
  field. Working them out reads a season number off every episode the show has
  published, and seasons cannot change because of anything typed.


Measured on an iPhone 14 with 107 shows and ~22,000 episodes. Worst single
frame during ordinary use went from **13.1 seconds to 83ms**, and launch to
first frame from 1.5s to **0.3s**.

- Feeds are parsed off the main thread. A build setting meant every feed was
  being hashed and parsed on the main actor; one 4.4MB feed alone blocked it for
  277ms, and a hundred of them made refreshing feel like a hang.
- Refreshing only writes episode fields that actually changed. A 2,600-episode
  archive was rewriting all of it whenever a publisher added one item — 9.6s of
  work, now 143ms.
- Unplayed badge counts are gathered in one query instead of one per show, off
  the main thread. They cost 11ms each before, against a 17ms frame budget.
- Duplicate detection runs on a background context and only touches rows that
  actually collide, instead of reading every episode on the main actor.
- Episode artwork no longer grows on disk without limit. It was cached the same
  way covers are and never removed, which is fine for a cover per show and not for
  an image per episode; the cache is now held to 200MB, discarding whatever was
  read longest ago.
- Artwork cache holds a whole library rather than 64 covers, and full-size player
  art no longer evicts thumbnails. Row thumbnails decode at the size they are
  drawn, a quarter of the memory.
- Covers are warmed at launch, six at a time, pinned shows first.
- An accidental pull-to-refresh at the top of a list no longer re-requests every
  feed. Five of them fired unnoticed in a single scrolling session.

### Changed

- **A new look throughout the app** — warm off-white backgrounds, translucent
  cards, pill buttons, and one accent blue. In Now Playing, the swipeable
  Chapters and Notes pages are gone — chapters now live inside a single Notes
  sheet, reached from the bottom row, and Up Next lives beneath the transport
  in the same scroll rather than behind the old Queue button that opened it as
  a separate screen.

- **Episode lists are cards.** Every episode sits on a card of its own rather
  than in a ruled list, with the title first and the date and length under it. A
  played episode dims its own text instead of the whole row, so a run of them
  stays readable rather than turning into one grey block. One in progress shows a
  short bar and the time left, and one downloading shows a ring that fills as the
  file arrives. Tapping a card opens it for the summary and the actions — Play,
  Up Next, Add and ··· as buttons with words on them — and opening one closes the
  last, so there is only ever one open and never one open before you have asked.
  Remove from Added is in that ··· rather than only in the press-and-hold menu.
  In Latest and in playlists each card leads with the show's name, in a colour
  taken from that show's own cover. An episode's own page carries the same row
  of buttons, so the two read as one thing rather than two.

- **Backgrounds are a flat colour**, in both light and dark. The restyle put a
  faint wash behind every screen, and a dark screen wearing a coloured gradient
  is not what anybody wants to look at in the evening. Plain Backgrounds, in
  Appearance, is simply on by default now — turn it off and the wash comes back,
  per screen tint and all. Anyone who had already chosen it is unaffected;
  everyone else moves across on this update.

- **The dock is one bar.** A tab bar with a separate mini player floating above
  it is now a single glass capsule: what is playing on top, and the five
  destinations beneath it as words rather than icons — Home, Playlists, Latest,
  Up Next, Search. Search is a tab like the other four instead of a pill off to
  one side, and Discover's search field has moved to the top of its own screen.
  With something playing, scrolling down folds the bar to the page you are on
  with the mini player beside it — and the page's name is still a button, so
  tapping it brings the other four back without scrolling anywhere. With nothing
  playing there is nothing to make room for, so the bar stays whole. Keep Bars
  Pinned, in Appearance, still stops it folding at all.

- **Now Playing is a light screen**, on the same background as everything else
  — a top bar with nothing written between its two buttons, the show's name in
  blue above the episode title rather than centred and grey, and a solid play
  button instead of an outline. The cover no longer shifts everything below it
  when you pause. Background, in Appearance, still offers Artwork, which tints
  the player with a blurred version of the cover and stays dark so white
  lettering can be read across it — but Theme is the default now, so anyone
  who had chosen Artwork will arrive on Theme after this update and can
  switch back in one tap.

- **A podcast's page** gives the show's name up to three lines, and puts the
  publisher and the size of the feed on one line under it. Sorting is named —
  Newest, Oldest, A–Z — rather than a pair of arrows you have to open to read,
  the two lists count what is yours, and episode search is behind the magnifier
  in the top bar rather than a field you pull down to find.

- A brief launch screen covers the app until the first screenful of covers is
  ready, so the library is never seen half-drawn.
- The empty library now leads with **Find Podcasts**, which opens Discover,
  rather than with adding a feed by URL. Pasting a URL is still available from
  Discover's own toolbar.

- Feeds are now parsed off the main thread, so refreshing no longer freezes the
  app. Scheduled background refreshes also run at a lower priority, which keeps
  them on the efficiency cores.

- Folder names in the artwork-only layout, under **Appearance › Folder Names**.
  A folder there is a collage of four covers with nothing to say which folder it
  is — a podcast's own artwork names it, a folder's doesn't. The name only, no
  count beneath it.

- Up Next follows what you were looking at. Playing from **Downloaded & Added**
  lines up the next five from that shelf, since it's a shortlist you chose.
  Playing from **All Episodes** queues nothing — an archive is for finding one
  episode, not for starting nine hundred.
- Starting a different podcast clears the queue the app lined up for the last
  one, but never touches episodes you queued yourself with Play Next or Play
  Last. Moving through the queue doesn't clear anything, however many shows it
  spans.
- The queue button in the player lights up instead of carrying a number badge,
  the way AirPlay shows it is routing somewhere.
- Refreshing every feed saves once instead of once per podcast, which stops a
  refresh flooding the app with iCloud change notifications and re-drawing the
  home screen for each one.

- Restoring on a new device is minutes faster. iCloud no longer carries every
  episode — twenty thousand records that the feeds themselves can supply in about
  two minutes — only your subscriptions and what you've listened to. Positions,
  played episodes, what's on your shelf and your queue all come back exactly as
  they were; the episodes around them are fetched fresh.
- A restore says what it is fetching, and a quiet banner reports episodes being
  fetched from the feeds afterwards.
- A restore from iCloud says so. Setting the app up on a new phone brings the
  library back over several minutes, and until it arrived the screen said the
  library was empty and offered to help you build one — which was both wrong and
  the worst possible advice, since following shows mid-restore duplicates
  everything still on its way. It now shows what has arrived so far, and says
  plainly when iCloud had nothing to restore.

- The mini player's episode title has more room before the transport controls,
  so a longer title shows a few more characters before it truncates.

### Fixed

- Playback speed reads 1.1× rather than 1.10×.

- The two loading spinners on Discover are no longer read out to VoiceOver as
  controls of their own — they were elements too small to touch, telling you
  something you could not act on. The heading beside them already says what is
  happening, and the list says when it has arrived.

- Podcast covers in the library are described to VoiceOver, and say how many
  episodes are waiting. Artwork elsewhere no longer announces itself as an image
  with no description, and progress bars are no longer offered as controls far
  too small to hit.

- **Unfollowing a show was slow.** Its episodes were found by matching ids with a
  prefix, which SQLite cannot answer from an index, so it read the whole library
  to find one show's rows — and then built an object for every one of them on the
  way to deleting it. Each was also taken out of the play queue individually,
  rewriting the order of everything still queued each time. Measured on a show of
  1,537 episodes: 255ms, now 41ms. The page also leaves before the show does,
  rather than rebuilding around the hole.

- **Opening the player as an episode started stuttered, and the audio arrived
  first.** Activating the session, building the player and issuing the first seek
  all landed in the same frame as the change that opens the screen, so the
  transition and the audio setup fought over it.

- Adding a show from Discover said "In library" while the sheet asking how to
  treat it was still open — the answer arriving before the question was put.

- The player's actions menu took a moment to offer "Go to Podcast". The lookup is
  one indexed row; it was the async hop it was made in, waiting behind artwork
  decoding and a scrubber ticking four times a second.

- **New episode alerts never arrived.** Two faults, either of which was enough.
  The app registered no notification delegate, so iOS dropped anything that
  arrived while it was open — silently. And the shared services are configured by
  the first screen, which a background wake never builds, so the rule deciding
  whether to post an alert always read its fallback there — which says do not.
  Alerts are posted from a background sweep and nowhere else. Auto-download and
  follow-on-publish were losing the same argument in the same place.

- **A wide banner is never shown in place of a cover.** Some feeds hang the same
  promo image off every episode, and it is not the cover in another shape but a
  different picture. The show's cover now stands in for it everywhere — rows, the
  mini player, the episode page, the player, and the lock screen, which had been
  handing the banner to the system to sit letterboxed in a square slot.

- **Scrubbing jumped back before it jumped forward.** Lifting a finger asked for
  the seek in the same breath as releasing the bar, but a seek takes a moment, and
  the bar was written back to where playback still was until it landed. The
  progress bar is also a finger's width to catch now rather than a track's.

- Selecting a chapter lit the one above it for a moment first, and bolding the
  current chapter made its title wrap onto a second line, moving every row below.

- **Feeds were refreshed every time the app was opened, whatever the setting
  said.** Two separate paths did it. One swept every feed on returning to the
  foreground without ever consulting the switch. The other exists to fetch
  episodes after an iCloud restore, and asked only whether this run of the app had
  swept yet — which is never, on a fresh start — so any iCloud activity at launch
  set a hundred feeds fetching. It now also checks that the library actually looks
  restored: shows present, episodes missing.

- **Marking an episode played did nothing else it was supposed to.** Auto-delete,
  clearing the shelf and retention were all skipped whenever the command came from
  the interface rather than from an episode finishing on its own.

- Finishing an episode with nothing queued left it sitting in the player as though
  it were still playing. The player clears itself now, and closes if it was open.

- The lock screen's skip buttons show the interval you chose. They always skipped
  by the right amount; only the number on the glyph was stale.

- Up Next and the player's queue showed different lists. The queue lived in memory
  while the fact that an episode was queued lived on disk, so after quitting the
  app one screen rebuilt a list and the other came back empty. There is one queue
  now, and it keeps its order across launches.

- The progress bar in the player no longer moves for a thumb passing over it.

- Swipe actions are the same shape everywhere, and no longer re-lay themselves out
  on every frame of the drag.

- The name field in the folder and playlist editors can be tapped anywhere in its
  row. It used to answer only touches that landed on the text, so the emptier it
  was, the smaller the target.

- **The app could crash on launch and stay crashed.** If two podcasts in the
  library shared a feed URL — which is what an iCloud duplicate is — the unplayed
  count was built in a way that treats a repeated key as a programming error and
  stops the app. It ran during launch, on a background thread, so the app died
  before drawing anything, and reinstalling did not help because the duplicates
  came back down with the data. Duplicates are now counted once, which lets the
  repair that already existed actually run.

- Reordering Up Next no longer crashes. The screen shows the queue plus anything
  still marked queued that had fallen out of it, so dragging a row past the live
  queue's length read off the end of the list.
- Up Next rows have a grab handle, so reordering no longer needs a Reorder button
  or a long press that opened a menu instead.
- Up Next no longer offers to delete downloads or take episodes off your shelf.
  A queue decides what plays next; it has no business removing things from your
  library, least of all with a button beside the reorder handle.
- Folder rows in the playlist editor show whether their podcasts are in the
  playlist. Tapping one always worked — it just never said so.

- Swipe down on the artwork in the player to put it away. Sideways still moves
  between chapters, artwork and show notes; only a decisively downward swipe
  minimises.
- Scrolling a list of downloaded episodes works every time. Swipe-to-delete was
  engaging while a flick was still starting, and with one on every row roughly
  four flicks in five did nothing at all. A deliberate sideways swipe now needs a
  little more travel before the row moves.
- Restoring a library no longer queues episodes you have already heard. An
  episode counts as new when the show has published it since the last check, not
  merely when the app hasn't got a copy — which after a restore is most of the
  archive. One refresh put 64 episodes of a single show onto the shelf.
- Empty screens read properly under VoiceOver. Their illustration was announced
  by its symbol name — "square dot stack dot 3d dot up dot slash" — and the body
  text underneath it failed contrast against the background.
- Finishing a download no longer stutters the podcast page. Completing a transfer
  made the page rebuild and re-sort every episode the show has ever published;
  the list it actually needs now comes from the database.
- Downloading no longer makes the whole list sluggish. Every episode row on
  screen was being redrawn five times a second for one download's progress
  instead of just the row downloading.
- Launch is faster on a settled library. A duplicate sweep ran on every launch
  and read the entire store — 1.3 seconds to find nothing — and now runs only
  when something has actually arrived.
- Moving between Home, Playlists, Up Next, Downloads and Search is quick again.
  The episode store had no indexes on the columns the app filters by, so every
  one of those screens answered its question by reading all twenty-odd thousand
  episodes end to end — and iCloud asks them to re-answer it dozens of times a
  session. Worst frozen frame during heavy use went from 3.4 seconds to a third
  of one.
- Playlists counts its episodes in the database and off the main thread, rather
  than loading every episode of every podcast it draws from to count them.
- Descriptions and titles already saved with `&aring;` and `&oslash;` in them are
  repaired in place on next launch, not just newly fetched ones. Fixing the
  decoder only helped text arriving afterwards, and refreshing never revisits an
  older episode — so 676 rows on a 107-show library stayed wrong. The corrected
  text syncs, so other devices get it too.
- Folders holding two or three podcasts no longer show empty coloured squares.
  The cover was always a 2×2 grid with unused cells left blank; it now arranges
  itself around however many shows are in the folder.
- Accented and Nordic characters now render as letters. Feeds that write `å` and
  `ø` as `&aring;` and `&oslash;` — which is most feeds outside English — were
  showing those codes as text, so a Norwegian description arrived as
  "f&aring;r du alle". Accents, currency, dashes and quotation marks in any
  language are handled the same way now, and a feed that isn't UTF-8 keeps its
  description instead of losing it.
- Picking a genre on Discover no longer rearranges the genre grid under your
  finger. The chip grew as it was selected, which pushed the chip after it up
  onto the row above.
- Playlist icons stay where they are when picked, instead of jumping to the
  front of the grid and shuffling everything they had been sitting after.
- Filters and Order & Length now sit above the podcast list when building a
  playlist, rather than below a list as long as your library.
- Scrolling an episode list works wherever your finger lands. Starting a swipe on
  an episode itself used to be claimed by the row's swipe-to-delete, which then
  ignored the movement for being vertical — so the list sat still while touches
  appeared to go nowhere. Rows now react only to sideways movement and leave
  scrolling alone. Most noticeable while downloads were running, which made the
  row win the touch more often.
- Opening a podcast no longer freezes for up to a second and a half on shows with
  a long archive. The page was building and sorting the whole episode list twice
  before drawing.
- The **more** link on a podcast description now sits at the end of the last line
  rather than dropping onto a line of its own.
- A background refresh cut short by the system no longer reports itself as having
  finished successfully, and no longer runs auto-delete against a library it only
  managed to half update.

- A resting list row sits as far off the page as a card does anywhere else in
  the app. Its shadow used to be a button's shallow lift, mistaken for one
  because a 40-point round control and an episode row share the same corner
  radius.

- Dark card content no longer sits on a pale grey page when Appearance is set to
  Dark while the phone itself is in Light. Plain Backgrounds is on by default,
  so this was the ordinary case rather than an unusual one.

## [1.0.0] — 2026-08-07

First release.

### Library

- Subscribe to any podcast by search or feed URL, with artwork-only, grid and
  list layouts, and a Home screen you can reorder section by section.
- Folders and pinning for shows you come back to.
- Per-podcast overrides for every playback and download setting, falling back to
  a single set of global defaults; a setup sheet offers them the moment you
  subscribe.
- Playlists built from rules — chosen shows, unplayed only, downloads only,
  capped at whatever length you like.
- OPML import and export, so a library moves in and out whole.

### Playback

- Full-screen player with chapters, artwork and show notes side by side.
- Chapter list with per-chapter countdown, tap to jump, and the chapter in play
  filling its own row as it progresses. Reads both Podcasting 2.0
  `<podcast:chapters>` documents and chapters embedded in the audio file's ID3
  tag, which is how most shows that have them actually ship them.
- Bookmarks: save a timestamp mid-episode and jump back to it later.
- Adjustable speed, per-episode or per-podcast, plus a sleep timer.
- Up Next queue with drag-to-reorder, and a mini player that can stay pinned.
- AirPlay, lock screen and Control Centre integration.

### Staying current

- Feeds refresh on launch, in the background on a schedule, and on pull —
  conditional requests mean an unchanged feed costs a few hundred bytes instead
  of a full download, so a hundred shows refresh in seconds.
- Downloads run on a background session and survive the app being suspended,
  with Wi-Fi-only and auto-delete-when-played options.

### Sync

- iCloud sync across devices via CloudKit: subscriptions, playback positions,
  playlists, folders and bookmarks.

### Appearance

- Light, dark or system, with the player background either tinted from the cover
  art or following the app theme.
