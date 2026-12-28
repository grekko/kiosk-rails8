require "test_helper"

# The columns are integers, so a fraction would be cut off without a word.
class WholeNumbersTest < ActiveSupport::TestCase
  test "prices, deposits and amounts refuse a fraction and take whole numbers, also as a form's text" do
    { Drink => %i[price_in_cents], SettlementPrice => %i[price_in_cents], SettlementPosition => %i[amount price_in_cents],
      OrderPosition => %i[amount price_in_cents deposit_in_cents] }.each do |model, fields|
      fields.each do |field|
        [ 1.5, "1.5" ].each { assert_includes errors(model, field, it), :not_an_integer, "#{model}##{field} #{it.inspect}" }
        [ 150, "150" ].each { assert_empty errors(model, field, it), "#{model}##{field} #{it.inspect}" }
      end
    end
  end

  private

  def errors(model, field, value)
    model.new(field => value).tap(&:validate).errors.details[field].map { it[:error] }
  end
end
