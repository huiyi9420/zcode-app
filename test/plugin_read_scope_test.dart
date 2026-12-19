import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_app/core/relay/relay_client.dart';
import 'package:zcode_app/data/models/workspace.dart';
import 'package:zcode_app/features/agent/screens/plugins_browser_page.dart';
import 'package:zcode_app/features/agent/tabs/plugins_tab.dart';
import 'package:zcode_app/providers/app_providers.dart';

typedef Reply = Future<Map<String, dynamic>>;
typedef Read = Reply Function(String path);

class _Relay extends Fake implements RelayClient {
  _Relay({required this.installed, required this.overview, this.catalog});
  final Read installed;
  final Read overview;
  final Read? catalog;
  final reads = <String>[];

  @override
  Reply listPlugins({
    required String workspacePath,
    String? workspaceIdentity,
  }) {
    reads.add('list:$workspacePath');
    return installed(workspacePath);
  }

  @override
  Reply getPluginsOverview({
    required String workspacePath,
    String? workspaceIdentity,
  }) {
    reads.add('overview:$workspacePath');
    return overview(workspacePath);
  }

  @override
  Reply getPluginReferenceCatalog({
    required String workspacePath,
    String? workspaceIdentity,
  }) {
    reads.add('catalog:$workspacePath');
    return catalog?.call(workspacePath) ?? Future.value({'plugins': []});
  }
}

Workspace _workspace(String host, [String path = '/project']) => Workspace(
  workspaceKey: path,
  workspaceIdentity: path,
  workspacePath: path,
  hostId: host,
  name: '测试',
);

Map<String, Object> _plugin(String name, {String id = 'tool'}) => {
  'id': id,
  'name': name,
  'marketplace': 'zcode-plugins-official',
};

void main() {
  final client = StateProvider<RelayClient?>((ref) => null);

  ProviderContainer setup(_Relay relay) {
    final container = ProviderContainer(
      overrides: [relayClientProvider.overrideWith((ref) => ref.watch(client))],
    );
    addTearDown(container.dispose);
    container.read(client.notifier).state = relay;
    container.read(selectedWorkspaceProvider.notifier).state = _workspace('A');
    return container;
  }

  Future<void> show(
    WidgetTester tester,
    ProviderContainer container,
    Widget page,
  ) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: page)),
    ),
  );

  testWidgets(
    'installed tab drops old workspace/read and keeps malformed overview fallback',
    (tester) async {
      final delayed = Completer<Map<String, dynamic>>();
      final relay = _Relay(
        installed: (path) async => {
          'plugins': [
            _plugin(
              path == '/project' ? 'Original Installed' : 'New Installed',
            ),
          ],
        },
        overview: (path) => path == '/project'
            ? delayed.future
            : Future.value({
                'capability': 'malformed',
                'installedPlugins': [
                  _plugin('Untrusted Overlay')
                    ..['displayName'] = 'Untrusted Overlay',
                ],
              }),
      );
      final container = setup(relay);
      await show(tester, container, const PluginsTab());
      expect(relay.reads, ['list:/project', 'overview:/project']);

      container.read(selectedWorkspaceProvider.notifier).state = _workspace(
        'A',
        '/other',
      );
      await tester.pumpAndSettle();
      expect(find.text('New Installed'), findsOneWidget);
      expect(find.text('Untrusted Overlay'), findsNothing);

      delayed.complete({
        'installedPlugins': [
          _plugin('Stale Overlay')..['displayName'] = 'Stale Overlay',
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('New Installed'), findsOneWidget);
      expect(find.text('Stale Overlay'), findsNothing);
      expect(find.text('Original Installed'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'market ignores delayed old host catalog even with same workspace path',
    (tester) async {
      final oldCatalog = Completer<Map<String, dynamic>>();
      final first = _Relay(
        installed: (_) async => {'plugins': []},
        overview: (_) async => {
          'capability': {'supported': false},
        },
        catalog: (_) => oldCatalog.future,
      );
      final second = _Relay(
        installed: (_) async => {'plugins': []},
        overview: (_) async => {
          'capability': {'supported': false},
          'availablePlugins': [_plugin('Unsupported Listing')],
        },
        catalog: (_) async => {
          'plugins': [
            _plugin('Malformed Listing')..['listing'] = 'broken',
            _plugin('Current Catalog'),
          ],
        },
      );
      final container = setup(first);
      await show(tester, container, const PluginsBrowserPage());
      await tester.pump();
      expect(first.reads, [
        'list:/project',
        'overview:/project',
        'catalog:/project',
      ]);

      container.read(client.notifier).state = second;
      container.read(selectedWorkspaceProvider.notifier).state = _workspace(
        'B',
      );
      await tester.pumpAndSettle();
      expect(find.text('Current Catalog'), findsWidgets);
      expect(find.text('Unsupported Listing'), findsNothing);
      expect(find.text('Malformed Listing'), findsNothing);

      oldCatalog.complete({
        'plugins': [_plugin('Stale Catalog')],
      });
      await tester.pumpAndSettle();
      expect(find.text('Current Catalog'), findsWidgets);
      expect(find.text('Stale Catalog'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
