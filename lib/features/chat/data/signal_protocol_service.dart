import 'dart:typed_data';

import 'package:libsignal/libsignal.dart';

import 'signal_operation_locks.dart';
import 'signal_encrypted_database.dart';
import 'sqlcipher_signal_stores.dart';

/// The only supported entry point for Signal session establishment,
/// encryption, and decryption when using Gost's shared SQLCipher store set.
///
/// Each complete protocol operation is serialized and committed in one
/// database transaction before its result is returned to the caller.
final class SignalProtocolService {
  SignalProtocolService({
    required this.localAddress,
    required this.stores,
    SignalOperationLocks? operationLocks,
  }) : _operationLocks = operationLocks ?? SignalOperationLocks();

  final ProtocolAddress localAddress;
  final SqlCipherSignalStores stores;
  final SignalOperationLocks _operationLocks;

  SessionBuilder get _builder => SessionBuilder(
        localAddress: localAddress,
        sessionStore: stores.sessions,
        identityKeyStore: stores.identities,
      );

  SessionCipher get _cipher => SessionCipher(
        localAddress: localAddress,
        sessionStore: stores.sessions,
        identityKeyStore: stores.identities,
        preKeyStore: stores.preKeys,
        signedPreKeyStore: stores.signedPreKeys,
        kyberPreKeyStore: stores.kyberPreKeys,
      );

  Future<void> establishSession(
    ProtocolAddress remoteAddress,
    PreKeyBundle bundle,
  ) =>
      _operationLocks.synchronized<void>(
        remoteName: remoteAddress.name(),
        deviceId: remoteAddress.deviceId(),
        operation: () => stores.database.runInTransaction(
          () => _builder.processPreKeyBundle(remoteAddress, bundle),
        ),
      );

  Future<CiphertextMessage> encrypt(
    ProtocolAddress remoteAddress,
    Uint8List plaintext,
  ) =>
      _operationLocks.synchronized<CiphertextMessage>(
        remoteName: remoteAddress.name(),
        deviceId: remoteAddress.deviceId(),
        operation: () => stores.database.runInTransaction(
          () => _cipher.encrypt(remoteAddress, plaintext),
        ),
      );

  Future<Uint8List> decrypt(
    ProtocolAddress senderAddress,
    CiphertextMessage ciphertext,
  ) =>
      _operationLocks.synchronized<Uint8List>(
        remoteName: senderAddress.name(),
        deviceId: senderAddress.deviceId(),
        operation: () => stores.database.runInTransaction(
          () => _cipher.decrypt(senderAddress, ciphertext),
        ),
      );
}
