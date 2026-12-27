# spec/lifecycle_races_spec.cr
require "./spec_helper"

private class Named < Cordis::Service
  def initialize(ctx : Cordis::Context, name : String)
    super(ctx, name)
  end
end

private def settle(node : Cordis::LifecycleNode, state : Cordis::LifecycleNode::State) : Nil
  200.times do
    return if node.state == state
    sleep 1.millisecond
  end
  node.state.should eq(state)
end

private class Gate
  getter open = 0
  getter most = 0
  getter runs = 0
  getter started = Channel(Nil).new(10)
  getter release = Channel(Nil).new(10)

  def effect : Proc(Nil)
    @runs += 1
    @started.send(nil)
    @release.receive
    @open += 1
    @most = Math.max(@most, @open)
    -> { @open -= 1; nil }
  end
end

describe "Cordis lifecycle races" do
  it "tears down an effect that finishes after disposal" do
    node = Cordis::LifecycleNode.new(Cordis::Context.new)
    gate = Gate.new
    done = Channel(Nil).new
    spawn { node.effect { gate.effect }; done.send(nil) }
    gate.started.receive
    node.dispose
    gate.release.send(nil)
    done.receive

    gate.open.should eq(0)
    node.disposed?.should be_true
  end

  it "stays disposed when disposed while loading" do
    ctx  = Cordis::Context.new
    node = Cordis::LifecycleNode.new(ctx, false, ["dep"])
    gate = Gate.new
    node.effect { gate.effect }
    Named.new(ctx, "dep")
    gate.started.receive
    node.loading?.should be_true
    node.dispose
    gate.release.send(nil)
    sleep 10.milliseconds

    gate.open.should eq(0)
    node.disposed?.should be_true
  end

  it "never runs an effect twice at once when a dependency comes back" do
    ctx  = Cordis::Context.new
    node = Cordis::LifecycleNode.new(ctx, false, ["dep"])
    gate = Gate.new
    node.effect { gate.effect }
    dep = Named.new(ctx, "dep")
    gate.started.receive
    dep.ctx.node.dispose
    settle(node, Cordis::LifecycleNode::State::SUSPENDED)
    Named.new(ctx, "dep")
    settle(node, Cordis::LifecycleNode::State::LOADING)
    gate.runs.should eq(1)
    2.times { gate.release.send(nil) }
    settle(node, Cordis::LifecycleNode::State::ACTIVE)

    gate.runs.should eq(2)
    gate.open.should eq(1)
    gate.most.should eq(1)
    node.dispose
    gate.open.should eq(0)
  end

  it "tears down an effect removed while it starts" do
    ctx     = Cordis::Context.new
    node    = Cordis::LifecycleNode.new(ctx, false, ["dep"])
    gate    = Gate.new
    dispose = node.effect { gate.effect }
    Named.new(ctx, "dep")
    gate.started.receive
    dispose.call
    gate.release.send(nil)
    settle(node, Cordis::LifecycleNode::State::ACTIVE)

    gate.open.should eq(0)
    node.effect_count.should eq(0)
  end

  it "runs effects added by effects and retries failures" do
    ctx    = Cordis::Context.new
    node   = Cordis::LifecycleNode.new(ctx, false, ["dep"])
    log    = Array(String).new
    broken = true
    added  = false
    node.effect do
      log << "outer"
      node.effect { log << "inner"; -> { log << "-inner"; nil } } unless added
      added = true
      -> { log << "-outer"; nil }
    end
    node.effect("fails first") { raise "broken" if broken; -> { nil } }
    Named.new(ctx, "dep")
    settle(node, Cordis::LifecycleNode::State::FAILED)
    node.last_error.not_nil!.message.should eq("broken")
    log.should eq(["outer", "-outer"])

    broken = false
    node.retry
    settle(node, Cordis::LifecycleNode::State::ACTIVE)
    node.dispose
    log.should eq(["outer", "-outer", "outer", "inner", "-inner", "-outer"])
  end

  it "disposes the nodes below, last created first" do
    app = Cordis::Context.new
    log = Array(String).new
    services = %w(a b).map do |name|
      Named.new(app, name).tap &.ctx.node.effect { -> { log << name; nil } }
    end
    child = Named.new(services[0].ctx, "c")
    child.ctx.node.effect { -> { log << "c"; nil } }
    app.node.dispose("shutdown")

    log.should eq(["b", "c", "a"])
    services.all?(&.ctx.node.disposed?).should be_true
    child.ctx.node.dispose_reason.should eq("shutdown")
    app.reflect.registered_names.should be_empty
    expect_raises(Cordis::Errors::Disposed) { Named.new(app, "late") }
  end

  it "leaves no node behind when the service name is taken" do
    app   = Cordis::Context.new
    first = Named.new(app, "same")
    count = app.events.listener_count("internal/update")
    expect_raises(Cordis::Errors::DuplicateService) { Named.new(app, "same") }

    app.events.listener_count("internal/update").should eq(count)
    app.service("same").should eq(first)
  end
end
