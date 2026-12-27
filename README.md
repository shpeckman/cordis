# Cordis

Cordis is a Crystal shard for contextual dependency injection, reactive service lifecycles, and event-driven plugin coordination.

It gives you:

- a root `Cordis::Context` for application state
- named services registered through reflection
- declarative dependencies with `inject`
- lifecycle nodes that activate, suspend, fail, and dispose reactively
- scoped service resolution through isolation contexts
- synchronous, background, parallel, serial, and typed events
- interception contexts for configuration such as logger level and event timeouts

## Installation

```yaml
dependencies:
  cordis:
    github: shpeckman/cordis
```

Needs Crystal 1.21 or newer.

## Quick start

```crystal
require "cordis"

class DatabaseService < Cordis::Service
  def initialize(ctx : Cordis::Context)
    super(ctx, "database")
  end

  def query(sql : String) : String
    "[]"
  end
end

Cordis.define_service("database", DatabaseService)

class UserRepository < Cordis::Service
  inject "database"

  def initialize(ctx : Cordis::Context)
    super(ctx, "user_repository")

    self.ctx.node.effect do
      users = self.ctx.database.query("SELECT * FROM users")
      self.ctx.logger.info("Loaded users: #{users}")

      -> {
        self.ctx.logger.info("UserRepository stopped")
        nil
      }
    end
  end
end

Cordis.define_service("user_repository", UserRepository)

app = Cordis::Context.new

repo = UserRepository.new(app)
sleep 20.milliseconds
puts repo.ctx.node.state

db = DatabaseService.new(app)
sleep 20.milliseconds
puts repo.ctx.node.state

app.node.dispose
```

Registering `UserRepository` before `DatabaseService` is safe. The repository stays `PENDING` until `database` is available and active.

More in [`example/`](example): `crystal run example/app.cr` and `crystal run example/reactive_app.cr`.

## Guides

- [Services](guides/services.md): contexts, dependencies, typed getters and errors
- [Lifecycle](guides/lifecycle.md): states, effects and disposal
- [Events](guides/events.md): hooks, typed events and waterfalls
- [Isolation and interception](guides/scoping.md): services and settings per branch
- [Relation to deepseek-harness](guides/upstream.md)

## Development

```sh
make spec
```
