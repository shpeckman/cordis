---
title: Events
description: Hooks, dispatch styles, cancellation, typed events and waterfalls
tags: [events, waterfall]
---

# Events

Register a hook:

```crystal
dispose = ctx.events.on("user/created") do |args|
  ctx.logger.info(args[0].as(String))
  nil
end

dispose.call
```

Register a one-shot hook:

```crystal
ctx.events.once("boot") do |_args|
  nil
end
```

Inspect listeners:

```crystal
ctx.events.listener_count("boot")
ctx.events.event_names
```

Execution styles:

```crystal
ctx.events.emit("sync")
ctx.events.background("async")
ctx.events.parallel("fan_out")
ctx.events.serial("pipeline")
ctx.events.bail("pipeline")
```

- `emit` runs hooks synchronously.
- `background` runs hooks without blocking.
- `parallel` runs hooks concurrently and raises `Cordis::Errors::AggregateHook` if any hook fails or times out.
- `serial` runs hooks in order and returns the first non-`nil` result.
- `bail` delegates to `serial`.

## Cancellable hooks

Use `on_cancellable` when a hook should observe timeouts or shutdown:

```crystal
ctx.events.on_cancellable("work") do |args, token|
  token.on_cancel do
    cleanup
    nil
  end

  perform_work
  nil
end
```

A timed-out `parallel` or `serial` call cancels its token. Normal hooks keep their existing signature and behavior.

Shut down async event work with:

```crystal
ctx.events.shutdown
```

After shutdown, async event methods raise `Cordis::Errors::Disposed`.

## Typed events

Create a typed event channel:

```crystal
user_created = ctx.events.typed("user/created", String)

user_created.on do |name|
  ctx.logger.info("created #{name}")
end

user_created.emit("alice")
```

The dynamic string-based event API remains available.

## Waterfalls

`Cordis::Waterfall(T, R)` wraps an operation in typed hooks, for approval, logging or policy. Each hook receives the input and a proc that goes on to the next one. A hook that does not call it answers itself.

```crystal
chain = Cordis::Waterfall(String, String).new

dispose = chain.on do |input, following|
  input.empty? ? "nothing to do" : following.call(input.strip)
end

chain.run(" hello ") { |input| input.upcase } # => "HELLO"
dispose.call
```

Hooks run in registration order, or first with `prepend: true`. There is no timeout, and errors reach the caller of `run`.
