require "test_helper"

class SeedsTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  SEEDS = Rails.root.join("db/seeds.rb")

  test "development gets the example data once, without sending mail" do
    as_development do
      assert_no_enqueued_emails { load SEEDS }
      assert_example_data

      load SEEDS
      assert_example_data
    end
  end

  test "other environments get nothing" do
    load SEEDS

    assert_equal 0, Drink.count
    assert_equal 0, Client.count
  end

  test "creates missing users from SEED_USERS and leaves existing passwords alone" do
    User.delete_all
    with_seed_users({}) do
      with_env("SEED_USERS" => "a@example.com:first b@example.com:pass:with:colons") { load SEEDS }
      assert User.authenticate_by(email_address: "a@example.com", password: "first")
      assert User.authenticate_by(email_address: "b@example.com", password: "pass:with:colons")

      with_env("SEED_USERS" => "a@example.com:changed") { load SEEDS }
      assert_equal 2, User.count
      assert User.authenticate_by(email_address: "a@example.com", password: "first")
    end
  end

  test "creates the users from the credentials' seed_users, next to SEED_USERS" do
    User.delete_all
    with_seed_users(c: "from-credentials") do
      with_env("SEED_USERS" => "a@example.com:first") { load SEEDS }
    end
    assert_equal 2, User.count
    assert User.authenticate_by(email_address: "c", password: "from-credentials")
  end

  private

  def assert_example_data
    assert_equal 4, Drink.count
    assert Drink.all.all?(&:current_settlement_price)

    assert_equal 4, Client.count
    assert_equal 1, Client.where.not(suspended_at: nil).count
    assert_equal 1, Client.where(email: nil).count

    assert_equal 1, MonthlyReport.count
    assert_equal %w[completed draft paid], Settlement.order(:aasm_state).pluck(:aasm_state)
    assert_equal 1, Payment.count
  end

  # The real credentials differ per machine (only one with the master key reads them).
  def with_seed_users(users)
    credentials = Rails.application.credentials
    credentials.define_singleton_method(:seed_users) { users }
    yield
  ensure
    credentials.singleton_class.remove_method(:seed_users)
  end

  def with_env(vars)
    original = vars.keys.to_h { [ it, ENV[it] ] }
    ENV.update(vars)
    yield
  ensure
    ENV.update(original)
  end

  def as_development
    original = Rails.method(:env)
    Rails.define_singleton_method(:env) { ActiveSupport::EnvironmentInquirer.new("development") }

    yield
  ensure
    Rails.define_singleton_method(:env, original)
  end
end
