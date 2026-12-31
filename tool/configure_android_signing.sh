#!/usr/bin/env bash
set -euo pipefail
set +x

: "${ANDROID_KEYSTORE_BASE64:?Missing ANDROID_KEYSTORE_BASE64 GitHub secret}"
: "${ANDROID_KEYSTORE_PASSWORD:?Missing ANDROID_KEYSTORE_PASSWORD GitHub secret}"
: "${ANDROID_KEY_ALIAS:?Missing ANDROID_KEY_ALIAS GitHub secret}"
: "${ANDROID_KEY_PASSWORD:?Missing ANDROID_KEY_PASSWORD GitHub secret}"

for value in "$ANDROID_KEYSTORE_PASSWORD" "$ANDROID_KEY_ALIAS" "$ANDROID_KEY_PASSWORD"; do
  if [[ "$value" == *$'\n'* || "$value" == *$'\r'* ]]; then
    echo "Android signing values must not contain newline characters." >&2
    exit 1
  fi
done

mkdir -p android/app
printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 --decode > android/app/gost-release.jks
test -s android/app/gost-release.jks
chmod 600 android/app/gost-release.jks

{
  printf 'storePassword=%s\n' "$ANDROID_KEYSTORE_PASSWORD"
  printf 'keyPassword=%s\n' "$ANDROID_KEY_PASSWORD"
  printf 'keyAlias=%s\n' "$ANDROID_KEY_ALIAS"
  printf 'storeFile=app/gost-release.jks\n'
} > android/key.properties
chmod 600 android/key.properties

python3 - <<'PY'
from pathlib import Path

path = Path("android/app/build.gradle.kts")
source = path.read_text()
debug_line = 'signingConfig = signingConfigs.getByName("debug")'
if debug_line not in source:
    raise SystemExit("Flutter Gradle template changed: expected debug release signing line was not found.")

properties = """val keystoreProperties = java.util.Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
require(keystorePropertiesFile.exists()) { "Persistent Android release signing is not configured." }
keystoreProperties.load(java.io.FileInputStream(keystorePropertiesFile))

"""
if "val keystorePropertiesFile = rootProject.file(\"key.properties\")" in source:
    raise SystemExit("Signing properties are already configured; refusing to patch twice.")

source = source.replace("android {", properties + "android {", 1)
source = source.replace(debug_line, 'signingConfig = signingConfigs.getByName("release")', 1)
marker = "android {\n"
signing = """android {
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }
"""
if marker not in source:
    raise SystemExit("Could not locate android block in generated Gradle file.")
source = source.replace(marker, signing, 1)
path.write_text(source)
PY

echo "Persistent Android release signing configured."
