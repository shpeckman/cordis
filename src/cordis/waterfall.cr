# src/cordis/waterfall.cr
require "sync/mutex"

class Cordis::Waterfall(T, R)
  private class Layer(T, R)
    getter hook : Proc(T, Proc(T, R), R)

    def initialize(@hook : Proc(T, Proc(T, R), R))
    end
  end

  @layers = Array(Layer(T, R)).new
  @mutex  = Sync::Mutex.new

  def on(prepend : Bool = false, &hook : T, Proc(T, R) -> R) : Disposable
    layer = Layer(T, R).new(hook)
    @mutex.synchronize { @layers = prepend ? [layer] + @layers : @layers + [layer] }
    -> {
      @mutex.synchronize { @layers = @layers.reject(&.same?(layer)) }
      nil
    }
  end

  def run(input : T, &final : T -> R) : R
    step(@mutex.synchronize { @layers }, 0, input, final)
  end

  def size : Int32
    @mutex.synchronize { @layers.size }
  end

  private def step(layers : Array(Layer(T, R)), index : Int32, input : T, final : Proc(T, R)) : R
    layer = layers[index]?
    return final.call(input) unless layer
    layer.hook.call(input, ->(value : T) { step(layers, index + 1, value, final) })
  end
end
