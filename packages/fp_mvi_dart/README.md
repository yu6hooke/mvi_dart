# fp_mvi_dart

fpdart for [mvi_dart](../../README.md): write a task as its happy path over `TaskEither`s.

- **Short-circuit on the first failure.** `await useCase.bind(scope)` returns the Right. A Left ends the block, and the task emits it as its action.
- **Checked at compile time.** A Left that is not the feature's action (or narrower) does not compile.
- **Stops when cancelled, without cutting work in half.** After a cancel, no new use case starts and no action is emitted. `finally` runs, and a use case that already started runs to its end.
- **No code generation, no lints.** Actions can be plain sealed classes. freezed works too, but nothing needs it.

It depends on `fpdart` and `mvi_dart`, and it follows mvi_dart's model: `run(task, id:)`, `Lifetime`, and `FeatureTester` stay as they are.

## Quick start

```dart
import 'package:fp_mvi_dart/fp_mvi_dart.dart';
import 'package:fpdart/fpdart.dart' hide Task;
import 'package:mvi_dart/mvi_dart.dart';

sealed class OpenAction {
  const OpenAction();
}

final class OpenTapped extends OpenAction {
  const OpenTapped();
}

final class Loading extends OpenAction {
  const Loading();
}

final class Opened extends OpenAction {
  const Opened(this.name, this.count);
  final String name;
  final int count;
}

final class OpenFailed extends OpenAction {
  const OpenFailed(this.message);
  final String message;
}

sealed class PickError {
  const PickError();
}

final class PickCancelled extends PickError {
  const PickCancelled();
}

final class PickFailed extends PickError {
  const PickFailed(this.cause);
  final Object cause;
}

abstract interface class Files {
  TaskEither<PickError, String> pick();
  TaskEither<Object, int> count(String folder);
}

// A feature that mixes in RaisingRun has to be base, final or sealed (Feature is a base class).
final class OpenFeature extends Feature<String, OpenAction, Never> with RaisingRun<String, OpenAction, Never> {
  OpenFeature(super.featureContext, this._files);
  final Files _files;

  @override
  void onReceive(OpenAction action) {
    switch (action) {
      case OpenTapped():
        runRaising(id: #open, (scope) async {
          final folder = await _files
              .pick()
              .mapLeft(
                (error) => switch (error) {
                  PickCancelled() => null, // a null Left ends the block and emits nothing
                  PickFailed(:final cause) => OpenFailed('$cause'),
                },
              )
              .bind(scope);
          scope.send(const Loading());
          final count = await _files.count(folder).mapLeft((error) => OpenFailed('$error')).bind(scope);
          scope.ensure(count > 0, () => const OpenFailed('empty folder'));
          return Opened(folder, count);
        });
      case Loading():
        uiState = 'loading';
      case Opened(:final name, :final count):
        uiState = '$name: $count';
      case OpenFailed(:final message):
        uiState = message;
    }
  }
}
```

A second `OpenTapped` re-runs `#open`. The old block stops at its next wait, and only the new one emits.

## API

| | |
|---|---|
| `runRaising(block, id:)` | `run(raising(block), id: id)`, from the mixin `RaisingRun`. The fixed form for a task of several steps: it takes nothing but a block over the scope, so a feature does not hand `run` a hand-written task (an `async*` body whose waits are not stop points). The block comes first so that `dart format` keeps `runRaising(id: #x, (scope) async {` on one line. |
| `raising(block)` | The `Task<A>` itself. It emits each `scope.send(...)` in order, then the action the block returned or raised. A null emits nothing. |
| `await useCase.bind(scope)` | Runs the TaskEither. It returns the Right, or ends the block with the Left. |
| `scope.raise(action)` | Ends the block with `action` (null: emit nothing). The return type is `Never`, so `if (x == null) scope.raise(...)` promotes `x`. |
| `scope.ensure(cond, () => action)` / `scope.ensureNotNull(value, () => action)` | Raise unless the condition holds or the value is non-null. |
| `scope.send(action)` | Emits a progress action before the last one. |
| `await scope.wait(() => future)` | Waits for work that is not a TaskEither. It takes a function, so nothing starts once the block is stopping. |
| `await scope.delay(duration)` | Waits for `duration`. A cancel ends the wait at once and cancels the timer. |
| `scope.ensureActive()` | Throws the stop signal if the task was cancelled. |
| `scope.onCancel(callback)` | Runs `callback` when the task is cancelled, for work that can be stopped. |
| `useCase.toTask()` | A one-step task from a `TaskEither<A?, A>`. It emits the Right or the Left (a null Left emits nothing). |

## Guarantees

Every row is pinned by a test, and the tests fail when the implementation is broken in the way the row rules out.

| Guarantee | How | Test |
|---|---|---|
| A Left wider than the scope's action, or unrelated to it, does not compile. Narrower, nullable, `Null` and `Never` Lefts do. | `TaskRaise<A>` is `TaskRaiseScope<A, void Function(A?)>`, and `bind` asks for `TaskRaiseScope<Object, void Function(L)>`. Function parameters are contravariant, so the check is `L <: A?`. | `static_typing_test.dart` (runs `dart analyze` on a probe), `bind_test.dart` |
| A scope can't be widened, created, implemented or extended outside the package. | The same marker. `final class` with a private constructor. | `static_typing_test.dart` |
| A cancel ends a pending `bind` / `wait` / `delay` at once. Nothing after it runs, and `finally` and `onCancel` run. | Each wait goes through `Lifetime.guard`. The block is unwound by a private stop signal. | `cancellation_test.dart`, `real_time_test.dart` |
| After a cancel or a raise, no new use case or `wait` work starts, and no action is emitted. | Every scope operation checks the state before it starts anything. | same |
| A use case that has started is never cut half-way. | Nothing is stopped from outside. A cancel only drops the result. | same |
| A raise is not caught by `on Exception catch`, nor by `on Error catch` around a single wait. | The stop signal is neither an `Exception` nor an `Error`. Around a record's or an Iterable's `.wait`, `on Error catch` does catch it, because `ParallelWaitError` is an `Error`; that is then a swallowed raise (next row). | `raising_test.dart`, `bind_test.dart` |
| A catch-all that swallows a raise or a cancel can't let the block finish as if nothing happened. | The next `bind` / `wait` / `delay` throws the signal again. If the block completes anyway, it fails with `RaiseSwallowedError`. | `raising_test.dart`, `cancellation_test.dart` |
| A scope used after its block fails at once, except `send`, which is dropped so that a use case outliving its block is not cut short. A scope used inside another block fails that block's task. | `RaiseLeakedError`, and the block's own signal is matched by identity. The scope can't tell who calls it, so a raise (or a Left) through a foreign scope also ends the block that owns it, with that action, at its next wait, and a `send` through it emits into the owner's task. | `raising_test.dart`, `cancellation_test.dart` |
| The block never runs inside the reducer. | It starts in a microtask after mvi_dart listens. A task cancelled before that never runs its block. | `raising_test.dart`, `cancellation_test.dart` |
| Errors are never lost, except a late error of work that was abandoned (see Limits). A raise inside a parallel `.wait` stays a raise. | Before a cancel they are task errors, which mvi_dart reports. After a cancel they go to the zone that ran the task. A `ParallelWaitError` that holds only the block's own stop signal is unwrapped. | `raising_test.dart`, `cancellation_test.dart`, `bind_test.dart` |

## Limits

- **A plain `await` is not a stop point.** After a cancel, the code up to the next scope operation still runs. That operation then stops the block before anything starts. So wait through `bind`, `wait` or `delay`, and keep side effects in use cases. A feature should not do IO itself.
  Detecting a plain `await` at run time is not possible without false positives. `await useCase.bind(scope)` returns through a microtask, and a cancel can land in that gap.
- **A use case is never stopped**, only abandoned. If one can be stopped (a timer, a subscription, a process), register that in `scope.onCancel`. Timers and subscriptions that the block starts itself are the block's to cancel.
- **Late results and errors of abandoned work are dropped**, as in `Lifetime.guard`.
- **Two binds at once** (`Future.wait`, or a record's / an Iterable's `.wait`): the first Left ends the block. The other use case still runs to its end, and its result is dropped. `.wait` wraps failures in a `ParallelWaitError`; when it holds only the block's own stop signal, the block ends with the raised action as usual. A `.wait` nested in another is unwrapped the same way. An error from a `bind` or `scope.wait` that ends after the raise is replaced by the stop signal, so it is dropped like any late result. Any other error among them (one that came first, or one from a plain Future in the `.wait`, whenever it came) keeps the `ParallelWaitError` as the task error.
- **A raise has no stack trace.** The action is the result, not an error.
- **`RaisingRun` requires a `base`, `final` or `sealed` feature.** `Feature.run` is `@protected`, so only a mixin can call it.
- **`runRaising` is a convention, not a fence.** `run` stays callable with any task. The mixin gives the multi-step form one name and one shape; it does not take `run` away.

## Decisions

| Decision | Rejected alternatives (and why) | Revisit when |
|---|---|---|
| The scope is an explicit parameter (`scope` in the examples) | An implicit scope in a Zone value, which would let you write `useCase.bind()`: a mismatched error type and a bind outside a block both become run-time errors. | Dart gets receiver function types or context parameters. |
| Own Raise, not fpdart's `TaskEither.Do` | `Do` runs each step without a way to wait through `Lifetime`, so a cancelled task runs its next IO step. Its short-circuit implements `Exception`, so `on Exception catch` catches it. It also matches its scope by type, not identity. | — |
| `run` stays mvi_dart's. The package only builds tasks, plus `runRaising` as the fixed entry for a multi-step task. It is a mixin because it extends mvi_dart without changing it. | A custom run method and standard failure types in the core: these put app conventions into the library. A `runRaising` that takes any task: that is `run` again, and the fixed form is the point. | — |
| A null Left means "emit nothing" | A separate verb such as `scope.skip()`: more vocabulary for a case `mapLeft((_) => null)` already covers. | — |
| A contravariant marker on the scope type | Covariant scope (a wider Left compiles and fails at run time). Invariant marker (it also rejects a narrower Left, which breaks plain sealed subclasses without freezed). Analyzer lints (analyzer version conflicts). A run-time type check (too late). | Dart gets declaration-site variance. |
| Cooperative cancellation: the block stops at its next scope operation | Running the block in a Zone that drops every callback after a cancel. This also cut IO the block had started (a plain call into the data layer, `wait`) in half and skipped its `finally`. A Zone that throws into those callbacks splits the error zone, and `Cancelled` from `Lifetime.guard` leaked as an uncaught error. | — |
| No detection of a plain `await` | A run-time check that the block resumed after a cancel without a scope operation: it has false positives (see Limits). | — |
| One package, no lints | Splitting the Raise core from the fpdart bridge: nobody would use one without the other, and a directory boundary keeps fpdart's changes as contained. A lint package: it pins `analyzer`, which conflicts with build_runner and freezed in apps. | A second backend besides fpdart appears. |
| Not included: `recover`, `zipOrAccumulate`, parallel helpers, `either` / `fold` outside a task | A feature decides where a failure goes with `mapLeft`. None of these had a use. | A real call site needs one. |

## Testing

```bash
flutter test
```

`static_typing_test.dart` runs `dart analyze` from the Flutter SDK on a probe in a temporary directory. It checks that the rejected lines fail with the expected error codes and that the accepted lines compile. Nothing is written into the package.
