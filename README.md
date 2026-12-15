# XPostGrid

**English** | [简体中文](README.zh-CN.md)

An X (Twitter) reader for macOS that lays your timeline out as a multi-column masonry grid of cards, so you see far more posts at once.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/timeline-dark.jpg">
  <img src="docs/screenshots/timeline-light.jpg" alt="XPostGrid showing an X timeline as a four-column grid of cards">
</picture>

<sub>Names, handles, avatars, links and images in this screenshot are blurred.</sub>

XPostGrid does not use the X API. It opens the X website inside the app, where you sign in with your own account, reads the posts on your timeline and draws them again as cards. Likes, reposts, replies and menus are still carried out by the X website itself.

> XPostGrid is an unofficial client built by an individual and is not affiliated with X Corp. When X changes its website, some features may need updating to match.
>
> The interface is shown in Chinese or English to match your system language, and posts are translated into your system language. Text that comes from X itself (topics, times, counts) follows the display language of your X account.

## Features

**Card timeline**
- A masonry grid whose column count follows the window width: one column in a narrow window, up to six in a wide one, centred once the window is wider than that.
- Consecutive posts in a thread are shown together in one card.
- Images, videos, GIFs, link previews and quoted posts appear right in the card.
- More posts load automatically as you scroll down, starting about three screens before the end, and keep up with fast scrolling: they are read from X's page as fast as X sends them, in X's order, without skipping any X has fetched. Images load only when their card comes on screen and are kept in a memory cache of limited size; cards scrolled far away let go of their views and pictures.
- Smooth scrolling through long timelines: the cards scroll in an AppKit collection view, and each card is laid out and drawn once rather than on every frame.
- The app keeps the posts you have scrolled past (up to 3,000), while the hidden X page keeps only about 100. A button on a post far up the timeline still works: the app brings the post back on the X page first.
- While the first posts load, a spinner like X's turns at the top of the feed; then the cards fade in.

**Native interface (macOS 26 Liquid Glass)**
- The toolbar, the topic buttons and the video controls use Liquid Glass. Each card's surface (a soft fill, a rim brighter where the light comes from, and a shadow) is drawn once per appearance and stretched to every card, so it costs nothing while scrolling. The card under the pointer turns into live Liquid Glass.
- Reply opens X's own reply composer (pictures, GIFs, polls, emoji, scheduling, drafts) in a Liquid Glass sheet over the cards, which stay as they are. The sheet is as tall as the composer and grows as you write; the reply being written is set apart from the post replied to, and Drafts and Reply sit at the end of X's tool bar. The sheet closes by itself once X has made the reply.
- The composer runs in an X page of its own that stays started: resting on an empty composer, it is taken to the post's reply through X's own history, in about a second, and while the pointer is on a card's Reply button it gets that reply ready, so the click shows it at once. When the sheet closes, what was written is cleared. If X stays on its start screen, the page is loaded again, and then offers to try again; a page that fails to load says so in its sheet with Try Again, and while out of sight it leaves other sheets alone.
- A post sheet shows a spinner while X loads, then fades in once the post is ready, without X's white page, logo and half-built screens. Posts open in an X page of their own that stays started, like the reply page: a post is reached through X's own history in about a second and a half instead of the five of starting X, and shown once the pictures in sight have come. If X answers with "Something went wrong", the post is loaded again. Back goes through what was opened in the sheet, then closes it.
- Post and reply sheets fit the window: as wide as X's column (narrower in a narrow window) and, for a post, as tall as its conversation, up to the window's height.
- The topic bar at the top mirrors X's "For you" / "Following" tabs and topics, and scrolls sideways when they do not all fit.
- The toolbar hides while you scroll down and comes back when you scroll up. The sidebar stays while it is shown, and the cards start beside it rather than under it.
- Light, dark and follow-the-system appearances.

**Video**
- Click a video in a card to play it and click again to pause, with a slim control bar along the bottom.
- The button in the top-right corner plays it full screen; when you leave full screen it keeps playing in the card.

**Translation**
- Posts in other languages are translated into your system language (the first language under System Settings → General → Language & Region), with Apple's on-device translation first and Google Translate when Apple's cannot be used. Posts already in that language are left as they are.
- Simplified and Traditional Chinese are told apart: a Traditional Chinese system gets Traditional Chinese translations.
- The note under a translated post switches between the translation and the original.
- People's bios on the people cards are translated too. X does not say which language a bio is in, so the system's language recognition tells it, and a bio it cannot tell is left as it is. A small "译" (Translated) mark beside the handle shows a bio is translated; clicking it switches to the original and back.

**Sidebar and navigation**
- The sidebar mirrors X's own left navigation as X shows it to your account (home, explore, notifications, chat, history, creator studio and so on), with its unread counts, and follows X when X changes it. Who to follow is always there, after notifications, even when X leaves it out of its navigation, and opens the people to follow as cards. The items from X's "More" menu are listed below.
- The sidebar and the Post button move within X's page, as X's own links do, instead of loading a new page. This is quicker, and avoids X stopping on its start screen when the app's web view loads it at another address.
- A profile (your own or anyone's) is shown as cards too: a profile card as wide as the columns, with a strip of banner and under it, side by side, the picture, name, handle and bio, the details (work, place, website, joined) with the following and follower counts, and X's Edit profile or Follow button; under it the profile's posts in columns like Home. Posts, Replies, Reposts and Articles are in the topic bar. The card's buttons, counts and pictures are X's own, so following asks X and the counts open the lists of people as cards.
- Your own profile has a Relations tab after X's tabs: who follows you, whom you follow, mutuals, verified followers, followers you don't follow back and people who don't follow you back, with new followers and unfollows of the last days. Beside the list an overview shows how the people split (a bar of follow-only-you, mutual and only-you-follow), how much of X's counts is recorded, follow-back and verified ratios, and how many followers the people have, in bands; each part of it picks the people the list shows. The list keeps its category chips, search and sort at the top, and its cards open the profile (right-click to copy the handle or link). The app records them on this Mac (a SQLite database in ~/Library/Application Support/XPostGrid) as X's lists of your followers, verified followers and following pass through its page while you scroll them; nothing extra is fetched from X, and only your own account is kept. The tab shows how much of X's counts the record covers, opens the lists to fill it in, and can clear it.
- The creator studio is X's own page, as X lays it out, with its tools also in the topic bar. A tool opened from it (analytics, inspiration and so on) has a Back button (⌘[) that returns to the studio in one step, however many of the tool's tabs were visited.
- X's analytics have their tabs (overview, audience, content, video, live, spaces) in the topic bar and take the window's width. With the app in Chinese their labels, metrics, chart names and countries are in Chinese (only X's own labels: your posts listed in them are left as written). The overview's figures fit on one row, and the audience tab is on one page: ages, gender and countries on the first row, the active times across two columns under them, devices and follow status beside these; in a narrow window X's own compact layout stays.
- Posts that are X articles show their cover, title and opening lines in the native cards; the covers come from X's API, as X's hidden page only loads them once seen.
- Cards keep X's order (newest first on a profile or in the notifications): X's list only keeps part of itself on its page and reuses its elements as it scrolls, so the posts are read in the list's order and a new card goes in its place, not at the end. A reply stays in one card with the post it answers, even when X draws the line between them after the post was first read, so the Replies tab reads newest reply first.
- Cards already seen do not move as you scroll. A card has its full height when it first shows: its photos, video, quoted post's picture and link preview picture are taken, with their shapes, from X's API answers, which come before X's page shows them, and what was read of a post is kept when X renders it again without its pictures. A card read late that belongs among cards already seen comes after the last of them; only cards not seen yet are placed again.
- New notifications pop up as cards in the window's bottom right corner: the kind's icon (a like, repost, follow, reply or mention), who it is from with their pictures, what happened, the post it is about and when. They come one at a time, oldest first, and a card stays until you open or close it, so none goes by unseen. Later news about the same post ("A and 2 others liked…") takes the place of the card shown or waiting for it rather than queuing another; up to 30 wait, with "N more" and Close All on the card and the waiting cards stacked behind. A card opens the post in the detail window, in the page kept for posts, where it can be liked, replied to and so on as on X; a profile opens there too, and a grouped notification ("A and 7 others followed you") opens X's notifications. A reply or mention has a Reply button that opens X's composer for it. A click in a card's first moment is not taken as opening it (it was meant for the Close of the card before). They stop while X's notifications are on screen, and none is shown twice.
- Notifications ("All" and "Mentions") are shown as cards of one size as well, lined up in rows and columns, newest first: a notification X adds or brings up goes to its place by its time. The cards are compact: a reply shows its "Replying to" line and one line of its text, so its actions always show; anything longer fades out at the bottom of the card.
- Your articles (drafts and published, in two tabs) are shown as cards too: status and time, title and opening lines, with X's own menu (edit in focus mode, preview, delete) on each. A draft's card opens X's editor for it (laid out as below, with back to the list); a published article's card opens it in a detail window, as X's read-only preview. X asks before deleting, over the cards, and cancelling leaves nothing open; a deleted article's card fades away once X has taken it off its list.
- The first card starts a new article: it shows a spinner and "Creating…" at once and takes no second click while X makes the draft, so a double click does not leave an empty draft behind. X's editor then takes the room beside the sidebar, without X's own navigation and list of articles (the sidebar and the cards stand for them): the text is centred as X keeps it, the formatting buttons centred over it, and a narrow window gets X's one-column editor. Back (⌘[) in the toolbar returns to the articles in one step, past X's editor and focus mode. Publishing goes through X's own dialog (audience, replies, caption, post preview); once published, the window returns to the list of articles, ready for the next one, and the article as published opens over it in a detail window, where it can be read, liked and shared.
- X's buttons for adding pictures and videos (an article's cover and body, a post, a reply) open the system's file picker.
- Notification and people cards fit the window: more columns as it widens, one on a narrow window, and a card stops growing (520 points for notifications, 460 for articles, 420 for people) and sits in the middle of a wider column rather than stretching. These pages scroll with one scrollbar, the cards': X's page under them loads more without showing its own.
- Notification, people and article cards look like the native cards on Home: the same surface, rim and shadows over the same backdrop, and the card under the pointer turns to glass.
- Who to follow, and any account's followers and following, are shown as compact people cards of one size, lined up in rows and columns (about five columns on a full screen, fewer as the window narrows, down to one): picture, name, check mark, handle, a "Follows you" tag and up to two lines of bio, with X's own Follow (or Subscribe) button. The button is passed on to X's, so X asks before unfollowing, and its question shows over the cards. You can follow straight from the card: the button dims at once while X answers, and the card shows "Following" as soon as X changes its own button. In a long list, where X has let go of a person's row, the app brings the row back on X's page first. Clicking elsewhere on a card opens the profile within X's page.
- Someone else's profile opened from another page (a people card, a name in a post) has a back button at the left of the toolbar (⌘[), which returns to the page it was opened from. Your own profile and the sidebar's pages have none.
- Notification and people cards are queued and appear one after another, each fading in, rather than a whole batch at once.

**Stream**
- "Stream" in the sidebar deals the home timeline onto a desk card by card, with two 3D queues along the bottom: timeline posts on the left (in at the left, out at the right, each flying onto the desk) and notifications on the right. Click a queued card to place it at once, or drop it from the queue.
- The timeline queue's name is a menu that switches X's home tab (For you, Following, pinned lists). Posts already queued stay; the new tab's posts join behind them.
- A post in another language waits in the queue for its translation, so it reaches the desk translated and keeps its height there; one whose translation has not come in 10 seconds goes as it is.
- When a card's height changes (a picture coming late, the original shown), every card stays in its column and only the cards below it move, so the columns don't flicker while scrolling.
- Each card's corner says how its author stands with you: ad, mutual, following, follows you, or new, as X's own data says. Clicking a card opens the post in the detail window; the card under the pointer turns to Liquid Glass.
- The notification queue: replies, mentions and follows open at a click (a follow opens that profile); others close at a click and open at a double click. A notification you have replied to leaves the queue. The pop-up notification cards are not shown while Stream is open.
- The toolbar shows two groups of stats: how many posts you have seen, from how many authors, and of what kind (text, photos, videos, links, quotes); and how many posts you liked and replied to. They add up across launches.
- The desk, queues, stats and where you were reading are kept in ~/Library/Application Support/XPostGrid/workbench.json, and Stream opens where you left off.

**Back to the X website at any time**
- One click switches between the cards and X's own page. Messages, history and the other pages without cards use the X website directly.
- Cards can also be drawn by the web page instead (web card mode), as an alternative to the native cards.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘R | Refresh |
| ⌘L | Switch between the cards and X's own page |
| ⌘\ | Show or hide the sidebar |

## Build and run

Requires macOS 26 and the Xcode Command Line Tools (for `swiftc`).

```sh
./build.sh
open build/XPostGrid.app
```

`build.sh` compiles every Swift file under `Sources/XPostGrid/` with `swiftc` directly, produces `build/XPostGrid.app` and signs it ad hoc for local use. No Xcode project is needed.

On first launch, click "登录 X" (Sign in to X) in the toolbar and sign in with your own account.

## Project layout

```
Sources/XPostGrid/
  App/                    App entry point, menus, shortcuts and app state
    XPostGridApp.swift
    ReaderModel.swift     App state and messaging with the X page
    AppTypes.swift        Sidebar items and destinations, themes, topics
  Views/                  Window, sidebar, topic bar and post sheet
  Feed/                   Native cards: collection view and masonry layout, card content, images, video
  Relations/              Followers and following record (SQLite) and the Relations tab
  Web/
    PageScripts.swift     Scripts and helpers injected into the X page
  Notify/                 Pop-up cards for new notifications, and reading them from X's notifications page
  Workbench/              Stream: the queues, the desk's masonry, its cards, stats and saving
  Translation/            Apple on-device translation and Google Translate
  Debug/                  Debug-only page inspection (./build.sh --debug-probe)
Resources/
  Info.plist              App bundle information
  Page/
    timeline.js           Script injected into X's page: reads posts, groups cards, loads more
    timeline.css          Styles for the web cards
    embedded-content.css  Styles for embedded pages
build.sh                  Build script
```

## How it works

1. The app opens `x.com` in a WebView and keeps you signed in.
2. The injected `timeline.js` reads the posts on X's timeline (author, text, images, video, links, quoted posts and counts) and hands them to the app as card data.
   It sends only the cards that are new or have changed, numbered so the app can ask for everything again if one is missed. The app keeps the posts in its own archive.
3. The app draws each card with SwiftUI inside an AppKit collection view, placed by its own masonry layout. Each card's height is measured once for its content and the column width. Changes to cards already on screen wait until scrolling stops. Near the end of the cards the app tells the page to scroll further, so X loads the next page.
4. Liking, opening a menu and other actions on a card are passed on to the matching button on the hidden X page, so they behave exactly as they do on the X website. A reply is written in X's own composer, in a page kept for it (see above).
5. The page also reads X's left navigation and sends it to the app for the sidebar. A sidebar item clicks the matching link on X's page; a page X has no link for is reached through X's router.
6. When X's unread notification count goes up (X checks about every 30 seconds), the app loads X's notifications page in a second web view that is never shown, reads the newest notifications and lets the page go. X marks everything read when that page opens; in this web view that request is blocked, so the unread count stays as it was.

## License

[Apache License 2.0](LICENSE)
