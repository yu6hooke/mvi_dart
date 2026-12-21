# Changelog

## 2.0.1

- Verified on Flutter 3.50.3.

## 2.0.0

- **Breaking:** views can no longer change state or emit effects past the reducer.
  - `Feature.cell` is removed. Read state with `Feature.state`.
  - `Feature.effects` is an `Effects<E>`: `listen`, `drain`, and `hasPending`. Only the feature emits. `EffectChannel` is no longer exported.
  - `Feature.shared` is `@protected`, for the feature itself.
  - `context.sharedStore` is replaced by `context.shared(key)`, which returns a read-only `ValueListenable<T>`.
- New package `fp_mvi_dart`: write a task as its happy path over fpdart's `TaskEither`s. `RaisingRun.runRaising` / `raising`, `TaskRaise` (`raise`, `ensure`, `ensureNotNull`, `send`, `wait`, `delay`, `ensureActive`, `onCancel`), `TaskEither.bind`, and `TaskEither.toTask`. Requires fpdart 1.2+.
- A second effect listener on the same feature fails an assert. It used to miss effects silently.

## 1.0.0

- First stable release. The API is unchanged from 0.3.0.
- Verified on Flutter 3.50. The supported range is unchanged: Dart 3.13+ and Flutter 3.47+.
- The example and README use `package:material_ui` instead of the deprecated `package:flutter/material.dart`.

## 0.3.0

- `FeatureFactory<S, A, F>`: the type of `create`, so a DI container can provide a fully wired feature factory.

## 0.2.0

- **Breaking:** the `FeatureContext` parameter is renamed from `ctx` to `featureContext`. Subclasses write `super.featureContext`.

## 0.1.0

- Initial release.
