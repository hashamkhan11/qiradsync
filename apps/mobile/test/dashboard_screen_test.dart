import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/dashboard/dashboard_screen.dart';
import 'package:mobile/onboarding/partnership_setup.dart';
import 'package:mobile/storage/record_store.dart';
import 'package:mobile/storage/record_writer.dart';
import 'package:mobile/theme/qirad_theme.dart';
import 'package:path/path.dart' as p;
import 'package:qirad_core/qirad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late RecordStore store;
  late Ed25519KeyPair investor;
  late Ed25519KeyPair manager;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qirad_dashboard_test');
    store = await RecordStore.open(
      factory: databaseFactoryFfi,
      path: p.join(dir.path, 'records.db'),
    );
    investor = await generateEd25519KeyPair();
    manager = await generateEd25519KeyPair();
  });

  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  // The investor's own phone views the dashboard in these tests; the
  // writer and key are needed by the constructor but not exercised here.
  // Sync state defaults to "a session that has not synced", since most of
  // these tests are about the money figures and banners, not the sync
  // badge; the dedicated sync tests below pass their own values.
  Future<void> pumpDashboard(
    WidgetTester tester,
    String id, {
    bool lastSyncSucceeded = false,
    Map<String, int>? relayVector,
  }) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    await tester.pumpWidget(
      MaterialApp(
        theme: qiradLightTheme(),
        home: DashboardScreen(
          store: store,
          partnership: id,
          myKey: investor.publicKeyBase64Url,
          writer: RecordWriter.forTesting(
            keys: investor,
            partnership: id,
            store: store,
          ),
          syncing: false,
          onSyncNow: () async {},
          lastSyncSucceeded: lastSyncSucceeded,
          relayVector: relayVector,
        ),
      ),
    );
  }

  /// Signs a record for [keys] with the given chain position.
  Future<String> signed(
    Ed25519KeyPair keys, {
    required String partnership,
    required int seq,
    required String prevHash,
    required String type,
    String id = '',
    Map<String, dynamic> body = const {},
    String? refersTo,
  }) async {
    final unsigned = Record(
      v: 1,
      id: id.isEmpty ? const Uuid().v4() : id,
      partnership: partnership,
      author: keys.publicKeyBase64Url,
      seq: seq,
      prevHash: prevHash,
      type: type,
      body: body,
      refersTo: refersTo,
      note: '',
      time: '2026-10-05T09:00:00Z',
      sig: '',
    );
    final record = await signRecord(unsigned, keys);
    return canonicalJson(record.toJson());
  }

  /// The investor's create is saved by createPartnership. The manager then
  /// approves it, and the investor proposes a 50/50 ratio from 2026-09-01,
  /// which the manager approves. Returns the partnership id.
  Future<String> partnershipWithRatioChange() async {
    final id = await createPartnership(
      investorKeys: investor,
      managerKey: manager.publicKeyBase64Url,
      investorPercent: 60,
      store: store,
    );
    final createText = (await store.savedTexts(id)).single;
    final createHash = recordHash(
      jsonDecode(createText) as Map<String, dynamic>,
    );
    final zeros = '0' * 64;

    final approveCreate = await signed(
      manager,
      partnership: id,
      seq: 1,
      prevHash: zeros,
      type: 'approve',
      refersTo: id,
    );
    final approveCreateHash = recordHash(
      jsonDecode(approveCreate) as Map<String, dynamic>,
    );
    expect(
      await store.receive(approveCreate),
      ReceiveOutcome.accepted,
      reason: "approveCreate",
    );

    final proposal = await signed(
      investor,
      partnership: id,
      seq: 2,
      prevHash: createHash,
      type: 'ratio_proposal',
      body: {
        'ratio': {'investor': 50, 'manager': 50},
        'effectiveFrom': '2026-09-01',
      },
    );
    final proposalId =
        (jsonDecode(proposal) as Map<String, dynamic>)['id'] as String;
    expect(
      await store.receive(proposal),
      ReceiveOutcome.accepted,
      reason: "proposal",
    );

    final approveProposal = await signed(
      manager,
      partnership: id,
      seq: 2,
      prevHash: approveCreateHash,
      type: 'approve',
      refersTo: proposalId,
    );
    expect(
      await store.receive(approveProposal),
      ReceiveOutcome.accepted,
      reason: "approveProposal",
    );
    return id;
  }

  /// The investor's create is saved by createPartnership. The manager then
  /// rejects it. Returns the partnership id.
  Future<String> partnershipWithRejectedCreate() async {
    final id = await createPartnership(
      investorKeys: investor,
      managerKey: manager.publicKeyBase64Url,
      investorPercent: 60,
      store: store,
    );
    final reject = await signed(
      manager,
      partnership: id,
      seq: 1,
      prevHash: '0' * 64,
      type: 'reject',
      refersTo: id,
    );
    expect(
      await store.receive(reject),
      ReceiveOutcome.accepted,
      reason: 'reject',
    );
    return id;
  }

  testWidgets(
    'right after joining, before the create record has synced in, it does '
    'not crash',
    (tester) async {
      // This is addPartnership alone: the manager's join_code flow pins the
      // keys but has not received the investor's partnership_create record
      // yet. partnershipKeys is still null here (spec section 5, bootstrap
      // case) — this used to throw a null-check error on the very first
      // build after a join, before the screen's own sync could run.
      const id = 'joined-not-synced';
      await tester.runAsync(
        () => store.addPartnership(
          id,
          investorKey: investor.publicKeyBase64Url,
          managerKey: manager.publicKeyBase64Url,
        ),
      );

      await pumpDashboard(tester, id);

      expect(tester.takeException(), isNull);
      expect(find.text('Rs 0.00'), findsNWidgets(3));
    },
  );

  testWidgets('before the manager approves, it says to wait for approval', (
    tester,
  ) async {
    final id = await tester.runAsync(
      () => createPartnership(
        investorKeys: investor,
        managerKey: manager.publicKeyBase64Url,
        investorPercent: 60,
        store: store,
      ),
    );
    await pumpDashboard(tester, id!);

    expect(find.text('Rs 0.00'), findsNWidgets(3));
    expect(
      find.text('Waiting for the manager to approve the partnership.'),
      findsOneWidget,
    );
    expect(find.textContaining('Ratio:'), findsNothing);
    expect(find.textContaining('may not match the contract'), findsNothing);
  });

  testWidgets(
    'if the manager rejects the create, it says the partnership was declined',
    (tester) async {
      final id = await tester.runAsync(partnershipWithRejectedCreate);
      await pumpDashboard(tester, id!);

      expect(find.text('Rs 0.00'), findsNWidgets(3));
      expect(
        find.text('The manager declined this partnership.'),
        findsOneWidget,
      );
      expect(find.textContaining('Ratio:'), findsNothing);
    },
  );

  testWidgets('after a ratio change, it warns that the split may not match', (
    tester,
  ) async {
    final id = await tester.runAsync(partnershipWithRatioChange);
    await pumpDashboard(tester, id!);

    expect(find.text('Investor (50%)'), findsOneWidget);
    expect(find.text('Manager (50%)'), findsOneWidget);
    expect(
      find.text('Ratio: 50/50 (agreed to start 2026-09-01)'),
      findsOneWidget,
    );
    expect(find.textContaining('may not match the contract'), findsOneWidget);
  });

  testWidgets(
    'two different signed records at the investor\'s seq 2 name the investor, '
    'not accuse',
    (tester) async {
      final id = await tester.runAsync(() async {
        final partnershipId = await createPartnership(
          investorKeys: investor,
          managerKey: manager.publicKeyBase64Url,
          investorPercent: 60,
          store: store,
        );
        final createText = (await store.savedTexts(partnershipId)).single;
        final createHash = recordHash(
          jsonDecode(createText) as Map<String, dynamic>,
        );

        final first = await signed(
          investor,
          partnership: partnershipId,
          seq: 2,
          prevHash: createHash,
          type: 'invest',
          body: const {'amount': 10000},
        );
        expect(await store.receive(first), ReceiveOutcome.accepted);

        final second = await signed(
          investor,
          partnership: partnershipId,
          seq: 2,
          prevHash: createHash,
          type: 'invest',
          body: const {'amount': 20000},
        );
        expect(await store.receive(second), ReceiveOutcome.equivocating);

        return partnershipId;
      });
      await pumpDashboard(tester, id!);

      expect(
        find.textContaining(
          "Two different versions of the investor's record #2 were found",
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Please talk to your partner'), findsWidgets);
    },
  );

  testWidgets(
    'a record with the wrong prevHash names its author, not the whole app',
    (tester) async {
      final id = await tester.runAsync(() async {
        final partnershipId = await createPartnership(
          investorKeys: investor,
          managerKey: manager.publicKeyBase64Url,
          investorPercent: 60,
          store: store,
        );

        final badChain = await signed(
          investor,
          partnership: partnershipId,
          seq: 2,
          prevHash: 'a' * 64,
          type: 'invest',
          body: const {'amount': 10000},
        );
        expect(await store.receive(badChain), ReceiveOutcome.chainInvalid);

        return partnershipId;
      });
      await pumpDashboard(tester, id!);

      expect(
        find.textContaining("A record from the investor (#2) does not fit"),
        findsOneWidget,
      );
    },
  );

  testWidgets('shows Synced only when the last sync succeeded and caught up', (
    tester,
  ) async {
    final id = await tester.runAsync(
      () => createPartnership(
        investorKeys: investor,
        managerKey: manager.publicKeyBase64Url,
        investorPercent: 60,
        store: store,
      ),
    );

    // No sync attempt yet this session.
    await pumpDashboard(tester, id!);
    expect(find.text('NOT SYNCED'), findsOneWidget);

    // The attempt completed, and the relay already has everything this
    // phone has (the investor's own chain is just the create, seq 1).
    await pumpDashboard(
      tester,
      id,
      lastSyncSucceeded: true,
      relayVector: {investor.publicKeyBase64Url: 1},
    );
    expect(find.text('SYNCED'), findsOneWidget);

    // The attempt completed, but the relay holds a higher seq for the
    // investor than this phone does: still behind, so still not synced.
    await pumpDashboard(
      tester,
      id,
      lastSyncSucceeded: true,
      relayVector: {investor.publicKeyBase64Url: 2},
    );
    expect(find.text('NOT SYNCED'), findsOneWidget);
  });
}
