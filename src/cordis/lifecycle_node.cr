# src/cordis/lifecycle_node.cr
require "sync/mutex"

module Cordis
  class LifecycleNode
    enum State
      PENDING
      LOADING
      ACTIVE
      FAILED
      DISPOSED
      UNLOADING
      SUSPENDED
    end

    class Effect
      property name     : String?
      property block    : Proc(Disposable)
      property teardown : Disposable?
      property epoch    : Int64 = -1_i64

      getter running = ::Mutex.new

      def initialize(@block : Proc(Disposable), @name : String? = nil)
      end
    end

    property uid             : Int32?
    property ctx             : Context
    property state           : State
    property inject          : Array(String)
    property dispose_tasks   : DisposableList
    property last_error      : Exception?
    property dispose_reason  : String?
    property last_transition : Time

    @effects             = Array(Effect).new
    @active_effects      = Array(Effect).new
    @children            = Array(LifecycleNode).new
    @dependency_untracks = Array(Disposable).new
    @parent              : LifecycleNode?
    @mutex               = Sync::Mutex.new
    @epoch               = 0_i64
    @disposing           = false

    def initialize(parent : Context, is_root : Bool = false, inject : Array(String) = Array(String).new)
      @uid                 = 1
      @dispose_tasks       = DisposableList.new
      @inject              = inject.dup
      @last_error          = nil
      @dispose_reason      = nil
      @last_transition     = Time.utc

      if is_root
        @ctx   = parent
        @state = State::ACTIVE
      else
        @ctx   = parent.extend_context
        @state = State::PENDING
        @ctx.node = self
        @parent   = parent.node
        parent.node.adopt(self)
        refresh_subscriptions
        update_state
      end
    end

    def add_inject(deps : Array(String)) : Nil
      @inject.concat(deps).uniq!
      refresh_subscriptions
      update_state
    end

    def retry : Nil
      failed = @mutex.synchronize do
        next false unless @state.failed?
        @last_error = nil
        change_state(State::PENDING)
        true
      end
      return unless failed
      announce(State::PENDING)
      update_state
    end

    def effect(name : String? = nil, &block : -> Disposable) : Disposable
      record = Effect.new(block, name)

      epoch = @mutex.synchronize do
        if @disposing || @state.disposed? || @state.unloading?
          raise Errors::Disposed.new("Cannot add effect to #{@state.to_s.downcase} lifecycle node")
        end
        @effects << record
        next unless @state.active?
        record.epoch = @epoch
      end

      if epoch
        begin
          activate_record(record, epoch)
        rescue ex
          fail_from_effect(ex, epoch)
          raise ex
        end
      end

      -> {
        teardown = @mutex.synchronize do
          @effects.delete(record)
          @active_effects.delete(record)
          record.teardown.tap { record.teardown = nil }
        end
        begin
          teardown.try &.call
        rescue ex
          @last_error = ex
        end
        nil
      }
    end

    def update_state : Nil
      all_met = dependencies_met?

      state, epoch = @mutex.synchronize do
        if @disposing
          {nil, @epoch}
        elsif all_met && (@state.pending? || @state.suspended?)
          change_state(State::LOADING)
          {State::LOADING, @epoch += 1}
        elsif !all_met && (@state.active? || @state.loading? || @state.failed?)
          change_state(State::UNLOADING)
          {State::UNLOADING, @epoch += 1}
        else
          {nil, @epoch}
        end
      end

      case state
      when State::LOADING   then load(epoch)
      when State::UNLOADING then unload(epoch)
      end
    end

    def dispose(reason : String = "disposed") : Nil
      children = @mutex.synchronize do
        return if @disposing
        @disposing      = true
        @dispose_reason = reason
        @epoch         += 1
        change_state(State::UNLOADING)
        @children.reverse.tap { @children.clear }
      end
      announce(State::UNLOADING)
      @dependency_untracks.each &.call
      @dependency_untracks.clear

      children.each &.dispose(reason)
      errors = clear_effect_teardowns
      @mutex.synchronize { @effects.clear }
      @dispose_tasks.clear.each do |task|
        begin
          task.call
        rescue ex
          errors << ex
        end
      end

      @mutex.synchronize do
        change_state(State::DISPOSED, errors.empty? ? nil : Errors::AggregateHook.new(errors))
      end
      @parent.try &.abandon(self)
      announce(State::DISPOSED)
      emit_update
    end

    def dispose_async(reason : String = "disposed") : Nil
      @ctx.execution_context.spawn do
        dispose(reason)
      end
    end

    def dependencies_met? : Bool
      @inject.each do |dep|
        return false if @ctx.reflect.get(dep, strict: true).nil?
      end
      true
    end

    def pending? : Bool
      @state == State::PENDING
    end

    def loading? : Bool
      @state == State::LOADING
    end

    def active? : Bool
      @state == State::ACTIVE
    end

    def suspended? : Bool
      @state == State::SUSPENDED
    end

    def failed? : Bool
      @state == State::FAILED
    end

    def disposed? : Bool
      @state == State::DISPOSED
    end

    def unloading? : Bool
      @state == State::UNLOADING
    end

    def effect_count : Int32
      @effects.size
    end

    def disposable_count : Int32
      @active_effects.size
    end

    protected def adopt(child : LifecycleNode) : Nil
      @mutex.synchronize do
        raise Errors::Disposed.new("Cannot add a node below a disposed lifecycle node") if @disposing
        @children << child
      end
    end

    protected def abandon(child : LifecycleNode) : Nil
      @mutex.synchronize { @children.delete(child) }
    end

    private def refresh_subscriptions : Nil
      @dependency_untracks.each &.call
      @dependency_untracks.clear
      return if @ctx.root.same?(@ctx) && @state == State::ACTIVE

      @inject.each do |dep|
        @dependency_untracks << @ctx.root.events.on("internal/update:#{dep}") do |_args|
          update_state
          nil
        end
      end
      @dependency_untracks << @ctx.root.events.on("internal/isolate") do |_args|
        update_state
        nil
      end
      @dependency_untracks << @ctx.root.events.on("internal/update") do |_args|
        update_state
        nil
      end
    end

    private def load(epoch : Int64) : Nil
      announce(State::LOADING)
      loop do
        record = @mutex.synchronize do
          return unless @epoch == epoch
          waiting = @effects.find { |effect| effect.epoch != epoch }
          waiting ? (waiting.epoch = epoch) : change_state(State::ACTIVE)
          waiting
        end
        break unless record
        activate_record(record, epoch)
      end
      announce(State::ACTIVE)
      emit_update
    rescue ex
      fail_from_effect(ex, epoch)
    end

    private def unload(epoch : Int64) : Nil
      announce(State::UNLOADING)
      errors = clear_effect_teardowns
      state  = errors.empty? ? State::SUSPENDED : State::FAILED
      settle(state, epoch, errors.empty? ? nil : Errors::AggregateHook.new(errors))
    end

    private def activate_record(record : Effect, epoch : Int64) : Nil
      record.running.synchronize do
        return unless @mutex.synchronize { current?(record, epoch) }
        teardown = record.block.call
        kept     = @mutex.synchronize do
          next false unless current?(record, epoch)
          record.teardown = teardown
          @active_effects << record
          true
        end
        next if kept
        begin
          teardown.call
        rescue ex
          @ctx.logger.error("Teardown of an outdated effect failed: #{ex.message}")
        end
      end
    end

    private def current?(record : Effect, epoch : Int64) : Bool
      @epoch == epoch && @effects.includes?(record)
    end

    private def clear_effect_teardowns : Array(Exception)
      teardowns = @mutex.synchronize do
        values = @active_effects.reverse.compact_map(&.teardown)
        @active_effects.each &.teardown=(nil)
        @active_effects.clear
        values
      end
      errors = Array(Exception).new
      teardowns.each do |teardown|
        begin
          teardown.call
        rescue ex
          errors << ex
        end
      end
      errors
    end

    private def fail_from_effect(ex : Exception, epoch : Int64) : Nil
      failed = @mutex.synchronize do
        next unless @epoch == epoch
        change_state(State::UNLOADING)
        @epoch += 1
      end
      unless failed
        @ctx.logger.error("Outdated effect failed: #{ex.message}")
        return
      end
      errors = clear_effect_teardowns
      settle(State::FAILED, failed, errors.empty? ? ex : Errors::AggregateHook.new([ex] + errors))
    end

    private def settle(state : State, epoch : Int64, error : Exception?) : Nil
      settled = @mutex.synchronize do
        next false unless @epoch == epoch
        change_state(state, error)
        true
      end
      return unless settled
      announce(state)
      emit_update
    end

    private def change_state(state : State, error : Exception? = nil) : Nil
      @state           = state
      @last_transition = Time.utc
      @last_error      = error if error
    end

    private def announce(state : State) : Nil
      @ctx.root.events.background("lifecycle/#{state.to_s.downcase}", [state.to_s.as(Any)]) rescue nil
    end

    private def emit_update : Nil
      @ctx.root.events.background("internal/update") rescue nil
    end
  end
end
