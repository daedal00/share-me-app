# Olmi

**Find anything you save.** Nails, homes, restaurants, recipes, clothes: whatever you're into. Tap **Share → Olmi** on a post or a page to save it, or share a picture or a screenshot. Olmi sorts it by what it is, and turns text into something you can use: a recipe's ingredients and steps, a place on a map, a trip's stops.

Often only the link comes across, above all from Instagram. The save is still made at once, and the app asks for the text.

iOS 17+, SwiftUI, no account. Reading happens on the phone; an optional Go server handles the few posts the phone can't work out, and only uses AI when nothing cheaper answers.

The code still uses the project's first name, ShareMe. The name people see is set once, in `Config/Shared.xcconfig`.

## Repository layout

| Path | What it is |
|---|---|
| `ShareMe/` | The iOS app: library, detail screens, settings, SwiftData model, inbox processing |
| `ShareExtension/` | The share sheet extension: saves the raw share instantly, then enriches it |
| `ShareMeWidgets/` | The lock screen button that opens search. It reads nothing of the library |
| `ShareMeKit/` | Swift package used by both: link metadata (Open Graph, oEmbed, JSON-LD), classifier, recipe/place/product/trip parsers, App Group inbox. Foundation-only, tested on Linux |
| `ShareMeTests/` | Tests that need SwiftData: importing, saving when the phone is full, reading offline, opening older libraries |
| `ShareMeUITests/` | UI tests that walk the main flows and capture screenshots |
| `server/` | Optional Go backend for Deep Read: shared cache, then the page's own structured data, then Claude |
| `Config/ShareMe.storekit` | Local subscription products, so purchases can be tested without App Store Connect |
| `project.yml` | XcodeGen spec; `ShareMe.xcodeproj` is generated from it and committed |

## Run the app

1. Open `ShareMe.xcodeproj` in Xcode 16 or later (Xcode 26 enables the Apple Intelligence path).
2. To run on a device, make `Config/Local.xcconfig`. Git ignores it, so your own values stay out of the repository. These are invented; use yours:

   ```
   DEVELOPMENT_TEAM = ABCDE12345
   APP_BUNDLE_ID = com.yourname.abc
   SUPPORT_EMAIL = help@example.com
   ```

   The share extension, the widget and the App Group (`group.com.yourname.abc`) follow `APP_BUNDLE_ID`. Don't pick a team in Xcode's Signing & Capabilities: that writes it into the project file, which is committed.
3. Run the **ShareMe** scheme on a device or simulator.
4. To try the share flow, open Safari or Instagram, tap **Share**, then **Olmi**. If it isn't in the app row, tap **More** and enable it.

Purchases work in the Simulator straight away through `Config/ShareMe.storekit`.

Before you ship, also set in `Config/Local.xcconfig`: `PRIVACY_POLICY_URL` (App Review requires one) and, if you run the server, `SHAREME_API_URL`. While `SHAREME_API_URL` is empty, Deep Read is hidden and isn't sold on the paywall. Set `SUPPORT_EMAIL` before turning on `sharedCollections`: "Report…" is hidden without it, and App Review expects a way to report what other people share.

In the Simulator, the **+** button (or the **Paste a Link** button on an empty library) is the quickest way to add something.

For a screenshot-ready library, launch with the `-seedSampleData` argument (Scheme → Run → Arguments).

## How a share becomes an item

1. **Share extension.** Reads the URL, text or picture and writes an `InboxEntry` JSON file to the App Group container straight away, so nothing is lost. It shows a preview with a category guess you can change, then spends up to about 6 seconds fetching the link's metadata to improve the preview.
2. **App.** On launch or foreground, `InboxProcessor` moves inbox entries into SwiftData, removes each file only once the library is safely on disk, and reads each one as cheaply as it can, stopping as soon as the result is good:

| Step | Where | Cost |
|---|---|---|
| Already saved? The same post updates the existing item | Phone | Free |
| Rules for captions, link metadata and screenshots (Vision text recognition) | Phone | Free, instant |
| Apple Intelligence, if the result is still thin (iOS 26) | Phone | Free |
| **Deep Read**: result cached from anyone who saved the same post | Server | Free |
| Recipe, product or restaurant data published in the page itself | Server | Free |
| Claude | Server | Paid |

A link that can’t be reached is tried again when the connection returns, up to six times over about five days. Reading a post again never replaces good details with worse ones.

Deep Read runs by itself for Pro subscribers and people using their own server. On the free plan it only runs when someone taps **Deep Read**. Places get a map pin through MapKit search.

A name or recipe someone typed is theirs: Read Again, Move To and Deep Read leave it alone.

**Nothing is sent to Deep Read without permission.** Before the first read, automatic or not, the app says what is sent (the link, the category and the text), to whom (the server, then Claude, made by Anthropic) and why, with Allow and Not Now. The answer is stored on the phone, applies only to the server it was given for, and can be changed in Settings › Reading & Privacy. `DeepReader.read` is the only way out and refuses without it.

## Search

Search looks at everything known about a save: title, caption, note, who posted it, place, store, collections, when it was saved ("last month", "hace dos semanas", "지난주") and what the phone saw in its picture. It forgives typos, joins word forms, and knows a few hundred everyday words in English, Spanish and Korean (`SearchConcepts`). `SearchIndex` does the ranking and has no iOS code, so its tests run on Linux.

A save that has every word typed is always shown, however well others fit, and one in a collection is only compared with the rest of it when searching from there. A month is looked for both in when something was saved and in what it says. Pictures saved before search could look into them are read one at a time while the app is open, not in Low Power Mode, on a hot phone or below 30% battery.

The tests have made-up saves and searches. Three sets of 40 were each run once before anything was changed for them, and had the right save in the first three for 31, 32 and 36. The 32 is from a separate review, whose author hadn't seen the words search knows; the others are by whoever wrote search. Matching the typed text letter for letter found 1 in each of those two. Nobody has checked the Spanish and Korean, and what the pictures show is a guess at what Vision would say. Expect less from real libraries.

## What is read from a link, and how

| What | How |
|---|---|
| The page behind the link | One ordinary request from the phone: title, description, picture address and published recipe, product or place data |
| TikTok and YouTube posts | Also their public oEmbed address, for the title and picture |
| Short links (`vm.tiktok.com`, `tiktok.com/t/…`, `instagram.com/share/…`) | Followed to the post they lead to, which is what gets saved, without the part that says who shared it |
| Text that came with the share, a pasted caption, a screenshot | On the phone |
| A picture shared by itself, or chosen in the app | A small copy (1600 pixels at most) stays on the phone until its save is deleted, without where or when it was taken. The app sends it nowhere |
| Any saved picture, for search | Things, colors and text in it, found once on the phone with Vision and kept in a file beside the picture. The app sends them nowhere, and they never sort or name a save |
| Instagram messages | The link, title and reel number Meta sends to the server. Sometimes it sends the address of the video file in place of the link: that isn't kept or opened, the number can't be turned into a link, and the app says there isn't one |

Every page request, from the app and the server, is made as `Olmi/1.0`. The server never requests Instagram pages: it reads only the text the phone sends with those posts. There are no logins, saved cookies, unofficial endpoints or proxies, and a refusal isn't retried under another name.

**What this costs.** The app used to call itself Facebook's crawler and Safari, because sites such as Instagram show those more. Under its own name it should expect less: often no caption, author or picture for an Instagram link, and possibly the same for X, Pinterest and TikTok. How much less hasn't been measured on real posts. An honest name also isn't permission: each site's terms still apply.

When a site says nothing, the save still happens at once, called something like "Reel from Instagram", with any text that came with the share. Login pages and slogans are thrown away rather than saved as captions. The item can still play in the app, and it asks for what does work: a screenshot of the caption, or the caption pasted in.

## Save by sending on Instagram

People message a reel or post to Olmi's Instagram account. The account hearts it, and it's in their library the next time they open the app. They never leave Instagram, and it's free for everyone.

1. **Connect Instagram** in the app opens the chat. Sending "connect" there gets a one-time code, and entering it in the app ties that Instagram account to that person's app. There is still no Olmi account.
2. Meta delivers each message to `POST /v1/instagram/webhook`, signed. The server checks the signature and queues the post under the sender.
3. The app collects its queue from `GET /v1/inbox`, stores it on the phone, then tells the server to delete it. Uncollected posts expire after 30 days. A post unsent on Instagram before then is deleted, and a connection ends when someone sends "disconnect" or their app hasn't asked for posts in a year.

The code goes from the chat to the app, never the other way. A link or code made by the app would let anyone who got you to tap it receive every post you send.

To set it up you need the server running at a public HTTPS address, and:

1. A professional (business or creator) Instagram account for the app.
2. A Meta app with *Instagram API with Instagram Login*, and a long-lived access token for that account with `instagram_business_basic` and `instagram_business_manage_messages`.
3. The four `INSTAGRAM_*` variables below, set on the server.
4. In the Meta app, the webhook URL `https://your-server/v1/instagram/webhook` with your verify token, subscribed to `messages`, `messaging_postbacks` and `messaging_referral`.
5. Before the public can use it: Meta App Review for Advanced Access to those permissions. Until then only people with a role on the Meta app can message it.

## Feature flags

Parts of the app can be shown or hidden without an App Store release. Set `SHAREME_FEATURES` on the server and restart it:

```sh
SHAREME_FEATURES="catchUp=off,suggestions=on"
```

The names are `picks`, `planning`, `catchUp`, `weeklyReminder`, `dailyPick`, `playPosts`, `moreLikeThis`, `collections`, `editDetails`, `groceries`, `instagram`, `instagramImport`, `deepRead`, `pro`, `welcomeOffer`, `suggestions`, `interests` and `sharedCollections`. A misspelled name stops the server from starting.

| | App Store and TestFlight builds | Development builds |
|---|---|---|
| `instagram`, `instagramImport`, `pro` | Off until our server turns them on | On |
| `weeklyReminder`, `dailyPick` | Off until a server turns them on | On |
| `welcomeOffer`, `suggestions`, `sharedCollections` | Off until our server turns them on | Off |
| Everything else | On | On |

So a release build sells nothing until you set `SHAREME_API_URL` in the app and `SHAREME_FEATURES="pro=on"` on that server.

Apps ask at most once an hour, when they're opened, and keep the last answer when offline. Hiding a feature never deletes what people made with it. Turning `sharedCollections` off pauses sharing: people still see what's on their phone and can save a copy or leave, but nothing is sent, and nobody can start, invite or join. With `pro=off` nothing is for sale, so scaling and combined groceries are free. Only the service the app ships with (`SHAREME_API_URL`) can turn on `instagram`, `pro`, `welcomeOffer`, `suggestions` and `sharedCollections`, or say anything about `pro` and `welcomeOffer`. Someone's own server decides the other features, and the app still asks ours about these, without saying who is asking. In development builds, Settings > Features switches them on one phone.

## Sponsored suggestions

Off unless the server has a `SHAREME_SUGGESTIONS` file and `suggestions=on`. One labelled card can then appear at the end of an item for people on the free plan, when a keyword matches:

```json
[{
  "id": "orzo-spring",
  "category": "recipe",
  "keywords": ["orzo", "one-pan pasta"],
  "title": "Bronze-cut orzo from Puglia",
  "detail": "Slow-dried, so it stays firm in a one-pan dinner.",
  "advertiser": "Example Pasta Co.",
  "url": "https://example.com/orzo?utm_source=shareme",
  "ends": "2027-03-01T00:00:00Z"
}]
```

Everyone downloads the same list, without identifying themselves, and the phone does the matching. The server can't tell who saw what, so results come from the advertiser's own link tracking. A mistake in the file stops the server from starting.

## Free and Pro

Saving, sorting, maps, Cook Mode, screenshots and a grocery list for one recipe at a time are free and unlimited. **Olmi Pro** adds a grocery list combined across recipes, ingredient scaling, and automatic Deep Read. The sales screen opens only when someone taps something in Pro, or its row in Settings.

## Tests

```bash
swift test --package-path ShareMeKit          # parsing core (runs on macOS or Linux)
(cd server && go test ./...)                  # backend
xcodebuild test -project ShareMe.xcodeproj -scheme ShareMe \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'   # app and UI tests
```

`swift test` plays about a hundred random stories of phones sharing a collection. After changing how they merge, run all 1,000, which takes about two minutes: `SHAREME_STORIES=1 swift test --package-path ShareMeKit --filter SharedMergeTests`. The tests that start the real server need its program: see `SharedRealServerTests.swift`.

CI (`.github/workflows/ci.yml`) runs all three on every pull request, builds the Docker image, and saves UI screenshots as an artifact.

## Backend (optional)

```bash
cd server
ant auth login   # or set ANTHROPIC_API_KEY, ant CLI: https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart
export SHAREME_API_TOKEN=$(openssl rand -hex 32)
go run ./cmd/shareme-server
curl -s localhost:8080/v1/extract -H "Authorization: Bearer $SHAREME_API_TOKEN" \
  -d '{"url":"https://www.instagram.com/reel/..."}'
```

The server won't start without access control. Pick one or both:

- **Just for you:** set `SHAREME_API_TOKEN` and enter the same token in the app under Settings › Reading & Privacy.
- **For App Store customers:** set `SHAREME_BUNDLE_ID` and `APPLE_ROOT_CA`. The app sends the App Store's signed proof of the download and subscription, and the server verifies it. There are no accounts or passwords.

| Env var | Default | Purpose |
|---|---|---|
| `SHAREME_API_TOKEN` | *(none)* | Token for self-hosting |
| `SHAREME_BUNDLE_ID` | *(none)* | Accept customers of this app |
| `APPLE_ROOT_CA` | *(none)* | Path to `AppleRootCA-G3.cer` from [Apple's certificate page](https://www.apple.com/certificateauthority/) |
| `SHAREME_SANDBOX` | *(on)* | Sandbox purchases are accepted, which TestFlight and App Review need. `0` refuses them |
| `SHAREME_ALLOW_OPEN` | *(off)* | `1` runs with no access control. Local development only |
| `SHAREME_DATA` | `shareme.db` (`/data/shareme.db` in Docker) | Database file for the shared cache and usage counts. Keep it on a persistent disk |
| `SHAREME_FREE_MONTHLY` / `SHAREME_PRO_MONTHLY` | `5` / `300` | AI reads per customer per month. Cached and structured-data answers don't count |
| `SHAREME_DAILY` | `1000` | AI reads per day for everyone together: your spending ceiling. `0` removes it |
| `SHAREME_PRO_PRODUCTS` | the three `shareme.pro.*` products | Product IDs that count as Pro |
| `SHAREME_MODEL` | `claude-haiku-5-5` | Claude model. `claude-opus-5-5` is the stronger, far more expensive choice |
| `SHAREME_EFFORT` | `low` | `low`, `medium` or `high` |
| `SHAREME_CONCURRENCY` | `8` | Maximum concurrent model calls |
| `SHAREME_FEATURES` | *(none)* | Show or hide parts of the app, like `catchUp=off,suggestions=on` |
| `SHAREME_SUGGESTIONS` | *(none)* | JSON file of sponsored suggestions, read at startup. Without it the app shows none |
| `SHAREME_SHARED` | *(off)* | `on` turns on the server side of shared collections. The app uses it only while the `sharedCollections` feature is on |
| `SHAREME_SHARED_DATA` | `shared.db` (`/data/shared.db` in Docker) | Their own database file. Keep it on a persistent disk |
| `SHAREME_SHARED_BACKUP` | *(none)* | File that gets a fresh copy of it, see below |
| `SHAREME_APP_ID` | *(none)* | Team ID and bundle ID, like `ABCDE12345.com.example.shareme`. With `SHAREME_SHARED=on`, lets invites open the app, see below |
| `SHAREME_SHARED_RESTORED` | *(none)* | Set to something new after restoring a copy made any other way |
| `INSTAGRAM_USERNAME` | *(none)* | Account people send posts to. Set all four `INSTAGRAM_*` variables or none |
| `INSTAGRAM_ACCESS_TOKEN` | *(none)* | That account's long-lived token. The server renews it |
| `INSTAGRAM_APP_SECRET` | *(none)* | Proves deliveries come from Meta |
| `INSTAGRAM_VERIFY_TOKEN` | *(none)* | Any secret you also enter in Meta's webhook form |
| `PORT` | `8080` | Listen port |

Usage counts live in one file, so run a single instance. The same goes for shared collections.

Running it with Docker, backing it up and updating it: [server/OPERATIONS.md](server/OPERATIONS.md).

### Backing up shared collections

The server can't read what's in a shared collection, and nobody else has a full copy, so back it up before you turn it on:

- Set `SHAREME_SHARED_BACKUP=/backup/shared.db`. The server writes a consistent copy there at startup, every hour, and within about a minute of someone leaving or being removed. Don't copy the live file: it can be half written.
- The backup path can't be that of a database in use. Leave room for four files of up to 2 GB each: the live one, the copy, and two while the next copy is being made. New collections stop at 1 GB, with a warning in the log from 80%, and everything but removing and leaving at 2 GB.
- Encrypt each copy and send it to another provider, soon after it changes. Keep the last 24 hourly and 13 daily ones and nothing older: what people delete must be gone from backups within 14 days.
- **To restore:** stop the server, put the copy at `SHAREME_SHARED_DATA`, start it. The copy knows that it's one. Every collection then waits until its owner's phone has confirmed who is in it, because someone who was removed since may be back. That phone then makes new keys, once. Open invites stop working.
- **A disk snapshot doesn't know that it's one.** After restoring that, also set `SHAREME_SHARED_RESTORED` to something new, like today's date, *before* the first start. Without it, people who were removed could get back in. The log has an error, "a phone is ahead of the shared collections", once the server can tell.

### Invites that open the app

Until this is set up, people copy the message they were sent and paste it in the app. That keeps working afterwards.

1. Point a domain at the server, for example `share.example.com`, and set `SHAREME_APP_ID` there. The server then answers `/.well-known/apple-app-site-association` and shows a short page at `/j/…` to people without the app.
2. Set `INVITE_DOMAIN = share.example.com` in `Config/Shared.xcconfig`.
3. In Xcode, add the Associated Domains capability to the ShareMe target, with `applinks:$(INVITE_DOMAIN)`. It needs a paid developer account.

What opens an invite comes after the `#` in its link, which browsers don't send. Put no analytics or other scripts on that domain, because a script on the page could read it.

Request logs hold the kind of request (`/v1/shared/{id}/changes`) and never the ID. If a proxy in front of the server keeps logs, turn off paths there.

What Claude makes of a page the server read itself is kept for up to 30 days and reused for everyone. When the site wouldn't show the server the post, the answer comes from text a phone sent, which may be private or false. That answer is kept for up to 7 days under a fingerprint of the link and the exact text, so it only reaches someone who sends both. The text itself isn't stored, but the answer can repeat parts of it. Text sent without a link leaves nothing behind.

## Not here yet

- Recipes that are only spoken in the video
- iCloud sync
- Saving by message from TikTok or other apps (use the share sheet)
- Android
