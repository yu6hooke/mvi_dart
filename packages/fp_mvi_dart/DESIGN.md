# fp_mvi_dart design

What the package guarantees, where it stops, and why it is built this way. For how to use it, see the [README](README.md).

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
- **A thrown error sends no action.** It is reported, but the feature hears nothing, so state that a task's last action would reset (an in-progress flag) stays. A use case returns its failures as Lefts; a throw is a bug.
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

`readme_test.dart` checks that every Dart block in the README is an excerpt of the [example](example), so the README shows code that compiles and is tested there.
