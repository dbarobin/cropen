# Developing Cropen

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
swift test --package-path Packages/CropenKit   # logic, rendering and text recognition
xcodegen && open Cropen.xcodeproj              # the app
scripts/build.sh                               # universal installers in build/out
scripts/check-colors.sh                        # Cropen uses no red; problems are amber
```

There are no third-party packages. Run `xcodegen` again after adding or removing files: the project file is generated and not in Git.

macOS ties the screen recording permission to the signature. With the default ad hoc signature it forgets the permission after every build, so put your own certificate in `Config/Local.xcconfig`:

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = ABCDE12345
```

## Architecture

| Path | Contents |
|---|---|
| `Packages/CropenKit/Sources/CropenCore` | Document, preferences, file names, history; no system calls beyond files |
| `…/CropenCapture` | ScreenCaptureKit, and joining the pictures of a scrolling page |
| `…/CropenRecording` | Records the screen with sound, trims, and makes GIFs |
| `…/CropenRender` | Draws a document. The editor and the export share this code |
| `…/CropenVision` | Text, QR codes and sensitive data |
| `App` | Menu bar, selection overlay, recording controls, editors, Quick Access, pins, history, settings |

A `Document` lists crop, redactions, annotations and backdrop next to the untouched image, so every step can be undone. Exporting flattens them.

## Checking the app

A debug build can check itself with its own settings, history and clipboard:

- `Cropen --script <file>` sends events to windows in the background. `App/Debug/Script.swift` lists the commands.
- `Cropen --snapshots <folder>` draws the settings in both languages and appearances.
- `Cropen --isolated` runs normally, away from your own data.

## Artwork

- `scripts/make-icons.sh` draws the app icon from `assets/logo`. 16 and 32 pixels have drawings of their own.
- `scripts/make-dmg-layout.sh` arranges the installer window from `assets/dmg/background.svg`.

## Releasing

```sh
scripts/version.sh 0.2.0
git commit -S -am "Release 0.2.0" && git tag -s v0.2.0 -m "Cropen 0.2.0"
git push origin main v0.2.0
```

Write the release notes in `.github/release-notes/v0.2.0.md` before you tag; without that file, GitHub generates them. Pushing a `v*` tag builds the installers, creates a GitHub Release with `SHA256SUMS.txt`, and commits the new version and checksum to `Casks/cropen.rb`. To redo the last step by hand, run `scripts/update-cask.sh 0.2.0`.

Releases are signed ad hoc. To sign with a Developer ID and notarize, add the repository secrets `APPLE_CERTIFICATE` (a base64 `.p12`), `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_PASSWORD` and `APPLE_TEAM_ID`.
