# fp_mvi_dart

Write each action of an [mvi_dart](../../README.md) feature as one straight-line task over fpdart's `TaskEither`: steps that can fail, progress, and cancellation, without nesting.

- **The happy path, top to bottom.** `await useCase.bind(scope)` returns the Right. A Left ends the task and is sent as its action.
- **Failures checked at compile time.** A Left that is not the feature's action type (or narrower) does not compile, so every failure gets mapped.
- **Cancellation that never cuts work in half.** After a cancel, nothing new starts and nothing is sent. `finally` and `onCancel` run, and a use case that already started runs to its end.
- **No code generation.**

A use case here is anything that returns a `TaskEither<Failure, Value>`.

## Before and after

From the [example](example): attaching a photo to a post. Pick a photo (closing the picker sends nothing), check its size, upload it with progress, and abort the upload when the user removes the photo.

With fp_mvi_dart, in `onReceive`:

```dart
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
```

<details>
<summary>The same flow with a plain <code>run</code></summary>

```dart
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
```

</details>

The plain version switches on every result and returns early, cannot `yield` from the progress callback and so builds its own stream, and has to catch `Cancelled` and close the stream itself. [`without_fp_mvi_dart_test.dart`](example/test/without_fp_mvi_dart_test.dart) checks that both send the same actions.

## Setup

Add `fp_mvi_dart` and fpdart 1.2+ next to `mvi_dart`, with the same commit hash (see [Installation](../../README.md#installation)). Import fpdart with `hide Task`, since mvi_dart has its own `Task`. Then mix `RaisingRun` into the feature:

```dart
final class ComposerFeature extends Feature<ComposerState, ComposerAction, ComposerEffect>
    with RaisingRun<ComposerState, ComposerAction, ComposerEffect> {
```

`Feature` is a `base` class, so a feature that mixes this in has to be `base`, `final`, or `sealed`.

## What to write

| Need | Write |
|---|---|
| Run a use case and keep its value | `final value = await useCase.mapLeft(toAction).bind(scope);` |
| A failure the user should not hear about | Map it to `null`: a null Left ends the task and sends nothing. |
| End with an action | `return action;` on success, `scope.raise(action)` anywhere |
| End unless something holds | `scope.ensure(condition, () => action)`, `scope.ensureNotNull(value, () => action)` |
| Send progress before the end | `scope.send(action)` |
| Wait for a plain Future | `await scope.wait(() => future)` |
| Wait for a while | `await scope.delay(duration)` |
| Stop work that can be stopped | `scope.onCancel(token.cancel)` |
| Stop inside a long synchronous loop | `scope.ensureActive()` |
| One use case and nothing else | `run(useCase.map(toAction).mapLeft(toAction).toTask())` |

The task is an ordinary mvi_dart task. A new run with the same `id`, `cancel(id)`, and disposing the feature cancel it.

## Rules

- **Wait only through the scope.** `bind`, `wait`, and `delay` are where a cancelled task stops. A plain `await` is not, so the code up to the next scope call still runs after a cancel. Keep IO in use cases.
- **Do not swallow the stop signal.** `on Exception catch` lets it pass, and so does `on Error catch` except around a parallel `.wait` (see [DESIGN.md](DESIGN.md)). A catch-all (`catch (_)`, `on Object`) followed by a normal return fails the task with `RaiseSwallowedError`.
- **Return failures as Lefts; do not throw.** A use case that throws fails the task: mvi_dart reports the error and nothing is sent, so in-progress state stays as it was. Wrap code that throws with `TaskEither.tryCatch` where the use case is built.
- **A started use case is abandoned, not stopped.** Its late result is dropped. If it can be stopped, register that with `scope.onCancel`.
- **Use a scope only inside its own block.** Anywhere else it throws `RaiseLeakedError`, except `send`, which is dropped once the block has ended.
- **Reset in-progress state in the reducer that cancels the task or starts its replacement.** A cancelled task sends nothing more, as with any mvi_dart task.

## Design

[DESIGN.md](DESIGN.md) lists every guarantee with the test that pins it, the limits, and the alternatives that were rejected.
