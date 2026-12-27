---
title: Lifecycle
description: States of a node, effects with teardowns, and disposal
tags: [lifecycle, effects]
---

# Lifecycle

Every service gets a `Cordis::LifecycleNode`.

States:

- `PENDING` — dependencies are not met yet
- `LOADING` — effects are being activated
- `ACTIVE` — dependencies are met and effects are running
- `SUSPENDED` — dependencies were lost and effects were torn down
- `FAILED` — an effect or teardown raised
- `UNLOADING` — disposal or suspension is in progress
- `DISPOSED` — final state

Useful predicates:

```crystal
node.pending?
node.loading?
node.active?
node.suspended?
node.failed?
node.unloading?
node.disposed?
```

Useful introspection:

```crystal
node.inject
node.dependencies_met?
node.effect_count
node.disposable_count
node.last_error
node.dispose_reason
node.last_transition
```

## Effects

Effects run while a node is active and return a teardown proc:

```crystal
node.effect do
  connection = connect

  -> {
    connection.close
    nil
  }
end
```

An effect may block, for example on the network. If the node is suspended or disposed meanwhile, the teardown runs as soon as the effect returns. An effect never runs twice at the same time.

Named effects are supported for debugging:

```crystal
node.effect("database connection") do
  -> { nil }
end
```

Adding an effect to a disposed or unloading node raises `Cordis::Errors::Disposed`.

If an effect raises, the node moves to `FAILED`, already-started teardowns are run, and `node.last_error` is set. Call `node.retry` after fixing the underlying condition.

## Disposal

Dispose a node with:

```crystal
node.dispose
node.dispose("shutdown requested")
```

Dispose asynchronously with:

```crystal
node.dispose_async
```

Disposing a node first disposes the nodes created below it, last created first. Disposing the root context's node therefore ends the whole application. Nodes cannot be added below a disposed node.

Disposal runs effect teardowns and service-provided cleanup tasks, then broadcasts dependency updates so dependents can suspend.
