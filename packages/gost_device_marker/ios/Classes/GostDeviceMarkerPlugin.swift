import Flutter
import Foundation
import Security

public class GostDeviceMarkerPlugin: NSObject, FlutterPlugin {
  private let account = "gost.signal.rollback-marker.v1"

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "gost_device_marker",
      binaryMessenger: registrar.messenger()
    )
    let instance = GostDeviceMarkerPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "readMarker":
      readMarker(result: result)
    case "writeMarker":
      guard
        let arguments = call.arguments as? [String: Any],
        let value = arguments["value"] as? String,
        value.range(of: "^[PA]:[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
      else {
        result(FlutterError(
          code: "invalid_marker",
          message: "Expected a provisioning/active prefix and 32-byte base64url marker.",
          details: nil
        ))
        return
      }
      writeMarker(value, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier ?? "gost",
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false
    ]
  }

  private func readMarker(result: @escaping FlutterResult) {
    var query = baseQuery()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      result(nil)
    } else if status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8) {
      result(value)
    } else {
      result(FlutterError(
        code: "marker_read_failed",
        message: "Keychain marker read failed: \(status)",
        details: nil
      ))
    }
  }

  private func writeMarker(_ value: String, result: @escaping FlutterResult) {
    let data = Data(value.utf8)
    let query = baseQuery()
    let updateAttributes: [String: Any] = [
      kSecValueData as String: data
    ]
    let updateStatus = SecItemUpdate(
      query as CFDictionary,
      updateAttributes as CFDictionary
    )
    if updateStatus == errSecSuccess {
      result(nil)
      return
    }
    guard updateStatus == errSecItemNotFound else {
      result(FlutterError(
        code: "marker_write_failed",
        message: "Keychain marker update failed: \(updateStatus)",
        details: nil
      ))
      return
    }
    var addQuery = query
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrAccessible as String] =
      kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus == errSecSuccess {
      result(nil)
    } else {
      result(FlutterError(
        code: "marker_write_failed",
        message: "Keychain marker insert failed: \(addStatus)",
        details: nil
      ))
    }
  }
}
