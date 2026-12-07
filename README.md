# Eavesdrop

Eavesdrop is a podcast player for iPhone and iPad, built around the idea that your library is something you curate, not something that piles up. It is written in SwiftUI and SwiftData for iOS 26.

Nothing is hidden behind a paywall or a subscription, and there is no advertising. There are no accounts, no analytics and no tracking, and no third-party code: the project has no package dependencies. Your subscriptions and playback positions live in your own iCloud account.

This repository is the app's source code, published so you can see how it works. It doesn't build as an app from a clone, because the bundle identifiers, the iCloud container and the signing team are placeholders, and the engine behind Trim Silence is not published (a small stand-in keeps the rest compiling). All rights reserved.

## What it can do

### Yours, and everything else

Every show has two lists. **Yours** holds the episodes you have chosen, downloaded or added, so following a show with nine hundred back episodes doesn't read as nine hundred things to listen to. **All Episodes** is the full feed, with a season picker, and can leave out what you have already played.

### Settings that follow the show

Every playback and download setting can be set once for the whole library and then overridden for a single show: auto download, auto delete, how many episodes to keep, skip intro and outro, speed, and more. A show follows the library default until you touch it, and a small dot marks the ones that don't. From any one setting you can see every show's value side by side and change it in place.

### New episodes without waiting

Shows you follow appear in **Latest**, grouped by day. The app is nudged to look for new episodes shortly after shows publish, so an episode is usually there within the half hour. Auto download fetches them for the shows you choose and keeps only as many as you say.

### Home, laid out your way

Pin the shows you come back to, sort them into folders (Smart Folders files new shows by category), and choose between a list, a grid and artwork alone. Unplayed counts sit on the covers, and Continue Listening puts you back where you stopped.

### A player with the details

Chapters, show notes and artwork swipe side to side. There is a sleep timer, speed from half to triple, skip intervals you set yourself, voice enhancement and voice levelling for hard-to-hear speakers, AirPlay, and a queue you can reorder. CarPlay shows what you have chosen to keep.

### Shorter episodes, same words

Trim Silence shortens the pauses between sentences, so an episode takes less time to hear. Speech is never touched, and chapters, bookmarks and the transcript stay where they were, because the pauses are shortened in the episode before it plays rather than by speeding it up. It works on downloaded episodes, can be switched on for the whole library or for a single show, and Listening Stats keeps a running total of the time it has saved you.

### Playlists from rules

Pick the shows, then filter: unplayed only, downloads only, started but not finished, capped at a length that suits you.

### Finding and bringing shows over

Search Apple's directory, browse the charts by region, or paste a feed address. Catch Up offers a few seasons you meant to start. OPML import and export carry your whole library across, folders included.

## Privacy

You can check all of this in the source.

- **Network:** the app talks to the feeds you follow and to the hosts those feeds point at for audio and artwork. Searching and the charts go to Apple's public directory. Sync and new-episode nudges go through iCloud. Nothing else.
- **No tracking:** there is no analytics code and no advertising identifier, and the app never sends what you listen to anywhere except your own iCloud account.
- **Your data:** subscriptions, playback positions, folders, playlists and settings sync through your private iCloud database, which the developer cannot read.
