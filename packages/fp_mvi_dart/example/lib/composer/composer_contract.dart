import 'package:freezed_annotation/freezed_annotation.dart';

part 'composer_contract.freezed.dart';

@freezed
sealed class Attachment with _$Attachment {
  const factory Attachment.none() = NoPhoto;
  const factory Attachment.uploading(String name, double sent) = Uploading;
  const factory Attachment.attached(String name, Uri url) = Attached;
}

@freezed
abstract class ComposerState with _$ComposerState {
  const ComposerState._();
  const factory ComposerState({
    @Default('') String text,
    @Default(Attachment.none()) Attachment attachment,
    @Default(false) bool publishing,
  }) = _ComposerState;

  /// The text that gets posted.
  String get postText => text.trim();

  /// The draft can be changed until it is published.
  bool get editable => !publishing;

  bool get canAttach => editable && attachment is NoPhoto;

  bool get canPublish => editable && postText.isNotEmpty && attachment is! Uploading;

  Uri? get photoUrl => switch (attachment) {
    Attached(:final url) => url,
    _ => null,
  };
}

@freezed
sealed class ComposerAction with _$ComposerAction {
  const factory ComposerAction.textChanged(String text) = TextChanged;
  const factory ComposerAction.attachTapped() = AttachTapped;
  const factory ComposerAction.uploadStarted(String name) = UploadStarted;
  const factory ComposerAction.uploadProgressed(double sent) = UploadProgressed;
  const factory ComposerAction.photoAttached(String name, Uri url) = PhotoAttached;
  const factory ComposerAction.attachFailed(String message) = AttachFailed;
  const factory ComposerAction.removePhotoTapped() = RemovePhotoTapped;
  const factory ComposerAction.publishTapped() = PublishTapped;
  const factory ComposerAction.published() = Published;
  const factory ComposerAction.publishFailed(String message) = PublishFailed;
}

@freezed
sealed class ComposerEffect with _$ComposerEffect {
  const factory ComposerEffect.showMessage(String message) = ShowMessage;
  const factory ComposerEffect.posted() = Posted;
}
