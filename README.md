# board-game-app-ios

SwiftUI iOS app for recording board-game sessions against the [`board-game-server`](../board-game-server/) backend. Pick a game, fill in a form tailored to its end-state, browse past records, and see win rates and head-to-head results. The list of games comes from the server, so a new game needs no app update; 20 games are bundled for offline use.

## Stack

- Xcode 26 / Swift 6 / SwiftUI / iOS 26 deployment target
- `@Observable` view models, Swift Testing (`@Test`), `NavigationStack`
- Strict concurrency enabled (`SWIFT_STRICT_CONCURRENCY = complete`)
- No third-party dependencies
- Project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Layout

```
BoardGameApp/
├── BoardGameAppApp.swift   # @main; login screen or the Create / Records / Players / Stats tabs
├── Config/AppConfig.swift  # reads ServerBaseURL from Info.plist
├── Auth/                   # session, Keychain, the user's players + records and their disk snapshot
├── Models/
│   ├── GameCatalog.swift   # GameDefinition, and the bundled games
│   ├── CatalogStore.swift  # merged catalog: bundled + cached + fetched
│   ├── RemoteGame.swift    # lenient decoding of GET /api/games
│   ├── DraftStore.swift    # unsaved sessions, one per game
│   └── …                   # records, stats, score totals, achievements
├── Networking/             # APIClient (URLSession actor, snake_case codable), errors
└── Features/               # GamePicker, CreateRecord, RecordsList, RecordDetail, Players, Stats, Login
BoardGameAppTests/          # Swift Testing
BoardGameAppScreens/        # UI test that takes the screenshots
scripts/ci/                 # catalog parity check, CI helpers
project.yml                 # XcodeGen project definition
```

## First-time setup

1. Install XcodeGen (once per machine):
   ```bash
   brew install xcodegen
   ```
2. Copy the example secrets file and adjust if needed:
   ```bash
   cp Config/Secrets.xcconfig.example Config/Secrets.xcconfig
   ```
   - `SERVER_BASE_URL` defaults to `http://localhost:8080` (works in the simulator, reaches the Mac's localhost).
   - For a physical iOS device on the same LAN, set `SERVER_BASE_URL` to `http://<Mac-LAN-IP>:8080`.
3. Generate the Xcode project:
   ```bash
   xcodegen generate
   ```
4. In Xcode, select the `BoardGameApp` target → **Signing & Capabilities** → set your development team and confirm **Sign in with Apple** is listed. Sign in with Apple works in the simulator too, but requires the capability to be enabled against a real team.
5. Start the server (see `../board-game-server/README.md`).
6. Open `BoardGameApp.xcodeproj` and ⌘R on any iOS 26 simulator. On first launch you'll be shown a Sign in with Apple screen; after that the JWT is persisted in Keychain and subsequent launches skip straight to the tabs.

## Authentication

The app uses **Sign in with Apple**. On success, the identity token is POSTed to `/api/auth/apple`, which returns a server JWT that gets stored in Keychain (`AuthStore` + `KeychainStore`). Every subsequent request sends it as `Authorization: Bearer <token>`. Signing out (Players tab → avatar menu → Sign Out) clears the Keychain entry, open drafts and cached records, and drops back to the login screen.

Delete Account, in the same menu, removes the account and all its data on the server, then signs out.

## Working offline

- A new game is written to disk before it is uploaded. Without a connection it waits in the Records tab, where it can still be edited or deleted, and uploads at launch, after sign-in, on returning to the app or when the connection comes back. Retries carry an `Idempotency-Key`, so they never create duplicates.
- Waiting games belong to one user and survive signing out; they upload when that user signs in again.
- Unfinished new-game forms survive the app being closed. Signing out deletes them.
- Editing or deleting a game that is already uploaded needs a connection.
- The game filter in Records asks the server, so it covers all history.

## TestFlight

`Config/ExportOptions.plist.example` has the archive and upload commands. Point `SERVER_BASE_URL` at the public https server first: Release builds read `Secrets.xcconfig` too.

## Running tests

```bash
xcodebuild test \
  -project BoardGameApp.xcodeproj \
  -scheme BoardGameApp \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

Use any iOS 26 simulator you have; `xcrun simctl list devices available` shows them.

The **Tests** workflow runs on pull requests and on pushes to `main` and `claude/**`. It builds and tests with Xcode 26, takes screenshots of every main screen in light and dark mode (the `screenshots` artifact of the run), and compares the bundled games with the schemas:

```bash
python3 scripts/ci/check_catalog_parity.py    # needs ../board-game-record
python3 -m unittest discover -s scripts/ci    # tests of the check itself
```

The check fails when a bundled game differs from its schema in keys, types, limits, identities, variants, score formula, labels or achievements. A schema without a bundled game is only a warning. In CI it uses the `board-game-record` branch with the same name, or `main` if there is none.

Pushes run on a self-hosted runner, a Mac mini with the label `board-game-mac`. Pull requests run on GitHub's own Macs, and must stay there: the repository is public, and a pull request can contain anyone's code. For the same reason, keep **Settings → Actions → General → Approval for running fork pull request workflows** on "Require approval for all external contributors", and read a fork's changes to `.github/` before approving its run.

To take the screenshots yourself, start `python3 scripts/ci/demo_server.py` and test the `BoardGameAppScreens` scheme. For dark mode, first run `xcrun simctl ui booted appearance dark` and pass `TEST_RUNNER_APPEARANCE=dark` to `xcodebuild`. The tests open the app signed in with sample data, which only debug builds can do.

## Where the games come from

`GameCatalog.all` and `GameCatalog.find(slug:)` always give the current catalog, which `CatalogStore` puts together from:

1. `GameCatalog.bundled`, the definitions compiled into the app.
2. The last answer of `GET /api/games`, cached on disk. It replaces bundled games with the same slug and adds the ones the app doesn't know.

The list is fetched at launch, after sign-in, when the app becomes active and the last answer is over an hour old, and by pulling down on the Create tab. If that fails, the catalog stays as it was.

Fields and achievement conditions this version doesn't know are skipped, and the rest of the game still works. A game without artwork in the asset catalog gets a neutral picture. When a definition changes, open drafts move to it and keep what was entered. Records always show everything they hold.

## How the form is driven

Each game is a `GameDefinition`, which mirrors its JSON Schema in the sibling `board-game-record` repo:

- `identityOptions` — shown as a Picker if non-empty.
- `supportsTeams` / `supportsElimination` — gate the Team Stepper and Eliminated Toggle.
- `isCooperative` — one shared result and a single "Team won" switch instead of a winner per player.
- `variantOptions` / `requiredVariantCount` — expansions or options to tick; Canvas needs exactly four.
- `endStateFields` — ordered list of fields, optionally in groups. `.integer` renders a number field with +/- buttons, kept within min/max; `.boolean` renders a `Toggle`.
- `scoreFormula` — when set, the form and the record show each player's total.
- `achievements` — worked out from the end-state on saving, except the few only the player can know, which get a switch.

When the user submits, the draft is serialised with snake-cased keys (to match the canonical record shape) and POSTed to `/api/records`. Server-side validation errors are surfaced inline — each JSON Pointer path becomes a readable line in the error banner.

## Adding a new game

Add it to `board-game-record`, as its README describes. Once the server has deployed that, the app shows the game after its next refresh. Nothing has to change here.

To give it artwork, and to have it on a first launch without a network, optionally:

1. Add an image set named after the slug to `Assets.xcassets/Games`.
2. Add a `GameDefinition` to `GameCatalog.swift`, list it in `GameCatalog.bundled`, and add the slug to the expected set in `GameCatalogTests.swift`.
3. Run `scripts/ci/check_catalog_parity.py`, which compares it with the schema.
