---
title: Services
description: Contexts, services, dependencies, typed getters and the two registries
tags: [services, dependency-injection]
---

# Services

## Context

`Cordis::Context` is the runtime boundary for an application or plugin tree.

A context exposes:

- `ctx.root`
- `ctx.parent`
- `ctx.node`
- `ctx.events`
- `ctx.reflect`
- `ctx.registry`
- `ctx.logger`
- `ctx.execution_context`
- `ctx.isolate`
- `ctx.intercept`

Create the root context with:

```crystal
app = Cordis::Context.new
```

Create a child context with:

```crystal
child = app.extend_context
```

Child contexts inherit the root, execution context, event bus, registry, and reflection store. They receive their own logger facade so intercepted configuration can be honored per branch.

## Services

A service inherits from `Cordis::Service` and registers itself by name:

```crystal
class CacheService < Cordis::Service
  def initialize(ctx : Cordis::Context)
    super(ctx, "cache")
  end
end
```

Inside a service constructor, use `self.ctx` after `super`. The `ctx` parameter is the parent context; `self.ctx` is the service's own lifecycle context.

## Dependencies

Declare dependencies with `inject`:

```crystal
class Repository < Cordis::Service
  inject "database", "cache"
end
```

The service lifecycle node stays `PENDING` until every dependency resolves to an active service.

Add dependencies later with:

```crystal
node.add_inject(["metrics"])
```

Retry a failed node with:

```crystal
node.retry
```

## Typed service getters

Generate strict getters with:

```crystal
Cordis.define_service("database", DatabaseService)
```

This adds:

```crystal
ctx.database  # DatabaseService
ctx.database? # DatabaseService?
```

The strict getter raises `Cordis::Errors::ServiceNotInjected` when the service is missing or inactive.

Dynamic access is also available:

```crystal
ctx.service("database")
ctx.service?("database")
ctx.service_active?("database")
ctx.database
```

## Reflection and registry

`ReflectService` is the dependency graph. It tracks service implementations and the lifecycle node that provided them.

```crystal
ctx.reflect.get("database")
ctx.reflect.has?("database")
ctx.reflect.active?("database")
ctx.reflect.impl("database")
ctx.reflect.registered_names
ctx.reflect.keys
ctx.reflect.each do |impl|
  puts impl.name
end
```

`RegistryService` is a lightweight plugin registry for named plugin instances.

```crystal
ctx.registry.plugin("metrics", MetricsPlugin.new)
ctx.registry.get("metrics")
ctx.registry.has?("metrics")
ctx.registry.names
ctx.registry.count
ctx.registry.delete("metrics")
```

Use reflection for injectable services. Use the registry for plugin bookkeeping that should not participate in dependency activation.

## Errors

Cordis provides specific exception types:

- `Cordis::Errors::ServiceNotFound`
- `Cordis::Errors::ServiceNotInjected`
- `Cordis::Errors::DuplicateService`
- `Cordis::Errors::ServiceNotProvided`
- `Cordis::Errors::DependencyTimeout`
- `Cordis::Errors::AggregateHook`
- `Cordis::Errors::Lifecycle`
- `Cordis::Errors::Disposed`

`AggregateHook` exposes the underlying failures through `#errors`.
