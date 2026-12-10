import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:mvi_dart/mvi_dart.dart';

import '../data/photos.dart';
import '../data/posts.dart';
import 'composer_contract.dart';

final class ComposerFeature extends Feature<ComposerState, ComposerAction, ComposerEffect>
    with RaisingRun<ComposerState, ComposerAction, ComposerEffect> {
  ComposerFeature(super.featureContext, {required this.picker, required this.uploader, required this.posts});

  final PhotoPicker picker;
  final PhotoUploader uploader;
  final Posts posts;

  static const maxBytes = 10 * 1000 * 1000;

  @override
  void onReceive(ComposerAction action) {
    switch (action) {
      case TextChanged() || AttachTapped() || RemovePhotoTapped() when !uiState.editable:
        return;

      case TextChanged(:final text):
        uiState = uiState.copyWith(text: text);

      case AttachTapped() when !uiState.canAttach:
        return;

      case AttachTapped():
        runRaising(id: #photo, (scope) async {
          final photo = await picker
              .pick()
              .mapLeft(
                (error) => switch (error) {
                  PickCancelled() => null,
                  PhotoAccessDenied() => const ComposerAction.attachFailed('Allow photo access in Settings'),
                },
              )
              .bind(scope);
          scope.ensure(photo.bytes <= maxBytes, () => const ComposerAction.attachFailed('The photo is over 10 MB'));
          scope.send(ComposerAction.uploadStarted(photo.name));
          final cancel = CancelToken();
          scope.onCancel(cancel.cancel);
          final url = await uploader
              .upload(photo, cancel: cancel, onProgress: (sent) => scope.send(ComposerAction.uploadProgressed(sent)))
              .mapLeft((_) => const ComposerAction.attachFailed('Could not upload the photo'))
              .bind(scope);
          return ComposerAction.photoAttached(photo.name, url);
        });

      case UploadStarted(:final name):
        uiState = uiState.copyWith(attachment: Attachment.uploading(name, 0));

      case UploadProgressed(:final sent):
        if (uiState.attachment case Uploading(:final name)) {
          uiState = uiState.copyWith(attachment: Attachment.uploading(name, sent));
        }

      case PhotoAttached(:final name, :final url):
        uiState = uiState.copyWith(attachment: Attachment.attached(name, url));

      case AttachFailed(:final message):
        uiState = uiState.copyWith(attachment: const Attachment.none());
        emit(ComposerEffect.showMessage(message));

      case RemovePhotoTapped():
        // A cancelled task sends nothing more, so the reducer that cancels it also resets the state.
        cancel(#photo);
        uiState = uiState.copyWith(attachment: const Attachment.none());

      case PublishTapped() when !uiState.canPublish:
        return;

      case PublishTapped():
        uiState = uiState.copyWith(publishing: true);
        run(
          id: #publish,
          posts
              .publish(uiState.postText, photo: uiState.photoUrl)
              .map((_) => const ComposerAction.published())
              .mapLeft(
                (error) => switch (error) {
                  Offline() => const ComposerAction.publishFailed('You are offline'),
                  SessionExpired() => const ComposerAction.publishFailed('Sign in again to post'),
                  Rejected(:final reason) => ComposerAction.publishFailed(reason),
                },
              )
              .toTask(),
        );

      case Published():
        uiState = const ComposerState();
        emit(const ComposerEffect.posted());

      case PublishFailed(:final message):
        uiState = uiState.copyWith(publishing: false);
        emit(ComposerEffect.showMessage(message));
    }
  }
}
