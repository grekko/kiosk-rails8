require "test_helper"

class MonthlyReportTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  test "reports start out as drafts" do
    report = MonthlyReport.create!(title: "January")

    assert_equal "draft", report.state
    assert_not report.completed?
    assert_nil report.completed_at
  end

  test "complete! marks the report as completed and reopen! undoes it" do
    report = MonthlyReport.create!(title: "January")

    report.complete!

    assert report.completed?
    assert_equal "completed", report.state
    assert_not_nil report.completed_at

    report.reopen!

    assert_not report.completed?
    assert_equal "draft", report.state
    assert_nil report.completed_at
  end

  test "completing twice keeps the first completion time" do
    report = MonthlyReport.create!(title: "January", completed_at: 2.days.ago)
    first_completion = report.completed_at

    report.complete!

    assert_in_delta first_completion, report.completed_at, 1.second
  end

  test "scopes separate drafts from completed reports" do
    draft = MonthlyReport.create!(title: "January")
    completed = MonthlyReport.create!(title: "February", completed_at: Time.current)

    assert_includes MonthlyReport.draft, draft
    assert_not_includes MonthlyReport.draft, completed
    assert_includes MonthlyReport.completed, completed
    assert_not_includes MonthlyReport.completed, draft
  end

  test "by_state filters by state and returns nothing for unknown states" do
    draft = MonthlyReport.create!(title: "January")
    completed = MonthlyReport.create!(title: "February", completed_at: Time.current)

    assert_includes MonthlyReport.by_state("draft"), draft
    assert_not_includes MonthlyReport.by_state("draft"), completed
    assert_includes MonthlyReport.by_state("completed"), completed
    assert_empty MonthlyReport.by_state("nonsense")
  end

  test "complete_settlements! completes the drafts and returns only those" do
    report = MonthlyReport.create!(title: "January")
    drafts = [ settlement(report), settlement(report) ]
    done = settlement(report).tap(&:complete!)
    other = settlement(MonthlyReport.create!(title: "February"))

    assert_equal drafts.sort_by(&:id), report.complete_settlements!.sort_by(&:id)

    assert (drafts + [ done ]).all? { it.reload.completed? }
    assert other.reload.draft?
  end

  test "schedule_settlement_emails! mails each completed settlement once and leaves drafts alone" do
    report = MonthlyReport.create!(title: "January")
    completed = settlement(report).tap(&:complete!)
    draft = settlement(report)

    assert_enqueued_emails 1 do
      assert_equal [ 1, 0 ], 2.times.map { report.schedule_settlement_emails! }
    end

    assert_not_nil completed.reload.email_sent_at
    assert_nil draft.reload.email_sent_at
  end

  test "overall_amount counts the drinks of all its settlements" do
    report = MonthlyReport.create!(title: "January")
    drink = Drink.create!(name: "Pils", price_in_cents: 120)
    [ 3, 2 ].each { |amount| settlement(report).positions.create!(drink:, amount:) }

    assert_equal 5, report.overall_amount
  end

  private

  def settlement(monthly_report)
    client = Client.create!(name: "Alice", email: "alice-#{SecureRandom.hex(4)}@example.com")
    Settlement.create!(client:, monthly_report:, generated_at: Date.current)
  end
end
