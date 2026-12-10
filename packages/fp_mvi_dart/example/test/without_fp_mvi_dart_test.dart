import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart_example/composer/composer_contract.dart';
import 'package:fp_mvi_dart_example/composer/composer_feature.dart';
import 'package:fp_mvi_dart_example/data/photos.dart';
import 'package:fp_mvi_dart_example/data/posts.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';
import 'package:mvi_dart_test/mvi_dart_test.dart';

/// The attach flow of [ComposerFeature], written with a plain mvi_dart `run` for the README's comparison.
/// The tests below check that it sends the same actions as the feature.
Task<ComposerAction> attachWithoutFpMviDart(PhotoPicker picker, PhotoUploader uploader) => (life) {
  final out = StreamController<ComposerAction>();
  out.onListen = () async {
    try {
      final Photo photo;
      switch (await life.guard(picker.pick().run())) {
        case Left(value: PickCancelled()):
          return;
        case Left(value: PhotoAccessDenied()):
          out.add(const ComposerAction.attachFailed('Allow photo access in Settings'));
          return;
        case Right(:final value):
          photo = value;
      }
      if (photo.bytes > ComposerFeature.maxBytes) {
        out.add(const ComposerAction.attachFailed('The photo is over 10 MB'));
        return;
      }
      out.add(ComposerAction.uploadStarted(photo.name));
      final cancel = CancelToken();
      life.onCancel(cancel.cancel);
      final uploaded = await life.guard(
        uploader
            .upload(
              photo,
              cancel: cancel,
              onProgress: (sent) {
                if (!out.isClosed) out.add(ComposerAction.uploadProgressed(sent));
              },
            )
            .run(),
      );
      out.add(switch (uploaded) {
        Left() => const ComposerAction.attachFailed('Could not upload the photo'),
        Right(value: final url) => ComposerAction.photoAttached(photo.name, url),
      });
    } on Cancelled {
      // Cancelled while waiting: send nothing more.
    } catch (error, trace) {
      out.addError(error, trace);
    } finally {
      await out.close();
    }
  };
  return out.stream;
};

/// Runs only the attach flow, the plain way.
final class PlainAttach extends Feature<ComposerState, ComposerAction, ComposerEffect> {
  PlainAttach(super.featureContext, {required this.picker, required this.uploader});
  final PhotoPicker picker;
  final PhotoUploader uploader;

  @override
  void onReceive(ComposerAction action) {
    switch (action) {
      case AttachTapped():
        run(id: #photo, attachWithoutFpMviDart(picker, uploader));
      case RemovePhotoTapped():
        cancel(#photo);
      default:
        break;
    }
  }
}

typedef Create = Feature<ComposerState, ComposerAction, ComposerEffect> Function(
  FeatureContext<ComposerState, ComposerAction> featureContext,
  PhotoPicker picker,
  PhotoUploader uploader,
);

/// Taps "Add photo", optionally removes the photo after [removeAfter], and returns what the tasks sent.
List<ComposerAction> attach(
  Create create,
  DemoPhotoPicker picker,
  DemoPhotoUploader uploader, {
  Duration? removeAfter,
}) => fakeAsync((fa) {
  final sent = <ComposerAction>[];
  final feature = create(
    FeatureContext.detached(RootCell(const ComposerState()), onTaskAction: sent.add),
    picker,
    uploader,
  );
  feature.send(const ComposerAction.attachTapped());
  if (removeAfter != null) {
    fa.elapse(removeAfter);
    feature.send(const ComposerAction.removePhotoTapped());
  }
  fa.elapse(const Duration(seconds: 5));
  feature.dispose();
  return sent;
});

void main() {
  for (final (name, picker, uploader, removeAfter) in [
    ('success', DemoPhotoPicker.new, () => DemoPhotoUploader(steps: 2), null),
    ('picker closed', () => DemoPhotoPicker(result: const Left(PickCancelled())), DemoPhotoUploader.new, null),
    ('no photo access', () => DemoPhotoPicker(result: const Left(PhotoAccessDenied())), DemoPhotoUploader.new, null),
    (
      'photo too large',
      () => DemoPhotoPicker(result: const Right(Photo(name: 'huge.jpg', bytes: 20000000))),
      DemoPhotoUploader.new,
      null,
    ),
    ('upload failed', DemoPhotoPicker.new, () => DemoPhotoUploader(steps: 2, fails: true), null),
    (
      'removed while uploading',
      DemoPhotoPicker.new,
      () => DemoPhotoUploader(steps: 2),
      const Duration(milliseconds: 500),
    ),
  ]) {
    test('$name: the plain run sends the same actions as ComposerFeature', () {
      final plainUploader = uploader();
      final plain = attach(
        (featureContext, picker, uploader) => PlainAttach(featureContext, picker: picker, uploader: uploader),
        picker(),
        plainUploader,
        removeAfter: removeAfter,
      );
      final featureUploader = uploader();
      final feature = attach(
        (featureContext, picker, uploader) =>
            ComposerFeature(featureContext, picker: picker, uploader: uploader, posts: _NoPosts()),
        picker(),
        featureUploader,
        removeAfter: removeAfter,
      );
      expect(plain, feature);
      expect(plainUploader.aborted, featureUploader.aborted);
    });
  }
}

final class _NoPosts implements Posts {
  @override
  Never publish(String text, {Uri? photo}) => throw UnimplementedError();
}
