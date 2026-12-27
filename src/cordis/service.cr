# src/cordis/service.cr
abstract class Cordis::Service
  include Injectable

  property ctx  : Context
  property name : String

  def initialize(parent_ctx : Context, @name : String)
    @ctx = parent_ctx
    node = LifecycleNode.new(parent_ctx, false, self.inject)
    @ctx = node.ctx
    begin
      @ctx.reflect.provide(@name, self)
    rescue ex
      node.dispose("not provided")
      raise ex
    end
  end
end
