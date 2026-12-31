# Persistent Android release signing

Gost release APKs must use one persistent Android signing key. GitHub-hosted runners are disposable; using Flutter's generated debug keystore makes every build have a different certificate and prevents in-place app updates.

## Create the key once

Run this on a trusted computer and keep the keystore and passwords in a secure password manager. Do not commit the keystore to Git.

```bash
keytool -genkeypair -v \
  -keystore gost-release.jks \
  -alias gost-release \
  -keyalg RSA -keysize 4096 -validity 10000
```

Create a single-line Base64 value:

- Linux: `base64 -w 0 gost-release.jks`
- macOS: `base64 < gost-release.jks | tr -d '\\n'`

## Add GitHub Actions secrets

In the repository, open **Settings → Secrets and variables → Actions → New repository secret** and add:

- `ANDROID_KEYSTORE_BASE64`: the Base64 output above
- `ANDROID_KEYSTORE_PASSWORD`: keystore password
- `ANDROID_KEY_ALIAS`: `gost-release` (or the alias chosen above)
- `ANDROID_KEY_PASSWORD`: key password

Never paste these values into issues, pull requests, source files, or chat. Keep a secure offline copy of the keystore: losing it prevents future APKs from updating installations signed with it.

The release workflow deliberately fails rather than publishing an APK with a temporary signing key when these secrets are absent. The Android emulator smoke workflow continues to use debug signing and is unaffected.

## Existing installations

An APK previously signed with a runner-generated debug key cannot be updated with the new persistent release key. Plan a one-time migration only after a Safety Recovery backup has been created and verified on the existing installation. Do not uninstall the existing app before that backup is confirmed. After the one-time migration, future releases signed with this same key can install over the app without uninstalling.
