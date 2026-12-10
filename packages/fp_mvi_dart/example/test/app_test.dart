import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart_example/composer/composer_contract.dart';
import 'package:fp_mvi_dart_example/composer/composer_feature.dart';
import 'package:fp_mvi_dart_example/composer/composer_page.dart';
import 'package:fp_mvi_dart_example/data/photos.dart';
import 'package:fp_mvi_dart_example/data/posts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mvi_dart/mvi_dart.dart';

Future<DemoPosts> launch(WidgetTester t) async {
  final posts = DemoPosts();
  await t.pumpWidget(
    RootStore<ComposerState, ComposerAction, ComposerFeature>(
      initial: const ComposerState(),
      create: (featureContext) => ComposerFeature(
        featureContext,
        picker: DemoPhotoPicker(),
        uploader: DemoPhotoUploader(steps: 2),
        posts: posts,
      ),
      builder: (context, composer) => MaterialApp(home: ComposerPage(composer)),
    ),
  );
  return posts;
}

void main() {
  testWidgets('attaches a photo and posts it with the text', (t) async {
    final posts = await launch(t);
    await t.enterText(find.byKey(const Key('text')), 'Hello');
    await t.tap(find.byKey(const Key('attach')));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(t.widget<TextButton>(find.byKey(const Key('publish'))).onPressed, isNull);

    await t.pump(const Duration(milliseconds: 800));
    await t.pump();
    expect(find.text('beach.jpg'), findsOneWidget);

    await t.tap(find.byKey(const Key('publish')));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.text('Posted'), findsOneWidget);
    expect(find.text('beach.jpg'), findsNothing);
    expect(posts.published, [('Hello', Uri.parse('https://example.com/photos/beach.jpg'))]);
  });
}
