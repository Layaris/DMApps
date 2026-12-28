<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/light.png" width="96" alt="">

# ScreenLingo

ScreenLingo translates what is on the screen of an iPhone or iPad, over any app, in a floating window. It also reads photos, menus, voices, web pages, comics and books.

It needs iOS 27. There is no server, no account and no daily limit: translations run on the device with Apple Translate, or with your own key for Claude, OpenAI, Gemini, DeepL, Google Translate or a server of yours.

## What it does

- **Screen.** Captures the screen and shows the translation in a Picture in Picture window: the whole screen, the part next to the window, a fixed area such as subtitles, copied text only, or the browser of another device on the same network.
- **Images.** Photos, long screenshots joined into one, straightened pages, key points, and restaurant menus with converted prices and an order to show the staff.
- **Voice.** Captions of what is said around you or on the phone, two-language conversations, recordings and videos, searchable transcripts with summaries.
- **Read.** A browser that translates in place, EPUB and text books, CBZ comics and PDFs, and a Safari extension.
- **Text.** Typed text, word meanings, saved phrases, plus shortcuts, widgets, controls and the Translate menu of other apps.
- **Shortcuts.** Ready to add from the settings: the screen translated in place with one press (Action button, Control Center or Back Tap), every screenshot translated as it is saved, and the notifications of other apps shown again in your language.

## Limits set by iOS

- iOS asks for permission each time the screen capture starts, and shows one floating window at a time.
- Apps that block recording, such as some video services and banks, appear black.
- The simulator has neither screen capture nor Apple Translate; those need a device.

- An app cannot make an automation or switch it on. The ones ScreenLingo brings are confirmed and turned on by hand in Shortcuts.
- Shortcuts only imports files signed by Apple. `Design/shortcuts.py` describes the four in `App/Resources/Shortcuts`, writes them to be signed again after a change, and checks the signed ones.

## Build

```sh
brew install xcodegen
xcodegen
open ScreenLingo.xcodeproj
```

Choose your team in Signing & Capabilities for the app and its extensions. `Scripts/build.sh` makes an `.ipa` without an account, to be signed with a tool such as Sideloadly. Every build on GitHub keeps that file as an artifact.

### Install without a Mac

1. In the Actions tab open the latest green run and download the `ScreenLingo.ipa` artifact. It is a zip that contains the `.ipa`.
2. On Windows install [Sideloadly](https://sideloadly.io), connect the iPhone with a cable, choose the `.ipa` and sign it with your Apple account. Keep the identifier `app.screenlingo.ios`: the ready-made shortcuts call the app by it.
3. On the iPhone allow the developer in Settings, General, VPN & Device Management, and turn on Developer Mode in Settings, Privacy & Security.

With a free Apple account the signature lasts seven days, after which the app has to be installed again. The app and its four extensions take five of the ten identifiers such an account has each week.

## Code

| Folder | Contents |
| --- | --- |
| `Packages/ScreenLingoCore` | Everything that does not need iOS: languages, layout, engines, captions, books. Tests run on Linux too. |
| `Packages/ScreenLingoKit` | What the app and its extensions share: keys, preferences, text recognition, Apple Translate. |
| `App` | The app. |
| `Extensions` | Selected text, share sheet, widgets and controls, Safari. |
| `Tests/web` | The page translator and the Safari extension in a real browser. |
| `Resources` | Texts of the interface. `Design/strings.py` lists the ones a translation is missing for. |

```sh
swift test --package-path Packages/ScreenLingoCore
cd Tests/web && npm install && npm test
Scripts/test-interface.sh # on a Mac: walks through the app in a simulator and keeps a picture of every screen
```

API keys are typed in the app and kept in the Keychain. Never commit one.

MIT licence.
