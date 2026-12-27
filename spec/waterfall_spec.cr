# spec/waterfall_spec.cr
require "./spec_helper"

describe Cordis::Waterfall do
  it "wraps the final step in registration order" do
    chain = Cordis::Waterfall(Int32, String).new
    chain.on { |value, following| "a(#{following.call(value + 1)})" }
    chain.on { |value, following| "b(#{following.call(value * 10)})" }
    chain.on(prepend: true) { |value, following| "first(#{following.call(value)})" }

    chain.run(1) { |value| value.to_s }.should eq("first(a(b(20)))")
    chain.size.should eq(3)
  end

  it "lets a hook answer without going on" do
    chain = Cordis::Waterfall(Int32, String).new
    chain.on { |value, following| value > 5 ? "refused" : following.call(value) }

    chain.run(9) { |_| fail "should not run" }.should eq("refused")
    chain.run(1) { |value| value.to_s }.should eq("1")
  end

  it "removes only the disposed hook and passes errors on" do
    chain    = Cordis::Waterfall(Int32, Int32).new
    disposes = Array.new(2) { chain.on { |value, following| following.call(value + 1) } }
    disposes[0].call
    disposes[0].call

    chain.run(0) { |value| value }.should eq(1)
    expect_raises(Exception, "boom") { chain.run(0) { |_| raise "boom" } }
  end
end
