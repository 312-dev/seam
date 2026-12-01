import 'package:fluffychat/utils/matrix_link_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a matrix.to link pushed by Android does not leave the page '
      'the app opened it on', (tester) async {
    // The app's root route sends on to the chat list.
    late final GoRouter router;
    router = GoRouter(
      initialLocation: '/rooms',
      redirect: (context, state) => matrixToPushedLocation(
        state.uri,
        current: router.routerDelegate.currentConfiguration.isEmpty
            ? null
            : router.routerDelegate.currentConfiguration.uri,
      ),
      routes: [
        GoRoute(path: '/', redirect: (_, _) => '/rooms'),
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const Text('list'),
          routes: [GoRoute(path: ':id', builder: (_, _) => const Text('chat'))],
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    router.go('/rooms/abc');
    await tester.pumpAndSettle();
    expect(find.text('chat'), findsOneWidget);

    // What Flutter's Android embedding sends for the VIEW intent.
    final message = const JSONMethodCodec().encodeMethodCall(
      const MethodCall('pushRouteInformation', <String, dynamic>{
        'location':
            'https://matrix.to/#/!riGcyRPPlKFYoQekMq:d.graysons.network',
      }),
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/rooms/abc');
  });

  test('only matrix.to locations are held', () {
    expect(
      matrixToPushedLocation(
        Uri.parse('https://matrix.to/#/!a:b'),
        current: null,
      ),
      '/',
    );
    expect(
      matrixToPushedLocation(
        Uri.parse('https://matrix.to/#/!a:b'),
        current: Uri.parse('/rooms/x?event=1'),
      ),
      '/rooms/x?event=1',
    );
    expect(
      matrixToPushedLocation(Uri.parse('/rooms/x'), current: null),
      isNull,
    );
  });
}
