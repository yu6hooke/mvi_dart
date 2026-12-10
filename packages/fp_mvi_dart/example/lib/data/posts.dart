import 'package:fpdart/fpdart.dart' hide Task;

sealed class PublishError {
  const PublishError();
}

final class Offline extends PublishError {
  const Offline();
}

final class SessionExpired extends PublishError {
  const SessionExpired();
}

/// The server refused the post, with a reason to show the user.
final class Rejected extends PublishError {
  const Rejected(this.reason);
  final String reason;
}

abstract interface class Posts {
  TaskEither<PublishError, Unit> publish(String text, {Uri? photo});
}

/// Returns [result] after a short delay, and records what was published.
final class DemoPosts implements Posts {
  DemoPosts({this.result = const Right(unit)});
  final Either<PublishError, Unit> result;
  final List<(String, Uri?)> published = [];

  @override
  TaskEither<PublishError, Unit> publish(String text, {Uri? photo}) => TaskEither(() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (result.isRight()) published.add((text, photo));
    return result;
  });
}
