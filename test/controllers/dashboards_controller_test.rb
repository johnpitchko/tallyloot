require 'test_helper'

class DashboardsControllerTest < ActionDispatch::IntegrationTest
  def setup
    @user = users(:working_user_john)
  end

  def sign_in(user = @user)
    act_as(user)
  end

  test 'GET /dashboard returns 200' do
    sign_in
    get dashboard_path
    assert_response :success
  end

  # John retires 2045, Jane retires 2046 — the Income Projection should not
  # start until the whole household is retired, so the working member's missing
  # salary in 2045 is never shown as a misleading low-income year.
  test 'income projection starts at the year the whole household is retired' do
    sign_in
    get dashboard_path

    labels = JSON.parse(css_select('#income_projection').first['data-income-chart-labels-value'])
    assert_equal 2046, labels.first, 'Income Projection should begin the year both members are retired'
    assert_not_includes labels, 2045, 'The staggered year where one member still works should be excluded'
  end

  # Real-dollar income lands ±$1 off the goal from nominal→real rounding, which
  # the auto-scaled y-axis magnifies into visible wobble. Plotted values are
  # rounded to the nearest $1,000 to collapse that noise.
  test 'real-dollar income series are rounded to the nearest $1,000' do
    sign_in
    get dashboard_path

    data = JSON.parse(css_select('#income_projection').first['data-income-chart-real-income-data-value'])

    totals = data['total_income']
    assert totals.any?, 'expected real income data to be present'
    assert(totals.all? { |v| (v % 1000).zero? }, "total income should be multiples of 1000: #{totals.inspect}")

    goals = data['income_goal'].compact
    assert goals.any?, 'expected real income goal data to be present'
    assert(goals.all? { |v| (v % 1000).zero? }, "income goal should be multiples of 1000: #{goals.inspect}")
  end

  # ─── What-if ─────────────────────────────────────────────────────────────────

  def chart_attr(selector, attribute)
    css_select(selector).first[attribute]
  end

  def chart_json(selector, attribute)
    JSON.parse(chart_attr(selector, attribute))
  end

  test 'no what-if params builds no what-if data' do
    sign_in
    get dashboard_path

    assert_nil chart_attr('#net_worth_projection', 'data-chart-what-if-account-data-value')
  end

  test 'junk what-if params are treated as the plan' do
    sign_in
    get dashboard_path(retire: 99, save: 'abc', cpp: 61)

    assert_response :success
    assert_nil chart_attr('#net_worth_projection', 'data-chart-what-if-account-data-value')
  end

  test 'what-if params add what-if chart data' do
    sign_in
    get dashboard_path(save: 500)

    plan = chart_json('#net_worth_projection', 'data-chart-account-data-value')
    what_if = chart_json('#net_worth_projection', 'data-chart-what-if-account-data-value')
    assert_equal plan.pluck('name'), what_if.pluck('name')

    john_id = users(:working_user_john).id
    assert_not_equal plan.find { |a| a['user_id'] == john_id }['data'],
                     what_if.find { |a| a['user_id'] == john_id }['data']
  end

  # Retiring two years earlier makes the household fully retired in 2044 instead
  # of 2046, so the income chart's axis starts earlier and the plan has a gap.
  test 'income labels cover both plan and what-if years' do
    sign_in
    get dashboard_path(retire: -2)

    labels = chart_json('#income_projection', 'data-income-chart-labels-value')
    assert_equal 2044, labels.first

    plan = chart_json('#income_projection', 'data-income-chart-income-data-value')
    assert_nil plan['total_income'].first, 'plan should have a gap before 2046'
    what_if = chart_json('#income_projection', 'data-income-chart-what-if-income-data-value')
    assert_not_nil what_if['total_income'].first
  end

  test 'what-if shows a change line on the headline' do
    sign_in
    get dashboard_path(save: 500)

    assert_select '#summary_what_if_change', /vs plan/
    assert_select '#summary_retirement_income_change'
  end

  test 'what-if shows a note when cpp moves to retirement' do
    @user.update!(retirement_age: 62)
    sign_in
    get dashboard_path(cpp: 60)

    assert_select "#what_if_note_benefit_#{benefits(:cpp_john).id}", text: "John's CPP starts at 62, at retirement."
  end

  test 'unresolvable what-if shows the warning and no what-if line' do
    @user.update!(retirement_age: 72)
    sign_in
    get dashboard_path(cpp: 60)

    assert_select '#what_if_warnings'
    assert_nil chart_attr('#net_worth_projection', 'data-chart-what-if-account-data-value')
  end

  test 'retired household ignores the retire lever' do
    sign_in users(:retired_user_bob)
    get dashboard_path(retire: 2)

    assert_select '#summary_what_if_change', count: 0
  end

  # ─── What-if panel ───────────────────────────────────────────────────────────

  test 'what-if panel renders collapsed with plan selected' do
    sign_in
    get dashboard_path

    assert_select '#what_if_panel:not([open])'
    assert_select '#what_if_form input[name=retire][value="0"][checked]'
    assert_select '#what_if_save_delta input[name=save][value="0"]'
  end

  test 'what-if panel opens and reflects active levers' do
    sign_in
    get dashboard_path(retire: 2, cpp: 70)

    assert_select '#what_if_panel[open]'
    assert_select '#what_if_form input[name=retire][value="2"][checked]'
    assert_select '#what_if_form input[name=cpp][value="70"][checked]'
  end

  test 'what-if panel hides rows the household cannot use' do
    Benefit.where(user: @user.household.users).destroy_all
    sign_in
    get dashboard_path

    assert_select '#what_if_cpp_age', count: 0
    assert_select '#what_if_oas_age', count: 0

    sign_in users(:retired_user_bob)
    get dashboard_path

    assert_select '#what_if_retire_shift', count: 0
  end
end
