// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/bootstrap/view_model/bootstrap_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// A confirmation request another device has accepted and finished.
class _FinishedRequest extends Fake implements KeyVerification {
  @override
  KeyVerificationState state = KeyVerificationState.done;
  @override
  void Function()? onUpdate;
}

/// An existing identity whose secrets never arrive on this device.
class _NoSecrets extends _ExistingIdentity {
  _NoSecrets(super.client);
  final request = _FinishedRequest();

  @override
  Future<KeyVerification?> requestVerification() async => request;
}

/// A new account: no crypto identity yet.
class _NewAccount extends BootstrapCrypto {
  _NewAccount(super.client);

  @override
  Future<CryptoIdentityState> state() async => (
    connected: false,
    crossSigningEnabled: false,
    initialized: false,
    keyBackupEnabled: false,
  );

  @override
  Future<List<DeviceKeys>> confirmedDevices() async => [];
}

/// An account whose crypto identity exists but is not on this device yet,
/// with one other confirmed device.
class _ExistingIdentity extends BootstrapCrypto {
  _ExistingIdentity(super.client);

  int requests = 0;

  @override
  Future<CryptoIdentityState> state() async => (
    connected: false,
    crossSigningEnabled: true,
    initialized: true,
    keyBackupEnabled: true,
  );

  @override
  Future<List<DeviceKeys>> confirmedDevices() async => [
    DeviceKeys.fromJson({
      'user_id': client.userID,
      'device_id': 'PIXEL10',
      'algorithms': ['m.megolm.v1.aes-sha2'],
      'keys': <String, Object?>{},
      'signatures': <String, Object?>{},
      'unsigned': {'device_display_name': 'Pixel 10'},
    }, client),
  ];

  @override
  Future<KeyVerification?> requestVerification() async {
    requests++;
    return null;
  }
}

/// This device's own request, which no other device has answered.
class _UnansweredRequest extends Fake implements KeyVerification {
  @override
  KeyVerificationState state = KeyVerificationState.waitingAccept;
  @override
  void Function()? onUpdate;
  @override
  String? canceledCode;

  @override
  Future<void> cancel([String code = 'm.unknown', bool quiet = false]) async {
    canceledCode = code;
    state = KeyVerificationState.error;
    onUpdate?.call();
  }
}

/// An existing identity whose secrets arrive through a verification the
/// other device started, while this device's own request stays unanswered.
class _ConfirmedFromOtherDevice extends _ExistingIdentity {
  _ConfirmedFromOtherDevice(super.client);
  final request = _UnansweredRequest();
  bool connected = false;

  @override
  Future<CryptoIdentityState> state() async => (
    connected: connected,
    crossSigningEnabled: true,
    initialized: true,
    keyBackupEnabled: true,
  );

  @override
  Future<KeyVerification?> requestVerification() async => request;
}

/// A verification another of the account's devices started with this one.
class _IncomingRequest extends Fake implements KeyVerification {
  _IncomingRequest(this.userId);
  @override
  final String userId;
  @override
  KeyVerificationState state = KeyVerificationState.askAccept;
  @override
  void Function()? onUpdate;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });
  setUp(() async => client = await createSearchTestClient());
  tearDown(() => client.dispose(closeDatabase: true));

  test('opening the confirm step sends no verification request', () async {
    final crypto = _ExistingIdentity(client);
    final viewModel = BootstrapViewModel(
      client: client,
      reset: false,
      crypto: crypto,
    );
    while (viewModel.value.connectedDevices == null) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(viewModel.value.connectedDevices, hasLength(1));
    expect(crypto.requests, 0);

    await viewModel.useAnotherDevice();
    expect(crypto.requests, 1);
    viewModel.dispose();
  });

  Future<BootstrapViewModel> settled(BootstrapCrypto crypto) async {
    final viewModel = BootstrapViewModel(
      client: client,
      reset: false,
      crypto: crypto,
    );
    while (viewModel.step == BootstrapStep.loading ||
        (crypto is _ExistingIdentity &&
            viewModel.value.connectedDevices == null)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return viewModel;
  }

  test(
    'a new key must go somewhere, then one group of it comes back',
    () async {
      final viewModel = await settled(_NewAccount(client));
      expect(viewModel.step, BootstrapStep.protect);
      viewModel.choosePassphrase(true);
      expect(viewModel.step, BootstrapStep.passphrase);
      viewModel.choosePassphrase(false);

      const key = 'EsTj 3yST y93F SLpB jJsz eAXc 2XzA ygD3 w69H fGaN TKBj jXEd';
      viewModel.value.recoveryKey = key;
      expect(viewModel.step, BootstrapStep.saveKey);
      expect(viewModel.value.recoveryKeyKept, isFalse);
      viewModel.markKeyCopied();
      expect(viewModel.value.recoveryKeyKept, isTrue);

      viewModel.startKeyCheck();
      expect(viewModel.step, BootstrapStep.checkKey);
      final asked = viewModel.value.askedGroup!;
      expect(asked, inInclusiveRange(1, 11), reason: 'never the first group');

      viewModel.checkGroupController.text = 'nope';
      viewModel.checkGroup();
      expect(viewModel.value.groupMismatch, isTrue);
      expect(viewModel.step, BootstrapStep.checkKey);

      viewModel.checkGroupController.text = key.split(' ')[asked];
      viewModel.checkGroup();
      expect(viewModel.step, BootstrapStep.setupDone);
      viewModel.dispose();
    },
  );

  test('an existing identity offers both ways to confirm', () async {
    final viewModel = await settled(_ExistingIdentity(client));
    expect(viewModel.step, BootstrapStep.confirmIdentity);
    viewModel.enterRecoveryKey(true);
    expect(viewModel.step, BootstrapStep.enterKey);
    viewModel.enterRecoveryKey(false);
    expect(viewModel.step, BootstrapStep.confirmIdentity);
    viewModel.dispose();
  });

  test(
    'when the other device sends no secrets, the wait ends and says so',
    () async {
      final crypto = _NoSecrets(client);
      final viewModel = await settled(crypto);
      await viewModel.useAnotherDevice();
      crypto.request.onUpdate!();
      // The wait checks once a second, ten times.
      await Future<void>.delayed(const Duration(seconds: 12));
      expect(viewModel.value.waitingForSecrets, isFalse);
      expect(viewModel.value.noSecretsreceived, isTrue);
      viewModel.dispose();
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );

  test('confirmed through a verification from the other device, the wait '
      'ends and the unanswered request is withdrawn', () async {
    final crypto = _ConfirmedFromOtherDevice(client);
    final viewModel = await settled(crypto);
    await viewModel.useAnotherDevice();
    expect(viewModel.step, BootstrapStep.waitingForDevice);

    // A sync before the secrets arrive changes nothing.
    client.onSync.add(SyncUpdate(nextBatch: 'one'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(viewModel.step, BootstrapStep.waitingForDevice);
    expect(crypto.request.canceledCode, isNull);

    // The other device's verification has finished and shared the
    // secrets; they arrive with the next sync.
    crypto.connected = true;
    client.onSync.add(SyncUpdate(nextBatch: 'two'));
    for (var i = 0; i < 50; i++) {
      if (viewModel.step == BootstrapStep.confirmed) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(viewModel.step, BootstrapStep.confirmed);
    expect(crypto.request.canceledCode, 'm.accepted');
    viewModel.dispose();
  });

  test('confirmed through a verification from the other device that shares '
      'no secrets, the wait ends and says no keys came', () async {
    final crypto = _ConfirmedFromOtherDevice(client);
    final viewModel = await settled(crypto);
    await viewModel.useAnotherDevice();

    // The other device starts its own verification; it is accepted here
    // and finishes, while this device's request stays unanswered.
    final incoming = _IncomingRequest(client.userID!);
    client.onKeyVerificationRequest.add(incoming);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(crypto.request.canceledCode, isNull);
    incoming.state = KeyVerificationState.done;

    for (var i = 0; i < 30; i++) {
      if (crypto.request.canceledCode != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(crypto.request.canceledCode, 'm.accepted');
    expect(viewModel.value.keyVerification, same(incoming));
    expect(viewModel.value.waitingForSecrets, isTrue);
    expect(viewModel.takeVerificationPrompt(), isFalse);

    // The wait for secrets checks once a second, ten times.
    await Future<void>.delayed(const Duration(seconds: 12));
    expect(viewModel.value.noSecretsreceived, isTrue);
    expect(viewModel.step, BootstrapStep.waitingForDevice);
    viewModel.dispose();
  }, timeout: const Timeout(Duration(seconds: 40)));
}
