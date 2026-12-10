import 'package:flutter_test/flutter_test.dart';
import 'package:fp_mvi_dart_example/composer/composer_contract.dart';
import 'package:fp_mvi_dart_example/composer/composer_feature.dart';
import 'package:fp_mvi_dart_example/data/photos.dart';
import 'package:fp_mvi_dart_example/data/posts.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart_test/mvi_dart_test.dart';

const pick = Duration(milliseconds: 300);
const step = Duration(milliseconds: 400);
const publish = Duration(milliseconds: 500);
final beachUrl = Uri.parse('https://example.com/photos/beach.jpg');

FeatureTester<ComposerState, ComposerAction, ComposerEffect, ComposerFeature> tester(
  FakeAsync fa, {
  ComposerState initial = const ComposerState(),
  DemoPhotoPicker? picker,
  DemoPhotoUploader? uploader,
  DemoPosts? posts,
}) => FeatureTester(
  fa,
  initial,
  (featureContext) => ComposerFeature(
    featureContext,
    picker: picker ?? DemoPhotoPicker(),
    uploader: uploader ?? DemoPhotoUploader(steps: 2),
    posts: posts ?? DemoPosts(),
  ),
);

void main() {
  group('attaching a photo', () {
    test(
      'picks, uploads with progress, and attaches',
      () => fakeAsync((fa) {
        final h = tester(fa);
        h.send(const ComposerAction.attachTapped());
        h.advance(pick);
        h.receive(
          const ComposerAction.uploadStarted('beach.jpg'),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 0)),
        );
        h.advance(step);
        h.receive(
          const ComposerAction.uploadProgressed(0.5),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 0.5)),
        );
        h.advance(step);
        h.receive(
          const ComposerAction.uploadProgressed(1),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 1)),
        );
        h.receive(
          ComposerAction.photoAttached('beach.jpg', beachUrl),
          (s) => s.copyWith(attachment: Attachment.attached('beach.jpg', beachUrl)),
        );
      }),
    );

    for (final (name, Either<PickError, Photo> picked, message) in [
      ('no photo access', const Left(PhotoAccessDenied()), 'Allow photo access in Settings'),
      ('a photo over 10 MB', const Right(Photo(name: 'huge.jpg', bytes: 20000000)), 'The photo is over 10 MB'),
    ]) {
      test(
        '$name: tells the user and starts no upload',
        () => fakeAsync((fa) {
          final h = tester(fa, picker: DemoPhotoPicker(result: picked));
          h.send(const ComposerAction.attachTapped());
          h.advance(pick);
          h.receive(ComposerAction.attachFailed(message));
          h.expectEffect(ComposerEffect.showMessage(message));
        }),
      );
    }

    test(
      'a failed upload tells the user and clears the photo',
      () => fakeAsync((fa) {
        final h = tester(fa, uploader: DemoPhotoUploader(steps: 1, fails: true));
        h.send(const ComposerAction.attachTapped());
        h.advance(pick);
        h.receive(
          const ComposerAction.uploadStarted('beach.jpg'),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 0)),
        );
        h.advance(step);
        h.receive(
          const ComposerAction.uploadProgressed(1),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 1)),
        );
        h.receive(const ComposerAction.attachFailed('Could not upload the photo'), (s) => const ComposerState());
        h.expectEffect(const ComposerEffect.showMessage('Could not upload the photo'));
      }),
    );

    test(
      'removing the photo while it uploads aborts the upload, and nothing arrives afterwards',
      () => fakeAsync((fa) {
        final uploader = DemoPhotoUploader(steps: 2);
        final h = tester(fa, uploader: uploader);
        h.send(const ComposerAction.attachTapped());
        h.advance(pick);
        h.receive(
          const ComposerAction.uploadStarted('beach.jpg'),
          (s) => s.copyWith(attachment: const Attachment.uploading('beach.jpg', 0)),
        );
        h.send(const ComposerAction.removePhotoTapped(), (s) => const ComposerState());
        h.advance(step * 2);
        expect(uploader.aborted, isTrue);
      }),
    );

    for (final (name, initial, picker) in [
      ('closing the picker', const ComposerState(), DemoPhotoPicker(result: const Left(PickCancelled()))),
      ('a tap while a photo uploads', const ComposerState(attachment: Attachment.uploading('beach.jpg', 0.5)), null),
      ('a tap with a photo attached', ComposerState(attachment: Attachment.attached('beach.jpg', beachUrl)), null),
    ]) {
      test(
        '$name sends nothing',
        () => fakeAsync((fa) {
          final h = tester(fa, initial: initial, picker: picker);
          h.send(const ComposerAction.attachTapped());
          h.advance(pick);
        }),
      );
    }
  });

  group('publishing', () {
    const draft = ComposerState(text: ' Hello ');

    test(
      'publishes the trimmed text with the photo, then clears the composer',
      () => fakeAsync((fa) {
        final posts = DemoPosts();
        final h = tester(
          fa,
          posts: posts,
          initial: draft.copyWith(attachment: Attachment.attached('beach.jpg', beachUrl)),
        );
        h.send(const ComposerAction.publishTapped(), (s) => s.copyWith(publishing: true));
        h.advance(publish);
        h.receive(const ComposerAction.published(), (s) => const ComposerState());
        h.expectEffect(const ComposerEffect.posted());
        expect(posts.published, [('Hello', beachUrl)]);
      }),
    );

    for (final (error, message) in [
      (const Offline(), 'You are offline'),
      (const SessionExpired(), 'Sign in again to post'),
      (const Rejected('Links are not allowed'), 'Links are not allowed'),
    ]) {
      test(
        '${error.runtimeType}: keeps the draft and tells the user',
        () => fakeAsync((fa) {
          final h = tester(
            fa,
            posts: DemoPosts(result: Left(error)),
            initial: draft,
          );
          h.send(const ComposerAction.publishTapped(), (s) => s.copyWith(publishing: true));
          h.advance(publish);
          h.receive(ComposerAction.publishFailed(message), (s) => s.copyWith(publishing: false));
          h.expectEffect(ComposerEffect.showMessage(message));
        }),
      );
    }

    test(
      'while publishing, the draft cannot change',
      () => fakeAsync((fa) {
        final h = tester(
          fa,
          initial: draft.copyWith(attachment: Attachment.attached('beach.jpg', beachUrl), publishing: true),
        );
        h.send(const ComposerAction.textChanged('Edited'));
        h.send(const ComposerAction.removePhotoTapped());
        h.send(const ComposerAction.attachTapped());
        h.advance(pick);
      }),
    );

    for (final (name, initial) in [
      ('blank text', const ComposerState(text: '  ')),
      ('a photo still uploading', draft.copyWith(attachment: const Attachment.uploading('beach.jpg', 0.5))),
      ('a publish in progress', draft.copyWith(publishing: true)),
    ]) {
      test(
        'is ignored with $name',
        () => fakeAsync((fa) {
          final h = tester(fa, initial: initial);
          h.send(const ComposerAction.publishTapped());
          h.advance(publish);
        }),
      );
    }
  });
}
