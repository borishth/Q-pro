import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/network/session.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/projects/models/project.dart';
import 'package:q_pro/features/projects/models/project_member.dart';
import 'package:q_pro/features/projects/presentation/project_overview_page.dart';
import 'package:q_pro/features/stages/models/hierarchy.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Serves an empty project tree and a scripted member list.
class FakeApi extends InfriveApi {
  FakeApi() : super(FrappeClient('http://fake.invalid/'));

  List<Map<String, dynamic>>? memberRows;

  @override
  Future<Hierarchy> getHierarchy(String project) async => Hierarchy.fromJson({
    'project': {'id': project},
    'nodes': [],
  });

  @override
  Future<List<ProjectMember>> listMembers(String project) async {
    final rows = memberRows;
    if (rows == null) throw NetworkException('offline');
    return [for (final r in rows) ProjectMember.fromJson(r)];
  }
}

Map<String, dynamic> member(String user, String name, {bool active = true}) => {
  'user': user,
  'full_name': name,
  'is_active': active ? 1 : 0,
};

void main() {
  late FakeApi api;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    api = FakeApi();
    infrive = api;
  });

  Future<void> open(WidgetTester tester) async {
    db = (await tester.runAsync(
      () => OutboxDatabase.openForTesting(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      ),
    ))!;
    OutboxDatabase.instance.setDatabaseForTesting(db);
    tester.view.physicalSize = const Size(1170, 4000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: ProjectOverviewPage(
          project: Project.fromJson({
            'name': 'PRJ-1',
            'project_name': 'University of Delhi',
            'project_code': 'UOD',
          }),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => db.close());
  }

  testWidgets('lists the members, active first, with who has left', (
    tester,
  ) async {
    api.memberRows = [
      member('old@site.com', 'Old Hand', active: false),
      member('rahul@site.com', 'Rahul Sharma'),
      member('john@gmail.com', 'John Mathew'),
    ];
    await open(tester);

    expect(find.text('MEMBERS'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('members'), findsOneWidget);
    expect(find.text('2 active'), findsOneWidget);
    expect(find.text('Rahul Sharma'), findsOneWidget);
    expect(find.text('john@gmail.com'), findsOneWidget);
    expect(find.text('LEFT'), findsOneWidget);
    // Active people come before the one who left.
    expect(
      tester.getTopLeft(find.text('John Mathew')).dy,
      lessThan(tester.getTopLeft(find.text('Old Hand')).dy),
    );
    await close(tester);
  });

  testWidgets('more than five shows the first five and a Show all', (
    tester,
  ) async {
    api.memberRows = [
      for (var i = 1; i <= 7; i++) member('u$i@site.com', 'Person $i'),
    ];
    await open(tester);

    expect(find.text('Person 5'), findsOneWidget);
    expect(find.text('Person 6'), findsNothing);
    await tester.tap(find.text('Show all 7'));
    await tester.pump();
    expect(find.text('Person 7'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a failed load offers Try again', (tester) async {
    api.memberRows = null;
    await open(tester);
    expect(find.text("Members didn't load."), findsOneWidget);
    await close(tester);
  });

  test('ProjectMember reads the backend row', () {
    final m = ProjectMember.fromJson({
      'user': 'john@gmail.com',
      'full_name': 'John Mathew',
      'status': 'Active',
    });
    expect(m.fullName, 'John Mathew');
    expect(m.isActive, isTrue);
    expect(
      ProjectMember.fromJson({'user': 'x', 'is_active': 0}).isActive,
      isFalse,
    );
  });
}
