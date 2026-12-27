---
title: Isolation and interception
description: Different services and settings for different branches of an application
tags: [isolation, configuration]
---

# Isolation and interception

## Isolation

Isolation lets different branches resolve the same logical service name differently.

```crystal
api = app.isolate("api")
worker = app.isolate("worker")
```

Isolation keys resolve upward through the context parent chain.

## Interception

Interception stores branch-local configuration:

```crystal
debug = app.intercept("logger", "debug".as(Cordis::Any))
debug.logger.level
```

Supported built-in interception keys:

- `"logger"` — logger level as a `String`, `Hash(String, String)`, or MessagePack payload
- `"events"` — default event timeout as milliseconds using `Int32`/`Int64`, seconds using `Float64`, or a hash with `"timeout_ms"` / `"timeout_s"`

Examples:

```crystal
ctx.intercept("logger", "error".as(Cordis::Any))
ctx.intercept("events", 250.as(Cordis::Any))
ctx.intercept("events", {"timeout_ms" => "250"}.as(Cordis::Any))
```
