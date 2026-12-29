# 0RB1T on Android

A thin Android app (`mobile/android`) holding the browser terminal's files (`web/terminal`), so the workstation launches instantly and runs fully offline. `mobile/phone.js` is the page's half.

- **Build:** `tools/app-local.sh test` or `tools/app-local.sh live` (or `.\tools\build-app.ps1 test|live` from PowerShell). Tools live in `D:\osqub3-apptools` (`APPTOOLS`, JDK 17, Android build-tools 36.1, platform 36, emulator, bundletool), keys in `$HOME/0rb1t-app-key` (`APPKEY`). Never put a key in the repository.
- **test** (`0RB1T Test`, package `dev.mry.orbit.test`) sits beside the live app, enables WebView DevTools debugging, allows cleartext HTTP to local dev servers (`10.0.2.2`, `192.168.40.200`, `127.0.0.1`), and accepts `--es site http://10.0.2.2:PORT` on `am start`.
- **live** (`0RB1T`, package `dev.mry.orbit`) produces `bin/0RB1T.apk` for direct sideloading and `bin/0RB1T.aab` for Google Play. It talks only over HTTPS to `https://0rb1t.mr-y.dev` (plus any HTTPS shared multiplayer server entered in the `NETWORK` tab). The page itself is served locally from `https://app.0rb1t.mr-y.dev/`; nothing is ever fetched from that host.
- **In-app updates:** direct APKs check `site/terminal/ota-manifest.json` on every launch, silently in the background on app resume, and when tapping `UPDATE` in the header, downloading only changed files (SHA-256 verified) into app-private storage and relaunching in place while preserving your `localStorage` universe save. Only native Java/manifest changes (bumping `minShell`) need a new APK. The Play Store `.aab` builds with `OTA = false`.
- **Publish updates:** `bash tools/publish-web.sh` publishes `web/` + `terminal/ota-manifest.json` + `terminal/commit.txt` to `https://0rb1t.mr-y.dev` (CT 101), preserving `0RB1T.apk`; pass `--apk` after rebuilding `bin/0RB1T.apk` to update the hosted APK too.
- **Folding, turning and splitting the screen** never restart the workstation (`configChanges`); the viewport and panels reflow smoothly and respect display cutouts and the soft keyboard.
- **Save export & import:** `ARCHIVE -> EXPORT SAVE (.JSON)` and `IMPORT SAVE` use Android's native document picker (`ACTION_CREATE_DOCUMENT` / `ACTION_OPEN_DOCUMENT`).
- **Try it on a simulated phone:** `node mobile/play-test.mjs OUT "steps"`; the top of the file lists the steps.
