#!/bin/bash
# Builds the 0RB1T Android app on this computer from web/terminal, with Google's SDK tools and no Gradle.
#   tools/app-local.sh test [SITE]    bin/0RB1T-test.apk, for a local/emulator test server unless SITE is given
#   tools/app-local.sh live [SITE]    bin/0RB1T.apk to hand out and bin/0RB1T.aab for the Play Store, for https://0rb1t.mr-y.dev
# Keys stay outside the repository, in $APPKEY: 0rb1t.p12 and password.txt for the live app (losing them means no more
# updates), and test-only.p12 for the test app, created here when missing (a new one means uninstalling the old test app first).
set -e; cd "$(dirname "$0")/.."; kind=${1:-test}; T=${APPTOOLS:-/d/osqub3-apptools}; K=${APPKEY:-$HOME/0rb1t-app-key}
case "$kind" in
	test|live) ;;
	*) echo "usage: tools/app-local.sh test|live [SITE]"; exit 1 ;;
esac
export JAVA_HOME=$(ls -d "$T"/jdk/jdk-17*); PATH="$JAVA_HOME/bin:$PATH"; B="$T/sdk/build-tools/36.1.0"; J=$(cygpath -m "$T/sdk/platforms/android-36/android.jar")
A=mobile/android/app/src; W=${WEB_DIR:-web/terminal}; o="bin/app-$kind"; rm -rf -- "$o"; mkdir -p "$o"/{module,classes,gen/dev/mry/orbit}
[ -f "$W/index.html" ] && [ -f "$W/app.js" ] || { echo "missing $W files"; exit 1; }
ver_raw=$(tr -d ' \r\n' < VERSION 2>/dev/null || echo v2); ver_num=${ver_raw#v}; [[ "$ver_num" =~ ^[0-9]+$ ]] || ver_num=2; n=$((1000 + ver_num)); commit=${COMMIT_OVERRIDE:-$(git rev-parse HEAD)}; shell_ver=1; id=dev.mry.orbit; name=v$ver_num; head='s|<manifest |<manifest package="dev.mry.orbit" |'
case "$kind" in
	test) site=${2:-http://10.0.2.2:8080}; debug=true; id=$id.test; name=$name-test; apk=bin/0RB1T-test.apk; key=$(cygpath -m "$K/test-only.p12"); pass=pass:android
		head="$head; s|@string/app_name\"|0RB1T Test\" android:networkSecurityConfig=\"@xml/home\" android:debuggable=\"true\"|" ;;
	live) site=${2:-https://0rb1t.mr-y.dev}; debug=false; apk=bin/0RB1T.apk; key=$(cygpath -m "$K/0rb1t.p12"); pass=file:$(cygpath -m "$K/password.txt")
		case "$site" in https://*) ;; *) echo "the live app only talks https"; exit 1 ;; esac
		[ -f "$K/0rb1t.p12" ] && [ -f "$K/password.txt" ] || { echo "missing release keystore in $K (need 0rb1t.p12 and password.txt)"; exit 1; } ;;
esac
[ $kind = live ] || [ -f "$K/test-only.p12" ] || { mkdir -p "$K"; keytool -genkeypair -keystore "$key" -storetype PKCS12 -storepass android -alias test -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=0RB1T test build"; }
mkdir -p "$o/module/assets"
cp -r "$W/." "$o/module/assets"
rm -f "$o/module/assets/ota-manifest.json" "$o/module/assets/manifest.json" "$o/module/assets/sw.js" "$o/module/assets/commit.txt" "$o/module/assets/"*.gz
bash tools/web-manifest.sh "$o/module/assets" "$commit" "$shell_ver" > "$o/module/assets/bundled-manifest.json"
bash tools/app-page.sh "$o/module/assets" "$site"
write_build_config() {
	cat > "$o/gen/dev/mry/orbit/BuildConfig.java" <<EOF
package dev.mry.orbit;
class BuildConfig {
    static final boolean DEBUG = $debug;
    static final boolean OTA = $1;
    static final int VERSION_CODE = $n;
    static final String VERSION_NAME = "$name";
    static final int SHELL_VERSION = $shell_ver;
}
EOF
}
write_build_config true
sed -e "$head" "$A/main/AndroidManifest.xml" > "$o/AndroidManifest.xml"
"$B/aapt2" compile --dir "$A/main/res" -o "$o/main.zip"; res="$o/main.zip"
[ $kind = live ] || { "$B/aapt2" compile --dir "$A/debug/res" -o "$o/debug.zip"; res="$res $o/debug.zip"; }
link() { "$B/aapt2" link -o "$@" -I "$J" --manifest "$o/AndroidManifest.xml" --rename-manifest-package "$id" --java "$o/gen" --min-sdk-version 30 --target-sdk-version 36 --version-code "$n" --version-name "$name" --auto-add-overlay $res; }
link "$o/raw.apk"
javac -nowarn --release 17 -cp "$J" -d "$o/classes" $(find "$o/gen" "$A/main/java" -name '*.java')
"$B/d8.bat" --min-api 30 --$([ $debug = true ] && echo debug || echo release) --lib "$J" --output "$o" $(find "$o/classes" -name '*.class')
# package assets and classes.dex with jar rather than aapt2 so paths stay forward-slashed on Windows
jar uf "$o/raw.apk" -C "$o/module" assets -C "$o" classes.dex
"$B/zipalign" -f 4 "$o/raw.apk" "$o/aligned.apk"
"$B/apksigner.bat" sign --ks "$key" --ks-pass "$pass" --out "$apk" "$o/aligned.apk"
"$B/apksigner.bat" verify --min-sdk-version 30 "$apk"
if [ $kind = live ]; then
	# Play Store AAB builds with OTA disabled so no remote web bundle is downloaded outside Google Play.
	write_build_config false
	mkdir -p "$o/aab-classes" "$o/aab-dex"
	javac -nowarn --release 17 -cp "$J" -d "$o/aab-classes" $(find "$o/gen" "$A/main/java" -name '*.java')
	"$B/d8.bat" --min-api 30 --release --lib "$J" --output "$o/aab-dex" $(find "$o/aab-classes" -name '*.class')
	rm -f "$o/module/assets/bundled-manifest.json"
	link "$o/proto.apk" --proto-format
	(cd "$o/module" && jar xf ../proto.apk && mkdir -p manifest dex && mv AndroidManifest.xml manifest/)
	cp "$o/aab-dex/classes.dex" "$o/module/dex"
	(cd "$o/module" && jar cMf ../base.zip *)
	rm -f bin/0RB1T.aab
	java -jar "$(cygpath -m "$T/bundletool.jar")" build-bundle --modules="$o/base.zip" --output=bin/0RB1T.aab
	jarsigner -keystore "$key" -storepass:file "${pass#file:}" bin/0RB1T.aab orbit > "$o/sign.log" || { tail -5 "$o/sign.log"; exit 1; }
	java -jar "$(cygpath -m "$T/bundletool.jar")" validate --bundle=bin/0RB1T.aab > "$o/validate.log" && ls -la bin/0RB1T.aab
fi
"$B/aapt2" dump badging "$apk" | grep -E "^(package|targetSdk|application-label:)" | cut -c1-110
ls -la "$apk"
