package com.example.gost

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "deleteSignalDatabasesAfterVaultReset" -> {
                            val path = call.argument<String>("path")
                                ?: throw IllegalArgumentException("Missing vault path")
                            if (File(path).exists()) {
                                throw IllegalStateException("Vault must be deleted before Signal databases")
                            }
                            val directory = File(noBackupFilesDir, "signal")
                            if (directory.exists() && !directory.deleteRecursively()) {
                                throw IllegalStateException("Could not remove protected Signal databases")
                            }
                            result.success(null)
                        }
                        "signalDatabasePath" -> {
                            val fileName = call.argument<String>("fileName")
                                ?: throw IllegalArgumentException("Missing database filename")
                            if (!Regex("^gost_profile_[a-f0-9]{64}\\.db$").matches(fileName)) {
                                throw IllegalArgumentException("Invalid database filename")
                            }
                            val directory = File(noBackupFilesDir, "signal")
                            if (!directory.exists() && !directory.mkdirs()) {
                                throw IllegalStateException("Could not create protected database directory")
                            }
                            result.success(File(directory, fileName).absolutePath)
                        }
                        "vaultPath" -> {
                            val directory = File(noBackupFilesDir, "s")
                            if (!directory.exists() && !directory.mkdirs()) {
                                throw IllegalStateException("Could not create protected storage")
                            }
                            result.success(File(directory, VAULT_FILE).absolutePath)
                        }
                        "deviceSecret" -> {
                            val path = call.argument<String>("path")
                                ?: throw IllegalArgumentException("Missing vault path")
                            result.success(DeviceSecret.get(File(path)))
                        }
                        "deleteDeviceSecret" -> {
                            val path = call.argument<String>("path")
                                ?: throw IllegalArgumentException("Missing vault path")
                            DeviceSecret.deleteAfterVaultReset(File(path))
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: DeviceSecretMissingException) {
                    result.error("device_secret_missing", "Protected vault key is missing", null)
                } catch (_: Exception) {
                    // Never log PINs, key material, paths or profile information.
                    result.error("device_secret_unavailable", "Protected storage is unavailable", null)
                }
            }
    }

    private companion object {
        const val CHANNEL = "duress/device"
        const val VAULT_FILE = "c7"
    }
}

private class DeviceSecretMissingException : Exception()

/** One neutral, hardware-backed HMAC key for the entire vault file. */
private object DeviceSecret {
    private const val ALIAS = "c7"
    private const val LABEL = "duress/v1/device-secret"

    @Synchronized
    fun get(vaultFile: File): ByteArray {
        var keyStore = loadKeyStore()
        var key = keyStore.getKey(ALIAS, null)
        if (key == null) {
            if (vaultFile.exists()) throw DeviceSecretMissingException()
            generateKey()
            keyStore = loadKeyStore()
            key = keyStore.getKey(ALIAS, null)
                ?: throw IllegalStateException("Keystore did not retain the generated key")
        }
        val secretKey = key as? SecretKey
            ?: throw IllegalStateException("Keystore entry is not a secret key")
        val keyInfo = SecretKeyFactory.getInstance(secretKey.algorithm, "AndroidKeyStore")
            .getKeySpec(secretKey, KeyInfo::class.java) as KeyInfo
        if (!keyInfo.isInsideSecureHardware) {
            throw IllegalStateException("Hardware-backed Keystore is required")
        }
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(key)
        return mac.doFinal(LABEL.toByteArray(Charsets.UTF_8))
    }

    @Synchronized
    fun deleteAfterVaultReset(vaultFile: File) {
        if (vaultFile.exists()) throw IllegalStateException("Vault must be deleted before its device key")
        val keyStore = loadKeyStore()
        if (keyStore.containsAlias(ALIAS)) keyStore.deleteEntry(ALIAS)
    }

    private fun loadKeyStore(): KeyStore =
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun generateKey() {
        val generator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_HMAC_SHA256,
            "AndroidKeyStore"
        )
        fun spec(useStrongBox: Boolean): KeyGenParameterSpec =
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                .setKeySize(256)
                .setDigests(KeyProperties.DIGEST_SHA256)
                .apply {
                    if (useStrongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        setIsStrongBoxBacked(true)
                    }
                }
                .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                generator.init(spec(useStrongBox = true))
                generator.generateKey()
                return
            } catch (_: Exception) {
                // StrongBox is optional. Do not overwrite a key if the provider
                // created it before reporting a failure.
                if (loadKeyStore().getKey(ALIAS, null) != null) return
            }
        }
        if (loadKeyStore().getKey(ALIAS, null) == null) {
            generator.init(spec(useStrongBox = false))
            generator.generateKey()
        }
    }
}
