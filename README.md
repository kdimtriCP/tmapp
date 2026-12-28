# Troublemaker

Bug reporting pipeline for a single developer: capture a window or an app screen, annotate it, add a line of text, and get an issue filed in the right project of a self-hosted tracker.

| Component | Path | Stack |
|---|---|---|
| macOS client | `mac/` | Swift 6, AppKit, SwiftUI, PaperKit |
| iOS module | `ios/` | Swift 6, UIKit, PaperKit, SwiftPM library |
| Wire format and sender | `shared/` | Swift 6, Foundation, SwiftPM library |
| Server | `server/` | Go 1.27, standard library, `gopkg.in/yaml.v3` |

Design notes are in `docs/` (Russian). User-facing strings in both clients and in filed issues are Russian.

## Flow

```
client                         server                          tracker
  POST /v1/reports  ───────▶  store report on disk
  ◀─────── 202 {"id"}         queue (one worker)
                               triage: pick project  ──▶  classifier API
                               file issue + attachments ─────────▶  issue
  GET /v1/reports/{id} ───▶   {"state", "issue_url"}
```

The client generates the report id. A repeated `POST` with the same id is accepted and starts nothing, so a manual retry after a timeout does not produce a second issue. Screenshot and text are kept in memory on the client and are never written to disk there.

## Protocol

All requests carry `Authorization: Bearer <token>`.

| Request | Response |
|---|---|
| `POST /v1/reports` | `202 {"id": "..."}`; `400` malformed multipart, bad `meta`, non-PNG image, `file` part without a filename; `401`; `413` body over 20 MB |
| `GET /v1/reports/{id}` | `200 {"state": "received\|running\|done\|failed", "issue_url": "...", "error": "..."}`; `401`; `404` |

`POST` body is `multipart/form-data`:

| Part | Content |
|---|---|
| `meta` | JSON, see below |
| `image` | PNG screenshot with annotations flattened in |
| `file` | optional, repeatable; `filename` is required, the path component is dropped |

```json
{
  "v": 1,
  "id": "6F1B0C1E-6B0B-4B53-9C55-0B7E0C3C2F11",
  "source": "ios",
  "sent_at": "2026-12-28T12:18:20Z",
  "text": "Button does not respond after resize",
  "app": {
    "bundle_id": "com.example.app",
    "name": "Example",
    "version": "1.4 (212)",
    "screen": "OrdersViewController",
    "context": {"screen": "Orders"}
  },
  "device": {"os": "iOS 27.2.1", "model": "iPhone14,7"},
  "capture": {"scale": 3}
}
```

`id` is a UUID. Every field of `app`, `device.host`, `device.model` and `capture` is optional. `window_title`, `url` and `host` are sent by the macOS client; `screen` and `context` by the iOS module.

## Server

HTTP intake, on-disk report store, project triage, issue creation.

- **Triage.** The report text and app fields (URL reduced to scheme, host and path) go to a choice question of the [TypeSafe System One](https://api.typesafe.ai) API. Candidates and their hints come from `projects.yaml`. No answer, an unlisted answer or confidence below `TM_MIN_CONFIDENCE` routes the report to the fallback project, with the reason written into the issue.
- **Tracker.** Gitea API: one repository, one label per project. The issue body ends with `<!-- tm:<id> -->`; the server looks for this marker before creating an issue, which makes filing idempotent across restarts. The screenshot and files are uploaded as issue assets.
- **Store.** `$TM_DATA/reports/<id>/` holds `meta.json`, `image.png`, attached files and `status.json`. After the issue is created everything except `status.json` is removed. Reports in `received` or `running` are queued again on start. A `failed` report keeps its files and is not retried.

### Build and test

```sh
cd server
go build -o tm ./cmd/tm
go test ./...
```

### Configuration

All variables are required.

| Variable | Meaning |
|---|---|
| `TM_ADDR` | listen address, e.g. `127.0.0.1:8473` |
| `TM_DATA` | data directory: `projects.yaml`, `reports/` |
| `TM_JEV_URL` | classifier endpoint |
| `TM_JEV_MODEL` | classifier model, pinned |
| `TM_MIN_CONFIDENCE` | threshold below which the fallback project is used, e.g. `0.5` |
| `TM_TRACKER_REPO` | Gitea repository API base, `http://host/api/v1/repos/<owner>/<repo>` |
| `TM_TRACKER_TOKEN_FILE` | file with the Gitea access token |
| `TROUBLEMAKER_PASSWORD` | bearer token clients must present |
| `TYPESAFEAPIKEY_PASSWORD` | classifier API key |

`$TM_DATA/projects.yaml`:

```yaml
fallback: inbox
projects:
  - name: shop
    tracker:
      label: p/shop
    hints:
      bundle_ids: [com.example.shop]
      url_hosts: [localhost:8080]
      title_contains: [shop]
  - name: inbox
    tracker:
      label: p/inbox
```

`hints` is passed to the classifier as is; its keys are free-form. Labels must exist in the tracker repository.

`server/deploy/tm.service` is a systemd user unit. It expects the two secrets to be injected into the environment by a secret store wrapper; replace `ExecStart` with whatever provides them. The server speaks plain HTTP and is meant to sit behind a TLS terminator on a private network (the reference deployment uses `tailscale serve`).

## macOS client

Menu bar application. A global hotkey (default `⌃⌥⌘B`, configurable) starts the system window picker, the captured window opens in an annotation panel with a text field and file attachments, `Enter` sends. The issue link arrives as a notification.

Metadata sent with the report: bundle id, name and version of the captured application, window title, URL of the active browser tab, host name, OS version.

Permissions: Screen Recording for the capture, Automation for the browser tab URL. The server address is stored in user defaults, the token in the keychain.

### Build and test

Requires macOS 27, Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd mac
xcodegen
xcodebuild -scheme Troublemaker -derivedDataPath build build
xcodebuild -scheme Troublemaker -derivedDataPath build test
```

Signing: pass your team to `xcodebuild` as `DEVELOPMENT_TEAM=<id>`; `bundleIdPrefix` is set in `mac/project.yml`. The server address and the token are entered in the settings window, which opens on first launch.

## iOS module

A library embedded into an application. On a gesture it snapshots the application's windows, presents a full-screen sheet with the snapshot under a PaperKit canvas and a text field, and sends the report. After `202` it polls the status and shows a banner with the issue link or the error.

### Requirements

- iOS 26, Swift tools 6.2
- no third-party dependencies
- the device must be able to reach the server over HTTPS; with plain HTTP the host application needs an App Transport Security exception

### Integration

1. Add the package: Xcode → *Add Package Dependencies* → `https://github.com/kdimtriCP/tmapp`, product `Troublemaker`. In a manifest:

   ```swift
   .package(url: "https://github.com/kdimtriCP/tmapp", branch: "main")
   // target dependency
   .product(name: "Troublemaker", package: "tmapp")
   ```

2. Call `start` once at launch, on the main actor:

   ```swift
   import Troublemaker

   Troublemaker.start(
       endpoint: URL(string: "https://tm.example.net:8472")!,
       token: token,
       trigger: .touchShake
   )
   ```

   Without this call the module installs nothing: no gesture recognizers, no network activity. Which builds call it (debug, TestFlight, all) is decided by the application.

3. Optionally supply application state. The closure is evaluated when the sheet opens; its pairs become rows of the issue table.

   ```swift
   Troublemaker.context = { ["screen": router.current.title, "user": session.userID] }
   ```

4. Optionally open the sheet from code, e.g. from a debug menu:

   ```swift
   Troublemaker.present()
   ```

### Triggers

| `trigger` | Gesture |
|---|---|
| `.twoFingerTripleTap` (default) | three taps with two fingers anywhere in the application |
| `.shake` | device shake |
| `.touchShake` | device shake while a finger rests on the screen |

Tap-based triggers attach a recognizer to every window of the application, including windows created later; the recognizer does not cancel touches of the application. Shake-based triggers are handled in an override of `UIWindow.motionEnded`, which forwards to `super`.

### Behaviour

- The snapshot is taken with `drawHierarchy` from the windows of the active scene at screen scale. Content that UIKit does not render this way (protected video, some system overlays) is absent from it.
- `app.screen` is the type name of the top view controller. For SwiftUI this is a hosting controller type; use `context` to pass a readable screen name.
- Annotations are flattened into the PNG in the appearance of the sheet, so a stroke looks the same in the issue as on the device.
- A failed send keeps the report in memory and the sheet open; retry is manual. Nothing is queued on disk.
- The token is whatever the application passes to `start`. Compiled into the binary it can be extracted from it; keep it in the keychain or restrict the server to a private network.

### Test

```sh
xcodebuild test -scheme Troublemaker-Package -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Repository layout

```
Package.swift                         products: Troublemaker, TroublemakerReport
shared/Sources/TroublemakerReport/    Report (wire format), Sender (delivery, status polling)
ios/Sources/Troublemaker/             trigger, snapshot, report sheet, result banner
mac/Troublemaker/                     capture, target window, editor, attachments, settings
server/                               intake, report store, triage, tracker; cmd/tm
docs/                                 design notes per component
```
