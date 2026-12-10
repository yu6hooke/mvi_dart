import 'package:fpdart/fpdart.dart' hide Task;

final class Photo {
  const Photo({required this.name, required this.bytes});
  final String name;
  final int bytes;
}

sealed class PickError {
  const PickError();
}

/// The user closed the picker without choosing a photo.
final class PickCancelled extends PickError {
  const PickCancelled();
}

final class PhotoAccessDenied extends PickError {
  const PhotoAccessDenied();
}

final class UploadFailed {
  const UploadFailed(this.cause);
  final Object cause;
}

/// Stops an upload that has started, like the cancel token of an HTTP client.
final class CancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

abstract interface class PhotoPicker {
  TaskEither<PickError, Photo> pick();
}

abstract interface class PhotoUploader {
  /// Reports the uploaded fraction, from 0 to 1, through [onProgress]. Stops early once [cancel] is cancelled.
  TaskEither<UploadFailed, Uri> upload(
    Photo photo, {
    required CancelToken cancel,
    required void Function(double sent) onProgress,
  });
}

/// Returns [result] after a short delay, as if the user picked a photo.
final class DemoPhotoPicker implements PhotoPicker {
  DemoPhotoPicker({this.result = const Right(Photo(name: 'beach.jpg', bytes: 2400000))});
  final Either<PickError, Photo> result;

  @override
  TaskEither<PickError, Photo> pick() => TaskEither(() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return result;
  });
}

/// Uploads in [steps] steps of [step] each. [aborted] tells whether a cancel stopped it.
final class DemoPhotoUploader implements PhotoUploader {
  DemoPhotoUploader({this.steps = 5, this.step = const Duration(milliseconds: 400), this.fails = false});
  final int steps;
  final Duration step;
  final bool fails;
  bool aborted = false;

  @override
  TaskEither<UploadFailed, Uri> upload(
    Photo photo, {
    required CancelToken cancel,
    required void Function(double sent) onProgress,
  }) => TaskEither(() async {
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(step);
      if (cancel.isCancelled) {
        aborted = true;
        return const Left(UploadFailed('cancelled'));
      }
      onProgress(i / steps);
    }
    if (fails) return const Left(UploadFailed('network'));
    return Right(Uri.parse('https://example.com/photos/${photo.name}'));
  });
}
