#!/bin/bash
# Builds a test 0RB1T Android app on Linux with nothing from dl.google.com, for when the PC with the real tools and key is away.
#   tools/app-linux.sh ID "NAME" [SITE]    bin/ID.apk from web/terminal, as dev.mry.orbit.ID beside the real app
# apt: aapt apksigner zipalign dalvik-exchange, a JDK. $ANDROID_JAR: org.robolectric:android-all 14 from Maven Central.
# Signed with a key of its own ($TESTKEY, made when missing), so it can never replace the real app. Not for handing out to players.
set -e; cd "$(dirname "$0")/.."; tag=${1:-}; label=${2:-}; site=${3:-https://0rb1t.mr-y.dev}; A=mobile/android/app/src/main; J=$ANDROID_JAR; K=${TESTKEY:-$HOME/0rb1t-test.p12}
[[ "$tag" =~ ^[A-Za-z0-9_]+$ ]] && [ -n "$label" ] || { echo "usage: tools/app-linux.sh ID \"NAME\" [SITE]"; exit 1; }
o="bin/app-$tag"
[ -f web/terminal/index.html ] && [ -f web/terminal/app.js ] || { echo "missing web/terminal files"; exit 1; }
rm -rf -- "$o"; mkdir -p "$o"/{assets,classes,gen,java,res}; ver_raw=$(tr -d ' \r\n' < VERSION 2>/dev/null || echo v2); ver_num=${ver_raw#v}; [[ "$ver_num" =~ ^[0-9]+$ ]] || ver_num=2; n=$((1000 + ver_num)); commit=${COMMIT_OVERRIDE:-$(git rev-parse HEAD)}; shell_ver=1; id="dev.mry.orbit.$tag"; name="v$ver_num-$tag"
[ -f "$K" ] || keytool -genkeypair -keystore "$K" -storetype PKCS12 -storepass android -alias test -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=0RB1T test build" 2>/dev/null
cp -r web/terminal/. "$o/assets"
rm -f "$o/assets/ota-manifest.json" "$o/assets/manifest.json" "$o/assets/sw.js" "$o/assets/commit.txt" "$o/assets/"*.gz
bash tools/web-manifest.sh "$o/assets" "$commit" "$shell_ver" > "$o/assets/bundled-manifest.json"
bash tools/app-page.sh "$o/assets" "$site"
cp -r "$A/res/." "$o/res"; sed -i "s|>0RB1T<|>$label<|" "$o/res/values/strings.xml"
R=${J%.jar}-res.jar; [ -f "$R" ] || python3 -I -c "
import sys,zipfile
a=zipfile.ZipFile(sys.argv[1]); o=zipfile.ZipFile(sys.argv[2],'w')
for n in a.namelist():
    if n in ('resources.arsc','AndroidManifest.xml') or n.startswith('res/') and n[-1]!='/': o.writestr(n,a.read(n))
o.close()" "$J" "$R"
sed -e 's|<manifest |<manifest package="dev.mry.orbit" |' "$A/AndroidManifest.xml" > "$o/AndroidManifest.xml"
# Android 14's android.jar lacks View.setRequestedFrameRate (added in API 35), so invoke it reflectively.
python3 -I - "$A/java/dev/mry/orbit/MainActivity.java" "$o/java/MainActivity.java" <<'END'
import sys
s = open(sys.argv[1]).read()
rate = 'appView.setRequestedFrameRate(most == 0 ? View.REQUESTED_FRAME_RATE_CATEGORY_HIGH : most);'
assert s.count(rate) == 2, 'MainActivity.java changed: ' + rate
s = s.replace(rate, 'try { View.class.getMethod("setRequestedFrameRate", float.class).invoke(appView, most == 0 ? -4f : (float) most); } catch (ReflectiveOperationException e) { }')
assert '->' not in s and '::' not in s, 'lambda found in MainActivity.java'
open(sys.argv[2], 'w').write(s)
END
cp "$A/java/dev/mry/orbit/WebUpdater.java" "$o/java/WebUpdater.java"
! grep -qE '->|::' "$o/java/WebUpdater.java" || { echo 'lambda in WebUpdater.java'; exit 1; }
cat > "$o/java/BuildConfig.java" <<EOF
package dev.mry.orbit;
class BuildConfig {
    static final boolean DEBUG = false;
    static final boolean OTA = true;
    static final int VERSION_CODE = $n;
    static final String VERSION_NAME = "$name";
    static final int SHELL_VERSION = $shell_ver;
}
EOF
aapt package -f -m -F "$o/raw.apk" -I "$R" -M "$o/AndroidManifest.xml" -S "$o/res" -J "$o/gen" -A "$o/assets" --rename-manifest-package "$id" \
	--min-sdk-version 30 --target-sdk-version 34 --version-code "$n" --version-name "$name"
javac -nowarn -source 8 -target 8 -cp "$J" -d "$o/classes" $(find "$o/gen" "$o/java" -name '*.java') 2>&1 | grep -v "^warning\|^Picked\|^Note\|warnings$" || true
[ -f "$o/classes/dev/mry/orbit/MainActivity.class" ]
dalvik-exchange --dex --min-sdk-version=26 --output="$o/classes.dex" "$o/classes"
! grep -q LambdaMetafactory "$o/classes.dex" || { echo 'a lambda got through'; exit 1; }
(cd "$o" && aapt add raw.apk classes.dex >/dev/null)
zipalign -f 4 "$o/raw.apk" "$o/aligned.apk"
apksigner sign --ks "$K" --ks-pass pass:android --min-sdk-version 30 --out "bin/$tag.apk" "$o/aligned.apk"
apksigner verify --min-sdk-version 30 "bin/$tag.apk"
aapt dump badging "bin/$tag.apk" | grep -E "^(package|targetSdk|application-label:|launchable)" | cut -c1-140
ls -la "bin/$tag.apk"
