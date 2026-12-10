import 'package:material_ui/material_ui.dart';
import 'package:mvi_dart/mvi_dart.dart';

import 'composer/composer_contract.dart';
import 'composer/composer_feature.dart';
import 'composer/composer_page.dart';
import 'data/photos.dart';
import 'data/posts.dart';

void main() => runApp(
  RootStore<ComposerState, ComposerAction, ComposerFeature>(
    initial: const ComposerState(),
    create: (featureContext) =>
        ComposerFeature(featureContext, picker: DemoPhotoPicker(), uploader: DemoPhotoUploader(), posts: DemoPosts()),
    builder: (context, composer) => MaterialApp(title: 'fp_mvi_dart example', home: ComposerPage(composer)),
  ),
);
