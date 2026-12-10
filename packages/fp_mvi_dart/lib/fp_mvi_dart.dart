/// fpdart for mvi_dart.
///
/// - [raising] / [RaisingRun.runRaising]: a task written as the happy path. `await useCase.bind(scope)` returns a
///   [TaskEither]'s Right or ends the block with its Left as the task's action.
/// - [TaskEitherToTask.toTask]: a one-step task from a TaskEither whose both sides are actions.
library;

export 'src/raising.dart'
    show
        RaiseLeakedError,
        RaiseSwallowedError,
        RaisingRun,
        TaskEitherBind,
        TaskRaise,
        TaskRaiseAccepting,
        TaskRaiseScope,
        raising;
export 'src/to_task.dart';
