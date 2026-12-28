# The test cache is a null store, so rate_limit never counts. This counts on the store the controller captured at load,
# as the Blueprint's ping_controller_test.rb does.
module RateLimitHelpers
  def with_rate_limit_counter(controller)
    store = controller.cache_store
    counts = Hash.new(0)
    store.define_singleton_method(:increment) { |key, *, **| counts[key] += 1 }
    yield
  ensure
    store.singleton_class.remove_method(:increment)
  end
end
