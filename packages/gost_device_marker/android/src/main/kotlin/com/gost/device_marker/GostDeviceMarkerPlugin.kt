package com.gost.device_marker

import android.content.Context
import android.system.Os
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class GostDeviceMarkerPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var appContext: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "gost_device_marker")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val marker = File(appContext.noBackupFilesDir, "gost_signal_rollback_marker_v1")
        when (call.method) {
            "readMarker" -> {
                try {
                    result.success(if (marker.isFile) marker.readText(Charsets.UTF_8) else null)
                } catch (error: Exception) {
                    result.error("marker_read_failed", error.message, null)
                }
            }
            "writeMarker" -> {
                val value = call.argument<String>("value")
                if (value == null || !value.matches(Regex("[PA]:[A-Za-z0-9_-]{43}"))) {
                    result.error("invalid_marker", "Expected a provisioning/active prefix and 32-byte base64url marker.", null)
                    return
                }
                try {
                    val temporary = File(appContext.noBackupFilesDir, marker.name + ".tmp")
                    FileOutputStream(temporary).use { output ->
                        output.write(value.toByteArray(Charsets.UTF_8))
                        output.fd.sync()
                    }
                    Os.rename(temporary.absolutePath, marker.absolutePath)
                    val directoryFd = Os.open(
                        appContext.noBackupFilesDir.absolutePath,
                        android.system.OsConstants.O_RDONLY,
                        0
                    )
                    try {
                        Os.fsync(directoryFd)
                    } finally {
                        Os.close(directoryFd)
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("marker_write_failed", error.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}
