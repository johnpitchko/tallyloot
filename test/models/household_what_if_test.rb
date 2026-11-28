require 'test_helper'

class HouseholdWhatIfTest < ActiveSupport::TestCase
  setup do
    @household = households(:non_retired)
    @john = users(:working_user_john)  # born 1980-01-01, retirement_age: 65
    @jane = users(:working_user_jane)  # born 1981-01-01, retirement_age: 65, no benefits
    @cpp_john = benefits(:cpp_john)
  end

  def what_if(household = @household, **params)
    HouseholdWhatIf.new(household.reload, params.transform_values(&:to_s))
  end

  def user_params(what_if, user)
    what_if.what_if_params[:users][user.id.to_s] || {}
  end

  # ─── Parsing ─────────────────────────────────────────────────────────────────

  test 'no params is not active and passes no overrides' do
    wi = what_if

    assert_not wi.active?
    assert_equal({ users: {}, benefits: {} }, wi.what_if_params)
  end

  test 'invalid params are treated as the plan' do
    wi = what_if(retire: 99, save: 'abc', cpp: 61, oas: 60)

    assert_equal 0, wi.retire_shift
    assert_equal 0, wi.save_delta
    assert_nil wi.cpp_age
    assert_nil wi.oas_age
    assert_not wi.active?
    assert_equal 0, what_if(save: 125).save_delta, 'save must be a multiple of 50'
  end

  # ─── Retire ──────────────────────────────────────────────────────────────────

  test 'retire shift moves every working person' do
    wi = what_if(retire: 2)

    assert_equal 67, wi.retirement_age_for(@john)
    assert_equal 67, wi.retirement_age_for(@jane)
    assert_equal 67, user_params(wi, @john)[:retirement_age]
    assert wi.active?
  end

  test 'retire shift never moves retirement before current age' do
    current_age = @john.age_in_year(Time.zone.now.year)
    @john.update!(retirement_age: current_age + 1)

    assert_equal current_age, what_if(retire: -2).retirement_age_for(@john)
  end

  test 'retire shift skips retired people and the lever hides when all are retired' do
    bob = users(:retired_user_bob)
    wi = what_if(households(:retired), retire: 2)

    assert_equal bob.retirement_age, wi.retirement_age_for(bob)
    assert_not wi.retire_lever?
    assert_not wi.active?
  end

  test 'earliest retirement year follows the shift' do
    assert_equal @john.birth_year + 66, what_if(retire: 1).earliest_retirement_year
  end

  # ─── Save ────────────────────────────────────────────────────────────────────

  test 'save splits evenly between two people' do
    wi = what_if(save: 500)

    assert_equal 250, user_params(wi, @john)[:monthly_savings_delta]
    assert_equal 250, user_params(wi, @jane)[:monthly_savings_delta]
  end

  test 'save shares add to the total when the split is uneven' do
    third = @household.users.create!(name: 'Kim', birth_date: Date.new(1990, 1, 1))
    third.accounts.create!(name: 'TFSA', type: 'Account::Tfsa', balance: 1000)
    wi = what_if(save: -500)

    deltas = [@john, @jane, third].map { |u| user_params(wi, u)[:monthly_savings_delta] }
    assert_equal(-500, deltas.sum)
    assert_operator deltas.max - deltas.min, :<=, 1
  end

  test 'save skips people without accounts' do
    @jane.accounts.destroy_all
    wi = what_if(save: 500)

    assert_equal 500, user_params(wi, @john)[:monthly_savings_delta]
    assert_nil user_params(wi, @jane)[:monthly_savings_delta]
  end

  test 'save lever hides when nobody has an account' do
    single = households(:single)
    single.accounts.destroy_all

    assert_not what_if(single).save_lever?
    assert_not what_if(single, save: 500).active?
  end

  # ─── CPP / OAS ───────────────────────────────────────────────────────────────

  test 'cpp age applies to every cpp benefit' do
    wi = what_if(cpp: 70)

    assert_equal 70, wi.what_if_params[:benefits][@cpp_john.id.to_s][:start_age]
    assert_not wi.what_if_params[:benefits].key?(benefits(:oas_john).id.to_s)
    assert wi.active?
  end

  test 'cpp age equal to the plan is not active' do
    assert_not what_if(cpp: 65).active?
  end

  test 'cpp before retirement starts at retirement with a note' do
    @john.update!(retirement_age: 62)
    wi = what_if(cpp: 60)

    assert_equal 62, wi.what_if_params[:benefits][@cpp_john.id.to_s][:start_age]
    assert_equal ["John's CPP starts at 62, at retirement."], wi.notes.map(&:text)
    assert_empty wi.warnings
  end

  test 'benefit age is capped at its latest start age' do
    @john.update!(retirement_age: 72)
    wi = what_if(cpp: 60)

    assert_equal 70, wi.what_if_params[:benefits][@cpp_john.id.to_s][:start_age]
    assert_empty wi.notes
    assert_not_empty wi.warnings
  end

  test 'rows hide for missing benefits' do
    single = households(:single)
    wi = what_if(single, cpp: 70)

    assert_not wi.cpp_lever?
    assert_not wi.oas_lever?
    assert_not wi.active?
  end

  test 'projection reflects the levers' do
    plan = Projection::Household.from_household(@household).periods.last.net_worth

    assert_operator what_if(save: 500).projection.periods.last.net_worth, :>, plan
  end

  # ─── Benefits already being paid ─────────────────────────────────────────────

  test 'benefits already being paid are not re-timed' do
    wi = what_if(households(:retired), cpp: 70, oas: 70)

    assert_not wi.cpp_lever?
    assert_not wi.oas_lever?
    assert_not wi.active?
    assert_empty wi.what_if_params[:benefits]
  end

  test 'a chosen benefit age is floored at the current age' do
    current_year = Time.zone.now.year
    @john.update!(birth_date: Date.new(current_year - 67, 1, 1), retirement_age: 65)
    @cpp_john.update!(start_age: 70)
    wi = what_if(cpp: 65)

    assert wi.cpp_lever?
    assert_equal 67, wi.what_if_params[:benefits][@cpp_john.id.to_s][:start_age]
    assert_equal ["John's CPP starts at 67, John's age now."], wi.notes.map(&:text)
  end
end
