#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
root="${MIRROR_ROOT:-../..}"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?Set ANDROID_HOME to the Android SDK}}"
bt="$sdk/build-tools/${ANDROID_BUILD_TOOLS:-36.1.0}"
jar="$sdk/platforms/android-35/android.jar"
aapt="${AAPT2:-$bt/aapt2}"
align="${ZIPALIGN:-$bt/zipalign}"
export PATH="${JAVA_HOME:?Set JAVA_HOME to a JDK 21 home}/bin:$PATH"
mkdir -p build
python3 prepare.py "$root" build
# Stage each build separately, including the classes, so renaming a class cannot
# leave a stale artifact in the package.
stage=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/classes" "$stage/dex"
"$aapt" compile --dir res -o "$stage/resources.zip"
"$aapt" link -I "$jar" --manifest AndroidManifest.xml -o "$stage/new.apk" "$stage/resources.zip"
jars=build/deps/litert.jar:build/deps/litert-api.jar
kotlin=build/deps/kotlinc/lib
runtime="$kotlin/kotlin-stdlib.jar"
compiler=(java -cp "$kotlin/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler
          -jvm-target 1.8 -no-stdlib -no-reflect)
# Kotlin reads the Java source symbols. javac then links against the resulting
# Kotlin classes. Test sources never enter the APK.
"${compiler[@]}" -no-jdk -classpath "$jar:$jars:$runtime" -d "$stage/classes" \
    src/org/unlatching/mirror/*.{kt,java}
javac -encoding UTF-8 -source 8 -target 8 -Xlint:-options -bootclasspath "$jar:$bt/core-lambda-stubs.jar" \
    -cp "$jars:$runtime:$stage/classes" -d "$stage/classes" src/org/unlatching/mirror/*.java
"${compiler[@]}" -Xfriend-paths="$stage/classes" -classpath "$stage/classes:$runtime" -d "$stage/test" tests/*.kt
java -ea -cp "$stage/classes:$stage/test:$runtime" org.unlatching.mirror.FocusTestKt build/assets
javac --release 8 -Xlint:-options -cp "$stage/classes" -d "$stage/test" tests/*.java
java -ea -cp "$stage/classes:$stage/test:$runtime" org.unlatching.mirror.GeometryTest
"$bt/d8" --release --min-api 26 --lib "$jar" --output "$stage/dex" \
    "$stage/classes"/org/unlatching/mirror/*.class "$runtime" build/deps/litert{,-api}.jar
python3 - "$stage" <<'PY'
from pathlib import Path
import sys, zipfile
stage=Path(sys.argv[1])
with zipfile.ZipFile(stage/'new.apk','a') as out:
    out.write(stage/'dex/classes.dex','classes.dex')
    for folder in ['assets','lib']:
        for f in sorted(Path('build',folder).rglob('*')):
            if f.is_file():
                storage=zipfile.ZIP_STORED if f.suffix in {'.wav','.so','.tflite'} else zipfile.ZIP_DEFLATED
                out.write(f,f.relative_to('build'),compress_type=storage)
PY
"$align" -P 16 4 "$stage/new.apk" "$stage/aligned.apk"
rm "$stage/new.apk"
key=build/android-debug.jks
if [ ! -f "$key" ]; then
    keytool -genkeypair -keystore "$key" -storepass android -keypass android \
        -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=Android Debug,O=Android,C=US"
fi
apk=build/TransparencyMirror-debug.apk
"$bt/apksigner" sign --ks "$key" --ks-pass pass:android --key-pass pass:android \
    --ks-key-alias androiddebugkey --v4-signing-enabled false --out "$stage/verified.apk" "$stage/aligned.apk"
"$bt/apksigner" verify --verbose "$stage/verified.apk"
"$align" -c -P 16 4 "$stage/verified.apk"
"$aapt" dump badging "$stage/verified.apk" > build/badging.txt
python3 tests/verify.py "$stage/verified.apk" "$root"
mv "$stage/verified.apk" "$apk"
echo "$apk"
