// Phase 3 of the offline plan: everything a site visit needs is on the
// phone before the signal goes, and the screens read it back offline.

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/network/session.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/sync/prefetch_service.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/home/presentation/home_project_analytics.dart';
import 'package:q_pro/features/projects/models/project.dart';
import 'package:q_pro/features/projects/presentation/form_status_ring_card.dart';
import 'package:q_pro/features/projects/presentation/project_overview_page.dart';
import 'package:q_pro/features/projects/project_forms.dart';
import 'package:q_pro/features/projects/project_forms_source.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Stands in for the Frappe server underneath the real [InfriveApi], so
/// the API's own caching is what gets tested. Every call is recorded.
class _Server extends FrappeClient {
  _Server() : super('http://fake.invalid/');

  final calls = <String>[];
  bool down = false;

  /// Version of each form definition the server currently has.
  final versions = {'F1': 1, 'F3': 2};

  @override
  Future<dynamic> call(
    String method, {
    Map<String, dynamic>? args,
    String httpMethod = 'POST',
  }) async {
    final m = method.replaceFirst('infrive_app.api.', '');
    final a = args ?? const {};
    calls.add(m == 'forms.get_form' ? '$m:${a['form']}' : m);
    if (down) throw NetworkException('No internet connection');
    return {'message': _answer(m, a)};
  }

  Object? _answer(String m, Map<String, dynamic> a) {
    Map<String, dynamic> form(String id, String status) => {
      'id': id,
      'title': 'Form $id',
      'status': status,
      'version': versions[id] ?? 1,
    };
    const view = {'view': true};
    const canFill = {
      'Form': view,
      'Form Submission': {'view': true, 'create': true},
    };
    switch (m) {
      case 'projects.list_projects':
        return [
          {'name': 'P1', 'project_name': 'Ring Road', 'project_code': 'RR'},
        ];
      case 'hierarchy.get_hierarchy':
        return {
          'project': {'id': a['project']},
          'nodes': [
            {
              'id': 'S1',
              'name': 'Block A',
              'permissions': view,
              'children': [
                {'id': 'S2', 'name': 'Level 1', 'permissions': view},
                {
                  'id': 'S3',
                  'name': 'No access',
                  'permissions': <String, dynamic>{},
                },
              ],
            },
            {
              'id': 'S4',
              'name': 'Heading only',
              'context_only': true,
              'permissions': view,
            },
          ],
        };
      case 'hierarchy.get_stage':
        return switch (a['stage']) {
          'S1' => {
            'id': 'S1',
            'name': 'Block A',
            'permissions': canFill,
            'forms': [form('F1', 'Active'), form('F2', 'Inactive')],
          },
          'S2' => {
            'id': 'S2',
            'name': 'Level 1',
            'permissions': canFill,
            'forms': [form('F1', 'Active'), form('F3', 'Active')],
          },
          _ => throw StateError('stage ${a['stage']} should not be loaded'),
        };
      case 'forms.get_form':
        return {
          'id': a['form'],
          'title': 'Form ${a['form']}',
          'version': versions[a['form']] ?? 1,
          'questions': [
            {
              'id': 'Q1',
              'type': 'text',
              'label': 'Linked pour',
              'required': true,
              'rule': 'link:F9',
              'unmodelled_hint': 'kept as sent',
            },
          ],
        };
      case 'forms.get_submissions':
        if (a['form'] == 'F1' && a['stage'] == 'S1') {
          return [
            {
              'name': 'SUB-1',
              'form': 'F1',
              'project': 'P1',
              'stage': 'S1',
              'status': 'Draft',
            },
          ];
        }
        if (a['form'] == 'F9') {
          return [
            {'name': 'POUR-7', 'form': 'F9', 'status': 'Approved'},
          ];
        }
        return [];
      case 'projects.list_members':
        return [
          {'user': 'ravi@site.com', 'full_name': 'Ravi Kumar', 'is_active': 1},
        ];
    }
    throw StateError('unexpected call $m');
  }
}

final _project = Project.fromJson({
  'name': 'P1',
  'project_name': 'Ring Road',
  'project_code': 'RR',
});

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _Server server;
  late InfriveApi api;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    OutboxDatabase.instance.setDatabaseForTesting(db);
    isOnline.value = true;
    server = _Server();
    api = InfriveApi(server);
    PrefetchService.resetForTesting();
    PrefetchService.init(api);
  });

  tearDown(() async {
    isOnline.value = true;
    OutboxDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  group('the offline download', () {
    test('saves every form the user can fill, and only those', () async {
      await PrefetchService.instance.run();

      final fetched = server.calls.where((c) => c.startsWith('forms.get_form'));
      expect(fetched.toSet(), {
        'forms.get_form:F1',
        'forms.get_form:F3',
      }, reason: 'F2 is inactive; S3 has no access; S4 is a heading');
      expect(await api.cachedFormJson('F1'), isNotNull);
      expect(await api.cachedFormJson('F2'), isNull);
      expect(PrefetchService.instance.state.value.forms, 2);
      expect(PrefetchService.instance.state.value.running, isFalse);
    });

    test("keeps the server's form definition whole", () async {
      await PrefetchService.instance.run();

      final json = await api.cachedFormJson('F1');
      final q = (json!['questions'] as List).single as Map;
      expect(
        q['unmodelled_hint'],
        'kept as sent',
        reason: 'fields the app does not model yet must survive offline',
      );
      expect(q['rule'], 'link:F9');
    });

    test('saves what the forms list and the link picker read back', () async {
      await PrefetchService.instance.run();

      final latest = await api.cachedSubmissions(
        project: 'P1',
        form: 'F1',
        stage: 'S1',
        limit: 1,
      );
      expect(latest!.single.name, 'SUB-1');
      final linkable = await api.cachedSubmissions(
        form: 'F9',
        limit: PrefetchService.linkRows,
      );
      expect(linkable!.single.name, 'POUR-7');
    });

    test('fetches a form again only when its version changes', () async {
      await PrefetchService.instance.run();
      server.calls.clear();

      await PrefetchService.instance.run();
      expect(
        server.calls.where((c) => c.startsWith('forms.get_form')),
        isEmpty,
      );

      server.versions['F3'] = 3;
      server.calls.clear();
      await PrefetchService.instance.run();
      expect(server.calls.where((c) => c.startsWith('forms.get_form')), [
        'forms.get_form:F3',
      ]);
    });

    test('does nothing offline', () async {
      isOnline.value = false;
      await PrefetchService.instance.run();
      expect(server.calls, isEmpty);
    });

    test('a lost connection mid-way is reported, not thrown', () async {
      server.down = true;
      await PrefetchService.instance.run();
      final st = PrefetchService.instance.state.value;
      expect(st.running, isFalse);
      expect(st.error, isNotNull);
      expect(st.lastRun, isNull);
    });
  });

  group('the project forms list', () {
    test('comes entirely from the phone when offline', () async {
      await PrefetchService.instance.run();
      isOnline.value = false;
      server.calls.clear();

      final load = await loadProjectForms(_project, api: api);

      expect(server.calls, isEmpty, reason: 'offline, nothing is tried');
      expect(load.fromCache, isTrue);
      expect(
        [for (final e in load.entries) e.key],
        ['S1::F1', 'S2::F1', 'S2::F3'],
      );
      final draft = load.entries.firstWhere((e) => e.key == 'S1::F1');
      expect(
        draft.listStatus,
        FormListStatus.inProgress,
        reason: 'its saved latest submission is a Draft',
      );
    });

    test(
      'falls back to the saved copy when the server cannot be reached',
      () async {
        await PrefetchService.instance.run();
        server.down = true;

        final load = await loadProjectForms(_project, api: api);

        expect(load.fromCache, isTrue);
        expect(load.entries, hasLength(3));
      },
    );

    test(
      'a stage never saved is left out rather than failing it all',
      () async {
        await api.getHierarchy('P1');
        await api.getStage('S1'); // S2 never opened or downloaded
        isOnline.value = false;

        final load = await loadProjectForms(_project, api: api);

        expect([for (final e in load.entries) e.key], ['S1::F1']);
      },
    );

    test('nothing saved at all reads as offline', () async {
      isOnline.value = false;
      expect(
        () => loadProjectForms(_project, api: api),
        throwsA(isA<NetworkException>()),
      );
    });
  });

  test(
    'a one-row lookup and a 50-row list no longer share a cache entry',
    () async {
      await api.getSubmissions(form: 'F9', limit: 50);
      await api.getSubmissions(form: 'F9', limit: 1);

      expect(await api.cachedSubmissions(form: 'F9', limit: 50), hasLength(1));
      expect(await api.cachedSubmissions(form: 'F9', limit: 1), hasLength(1));
      expect(
        await api.cachedSubmissions(form: 'F9'),
        isNull,
        reason: 'a page size never fetched is not passed off as another',
      );
    },
  );

  group('home analytics', () {
    Future<void> pumpAnalytics(
      WidgetTester tester,
      ProjectFormsLoader loader,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: HomeProjectAnalytics(
                projects: [_project],
                loadForms: loader,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('says when it is showing saved data', (tester) async {
      await pumpAnalytics(
        tester,
        (p) async => (entries: const <ProjectFormEntry>[], fromCache: true),
      );
      expect(find.text('Saved from your last visit'), findsOneWidget);
    });

    testWidgets('reloads by itself when the phone comes back online', (
      tester,
    ) async {
      isOnline.value = false;
      var loads = 0;
      await pumpAnalytics(tester, (p) async {
        loads++;
        return (
          entries: const <ProjectFormEntry>[],
          fromCache: !isOnline.value,
        );
      });
      expect(loads, 1);

      isOnline.value = true;
      await tester.pump(const Duration(milliseconds: 100));

      expect(loads, 2);
      expect(find.text('Saved from your last visit'), findsNothing);
    });
  });

  testWidgets('project overview shows saved counts and members offline', (
    tester,
  ) async {
    infrive = api;
    await tester.runAsync(() async {
      await PrefetchService.instance.run();
      await api.listMembers('P1');
    });
    isOnline.value = false;
    server.calls.clear();

    tester.view.physicalSize = const Size(1170, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: ProjectOverviewPage(project: _project),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(server.calls, isEmpty);
    expect(
      find.text('Saved from your last visit — pull to refresh.'),
      findsOneWidget,
    );
    expect(find.text('Ravi Kumar'), findsOneWidget);

    // No saved role (not a superadmin): the ring is hidden, the Forms
    // card still shows.
    expect(find.byType(FormStatusRingCard), findsNothing);
    expect(find.text('OVERVIEW'), findsNothing);
    expect(find.text('Forms'), findsOneWidget);

    // A superadmin sees it.
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => OutboxDatabase.instance.cachePut('me', {
        'user': 'admin@example.com',
        'full_name': 'Admin',
        'is_superadmin': true,
        'is_project_admin': false,
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: ProjectOverviewPage(project: _project),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(FormStatusRingCard), findsOneWidget);
    expect(find.text('OVERVIEW'), findsOneWidget);
    expect(server.calls, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
