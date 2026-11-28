# Dashboard What-If Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a household-wide What-If panel under the dashboard's input panel that overlays a what-if projection on the existing charts, headline and summary cards.

**Architecture:** A GET form in the left column submits four levers (`retire`, `save`, `cpp`, `oas`) to the dashboard, targeting a Turbo Frame that wraps the results column and advancing the URL. A new `HouseholdWhatIf` model translates the household levers into the per-person params `WhatIf` already accepts, resolves CPP/OAS-before-retirement conflicts into notes, and returns the what-if projection. `DashboardsController` builds the what-if data in the same shape as the plan data, and two Stimulus chart controllers draw it as a dashed series.

**Tech Stack:** Rails 8, Minitest, Hotwire (Turbo Frames, Stimulus), ApexCharts, Bulma.

**Spec:** `docs/superpowers/specs/2026-11-28-dashboard-what-if-design.md`

## Global Constraints

- Work on the `dashboard-what-if` branch. Never commit to `main`.
- `WhatIf` and `Simulation` stay unchanged.
- Levers: `retire` ∈ -2..2; `save` ∈ -500..500 in multiples of 50; `cpp` ∈ {60, 65, 70}; `oas` ∈ {65, 70}. Values outside these sets mean "plan" (ignored, not clamped).
- With no active lever the dashboard renders exactly as today and runs no second projection.
- Every new HTML element gets an `id`; per-record ones include the record id (e.g. `what_if_note_benefit_12`).
- Load records through the household (`@household.users`, `@household.benefits`), never `Model.find`/`.all`.
- Bulma classes before custom CSS. Single quotes in Ruby, trailing commas in multi-line literals, 120-char lines.
- No new system tests. No new dependencies.
- Each commit message is one imperative subject line ending with the `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` trailer.

## Review Focus

1. **A retired household (`retired` fixtures: Bob and Sue).** The Retire row is hidden and `retire=2` changes nothing (no what-if line, no change lines). Test in Task 1 and Task 3.
2. **Crafted or junk params** (`?retire=99&save=abc&cpp=61`). These are treated as the plan, give a 200, and show no what-if. Test in Task 2.
3. **A household without CPP or OAS** (`single` fixture). Hiding the rows must not raise, and `cpp=70` must be a no-op. Test in Task 1 and Task 4.
4. **The Income chart's x-axis when `retire=-2` adds earlier years.** The plan series must get `nil` (a gap) for years it doesn't cover, not 0. Test in Task 2.
5. **The disclosure controller's remembered closed state hiding an active what-if.** When a lever is active the panel must open even if the user collapsed it earlier. Test in Task 4 (the `open` attribute), with the JavaScript check in Task 5.

---

### Task 1: `HouseholdWhatIf` translator

**Files:**
- Create: `app/models/household_what_if.rb`
- Test: `test/models/household_what_if_test.rb`

**Interfaces:**
- Consumes: `WhatIf.new(household, params)` with `#projection` and `#warnings` (existing, `app/models/what_if.rb`). `User#retired_as_of?(year)`, `User#age_in_year(year)`, `User#retirement_age`, `User#birth_year`. `Benefit#latest_start_age`, `Benefit#start_age`, `Benefit#user`, `Benefit#name`.
- Produces:
  - `HouseholdWhatIf.new(household, params)`. `params` is a hash with string or symbol keys `retire`, `save`, `cpp` and `oas`, each a string or nil.
  - Constants `RETIRE_SHIFTS = (-2..2)`, `SAVE_LIMIT = 500`, `SAVE_STEP = 50`, `CPP_AGES = [60, 65, 70]`, `OAS_AGES = [65, 70]`.
  - Lever readers: `#retire_shift`, `#save_delta` (Integers, 0 when unset or invalid), `#cpp_age` and `#oas_age` (Integer or nil).
  - `#active? -> Boolean`: true when at least one lever changes something.
  - Row visibility: `#retire_lever?` (anyone not yet retired), `#save_lever?` (anyone with an account), `#cpp_lever?` and `#oas_lever?` (anyone with that benefit).
  - `#retirement_age_for(user) -> Integer` and `#earliest_retirement_year -> Integer | nil`.
  - `#what_if_params -> Hash` in the `WhatIf` params shape: `{ users: { '<id>' => { retirement_age:, monthly_savings_delta: } }, benefits: { '<id>' => { start_age: } } }`.
  - `#notes -> Array<HouseholdWhatIf::Note>`, where `Note = Data.define(:benefit, :start_age)` and `Note#text` returns e.g. `"Jane's CPP starts at 62, at retirement."`.
  - `#warnings -> Array<String>` (delegates to `WhatIf#warnings`).
  - `#projection -> Projection::Household`.

Rules (from the spec):
- **Retire:** anyone not yet retired in the current year (`Time.zone.now.year`) gets `retirement_age + shift`, floored at their current age. Retired people keep their planned age.
- **Save:** split `save_delta` evenly between the people who have at least one account. The remainder goes to the first people in `household.users` order, so the shares add up exactly.
- **CPP/OAS:** a chosen age is set on every benefit of that type in the household. If the chosen age is before that person's what-if retirement age, use `[retirement_age, benefit.latest_start_age].min` instead. If that age is now at or after retirement, record a `Note`. Otherwise pass it through, and `WhatIf#warnings` will flag it. "Plan" (nil) never touches a benefit.
- **Active:** true when the shift changes at least one person's age, `save_delta` is nonzero and somebody has an account, or a chosen benefit age differs from at least one benefit's planned `start_age`.

- [ ] **Step 1: Write the failing tests** in `test/models/household_what_if_test.rb`. Use the `non_retired` household (John born 1980 and Jane born 1981, both retiring at 65; John has `cpp_john` and `oas_john`, Jane has no benefits; both have accounts). Also use `retired` (Bob and Sue) and `single` (Alex). Tests:
  - `'no params is not active and passes no overrides'`: `refute active?` and `what_if_params == { users: {}, benefits: {} }`.
  - `'invalid params are treated as the plan'`: `{ retire: '99', save: 'abc', cpp: '61', oas: '60' }` → `retire_shift == 0`, `save_delta == 0`, `cpp_age.nil?`, `oas_age.nil?`, `refute active?`. `save: '125'` (not a multiple of 50) → 0.
  - `'retire shift moves every working person'`: `retire: '2'` → `retirement_age_for(john) == 67` and the same for Jane. `what_if_params[:users][john.id.to_s][:retirement_age] == 67`.
  - `'retire shift never moves retirement before current age'`: `john.update!(retirement_age: john.age_in_year(Time.zone.now.year) + 1)`, then `retire: '-2'` → `retirement_age_for(john) == john.age_in_year(Time.zone.now.year)`.
  - `'retire shift skips retired people and the lever hides when all are retired'`: `retired` household, `retire: '2'` → `retirement_age_for(bob) == bob.retirement_age`, `refute retire_lever?`, `refute active?`.
  - `'save splits evenly and the shares add to the total'`: `save: '-500'` on a household with three account holders (add a third user with an account in the test) → the deltas sum to -500 and differ by at most 1. Two people with `save: '500'` → 250 each.
  - `'save skips people without accounts'`: `jane.accounts.destroy_all`, `save: '500'` → John's delta is 500, Jane has none. `single` household with no accounts → `refute save_lever?`.
  - `'cpp age applies to every cpp benefit'`: `cpp: '70'` → `what_if_params[:benefits][cpp_john.id.to_s][:start_age] == 70`, `assert active?`. `cpp: '65'` (equal to the plan) → `refute active?`.
  - `'cpp before retirement starts at retirement with a note'`: `john.update!(retirement_age: 62)` and `cpp: '60'` → start_age 62. `notes.map(&:text) == ["John's CPP starts at 62, at retirement."]`. `warnings` is empty.
  - `'benefit age is capped at its latest start age'`: `john.update!(retirement_age: 72)`, `cpp: '60'` → start_age 70, no note, and `warnings` is not empty.
  - `'rows hide for missing benefits'`: `single` household → `refute cpp_lever?` and `refute oas_lever?`. `cpp: '70'` → `refute active?`.
  - `'earliest retirement year follows the shift'`: `retire: '1'` → `earliest_retirement_year == john.birth_year + 66`.

- [ ] **Step 2: Run the tests to verify they fail**
  Run: `bin/rails test test/models/household_what_if_test.rb`
  Expected: errors with `NameError: uninitialized constant HouseholdWhatIf`.

- [ ] **Step 3: Implement `HouseholdWhatIf`** in `app/models/household_what_if.rb` to the interface and rules above. Parse each lever with `Integer(value, exception: false)` and accept it only if it's in its set. Memoize the derived hashes. Add a header comment in the style of `app/models/what_if.rb` explaining the four levers and the before-retirement rule.

- [ ] **Step 4: Run the tests to verify they pass**
  Run: `bin/rails test test/models/household_what_if_test.rb`
  Expected: all pass, 0 failures.

- [ ] **Step 5: Commit**
  ```bash
  git add app/models/household_what_if.rb test/models/household_what_if_test.rb
  git commit -m "Add HouseholdWhatIf to translate household-wide what-if levers"
  ```

---

### Task 2: Dashboard what-if data

**Files:**
- Modify: `app/controllers/dashboards_controller.rb`
- Test: `test/controllers/dashboards_controller_test.rb`

**Interfaces:**
- Consumes: `HouseholdWhatIf` (Task 1): `#active?`, `#warnings`, `#projection` and `#earliest_retirement_year`.
- Produces these instance variables for the views (Tasks 3 and 4):
  - `@what_if`: the `HouseholdWhatIf`, always set.
  - `@what_if_shown`: Boolean, `@what_if.active? && @what_if.warnings.none?`.
  - `@what_if_account_data`: same shape as `@account_data`, or `nil`.
  - `@income_labels`: Array of years. It's the plan's years, or the union of plan and what-if years when shown, sorted.
  - `@income_data` and `@real_income_data`: as today, but indexed over `@income_labels`, with `nil` where a period doesn't cover that year.
  - `@what_if_income_data` and `@what_if_real_income_data`: the same shape, or `nil`.
  - `@what_if_summary`: same keys as `@summary`, or `nil`.

- [ ] **Step 1: Write the failing tests** in `test/controllers/dashboards_controller_test.rb`:
  - `'no what-if params builds no what-if data'`: `get dashboard_path`, then `assert_nil` on `data-chart-what-if-account-data-value` (attribute absent) on `#net_worth_projection`.
  - `'junk what-if params are treated as the plan'`: `get dashboard_path(retire: 99, save: 'abc', cpp: 61)`, then `assert_response :success` and the attribute is absent.
  - `'what-if params add what-if chart data'`: `get dashboard_path(save: 500)`. The parsed `data-chart-what-if-account-data-value` has the same account names as `data-chart-account-data-value`, and its John account data differs.
  - `'income labels cover both plan and what-if years'`: `get dashboard_path(retire: -2)`. The labels from `data-income-chart-labels-value` start at 2044 (Jane retires at 63 in 2044). In `data-income-chart-income-data-value`, `total_income[0]` is `nil`, because the plan starts in 2046.

  Tasks 3 and 4 add the data attributes these tests read, so these tests stay red until Task 3. Commit them together with Task 3's view changes.

- [ ] **Step 2: Refactor the builders to take the projection** in `app/controllers/dashboards_controller.rb`. Signatures:
  - `prepare_account_data(periods)`
  - `build_income_data(periods_by_year, years, &transform)`. The same goes for `build_withdrawal_data`, `build_pension_data`, `build_benefit_data`, `build_employment_data`, `build_income_goal_data` and `build_income_goal_real_data`. Each maps `years` and looks up `periods_by_year[year]`, yielding `nil` when there's no period. Share one helper for that lookup.
  - `prepare_summary(periods, retirement_year)`, plus `avg_retirement_income(periods)` and `net_worth_at_year(periods, year)`.

  `show` calls these for the plan, then, when `@what_if_shown`, for `@what_if.projection.periods` with `@what_if.earliest_retirement_year`. Build `@what_if = HouseholdWhatIf.new(@household, params.permit(:retire, :save, :cpp, :oas).to_h)`. Keep the existing dashboard tests green: with no levers, the output must be unchanged.

- [ ] **Step 3: Run the existing dashboard tests**
  Run: `bin/rails test test/controllers/dashboards_controller_test.rb`
  Expected: the existing tests pass. The four new ones fail on the missing attributes until Task 3.

---

### Task 3: Results column — frame, what-if data attributes, headline, cards and notes

**Files:**
- Modify: `app/views/dashboards/show.html.erb`
- Test: `test/controllers/dashboards_controller_test.rb`

**Interfaces:**
- Consumes: Task 2's instance variables, `HouseholdWhatIf#notes` and `#warnings` (Task 1).
- Produces:
  - The Turbo Frame `workspace_results`, which Task 4's form targets.
  - `data-chart-what-if-account-data-value` on `#net_worth_projection` (Task 5).
  - `data-income-chart-what-if-income-data-value` and `data-income-chart-what-if-real-income-data-value` on `#income_projection` (Task 5).
  - `data-income-chart-labels-value`, which now holds `@income_labels`.

- [ ] **Step 1: Add the failing view tests:**
  - `'what-if shows a change line on the headline'`: `get dashboard_path(save: 500)`, then `assert_select '#summary_what_if_change', /vs plan/`.
  - `'what-if shows a note when cpp moves to retirement'`: `users(:working_user_john).update!(retirement_age: 62)`, `get dashboard_path(cpp: 60)`, then `assert_select "#what_if_note_benefit_#{benefits(:cpp_john).id}", text: "John's CPP starts at 62, at retirement."`.
  - `'unresolvable what-if shows the warning and no what-if line'`: John retires at 72, `get dashboard_path(cpp: 60)`, then `assert_select '#what_if_warnings'` and the what-if attribute is absent.
  - `'retired household ignores the retire lever'`: act as `users(:retired_user_bob)`, `get dashboard_path(retire: 2)`, then `assert_select '#summary_what_if_change', count: 0`.

- [ ] **Step 2: Run the tests to verify they fail**
  Run: `bin/rails test test/controllers/dashboards_controller_test.rb`
  Expected: the new tests and Task 2's tests fail on missing elements and attributes.

- [ ] **Step 3: Update `show.html.erb`.** Replace `<div class="column" id="workspace_results">` with `turbo_frame_tag 'workspace_results', class: 'column'`.

  At the top of the frame:
  - Render one `notification is-info is-light` per note, with id `what_if_note_benefit_<benefit id>` and `note.text`.
  - Or, when `@what_if.active?` and there are warnings, render `notification is-warning is-light` with id `what_if_warnings`, listing them. Reuse the old page's copy: "Invalid age selection" and "The chart below shows your current plan."

  When `@what_if_shown`:
  - The headline shows the what-if net worth at the what-if year, with a `<p id="summary_what_if_change">` line: `↑`/`↓` plus `number_to_currency(delta.abs, precision: 0)` plus "vs plan", using `has-text-success` or `has-text-danger`. When the delta is 0, show "same as your plan".
  - The Years to Retirement and Avg. Retirement Income cards show the what-if value and a change line, with ids `summary_years_to_retirement_change` and `summary_retirement_income_change`. The years delta reads like "+2 years vs plan".

  Add the three what-if data attributes only when `@what_if_shown`.

- [ ] **Step 4: Run the tests to verify they pass**
  Run: `bin/rails test test/controllers/dashboards_controller_test.rb`
  Expected: all pass, including Task 2's.

- [ ] **Step 5: Commit**
  ```bash
  git add app/controllers/dashboards_controller.rb app/views/dashboards/show.html.erb test/controllers/dashboards_controller_test.rb
  git commit -m "Show the what-if projection in the dashboard results"
  ```

---

### Task 4: The What-If panel

**Files:**
- Create: `app/views/dashboards/_what_if.html.erb`
- Modify: `app/views/dashboards/show.html.erb` (render the partial below `inputs` in the left column, outside the frame)
- Test: `test/controllers/dashboards_controller_test.rb`

**Interfaces:**
- Consumes: `@what_if` (Task 1's readers and `*_lever?` predicates), the `workspace_results` frame (Task 3), and the existing `simulation-form` and `disclosure` Stimulus controllers.
- Produces: the form `#what_if_form`, with fields named `retire`, `save`, `cpp` and `oas`.

Markup: a `<details class="workspace-section" id="what_if_panel" data-controller="disclosure">`, with an `open` attribute when `@what_if.active?`. The summary is "What If?", plus "Active" in grey when active. Inside:

- `form_with url: dashboard_path, method: :get, id: 'what_if_form'`, with `data: { controller: 'simulation-form', turbo_frame: 'workspace_results', turbo_action: 'advance', action: 'change->simulation-form#schedule input->simulation-form#schedule' }`.
- Rows. Each row is shown only when its `*_lever?` is true:
  - `what_if_retire_shift`: radios for −2, −1, Plan (value 0), +1 and +2, styled as Bulma `buttons has-addons`.
  - `what_if_save_delta`: `range_field :save` with min -500, max 500, step 50, plus `<output id="what_if_save_value">` showing "$0/month".
  - `what_if_cpp_age`: radios for Plan (blank), 60, 65 and 70.
  - `what_if_oas_age`: radios for Plan (blank), 65 and 70.
- `link_to 'Reset', dashboard_path, id: 'what_if_reset', class: 'button is-light is-small', data: { turbo_frame: '_top' }`.
- The selected state comes from `@what_if`'s readers, so an invalid param shows as Plan.

- [ ] **Step 1: Write the failing tests:**
  - `'what-if panel renders collapsed with plan selected'`: `get dashboard_path`, then `assert_select '#what_if_panel:not([open])'`, `assert_select '#what_if_form input[name=retire][value="0"][checked]'` and `assert_select '#what_if_save_delta input[name=save][value="0"]'`.
  - `'what-if panel opens and reflects active levers'`: `get dashboard_path(retire: 2, cpp: 70)`, then `assert_select '#what_if_panel[open]'`, `input[name=retire][value="2"][checked]` and `input[name=cpp][value="70"][checked]`.
  - `'what-if panel hides rows the household cannot use'`: act as `users(:single_user)`, `get dashboard_path`, then `assert_select '#what_if_cpp_age', count: 0` and `assert_select '#what_if_oas_age', count: 0`. Act as `users(:retired_user_bob)` → `assert_select '#what_if_retire_shift', count: 0`.

- [ ] **Step 2: Run the tests to verify they fail**
  Run: `bin/rails test test/controllers/dashboards_controller_test.rb`
  Expected: the three new tests fail, because `#what_if_panel` isn't found.

- [ ] **Step 3: Build `_what_if.html.erb`** as described above and render it in `show.html.erb` after `render "inputs"`, wrapped in a `box p-0 workspace-inputs mt-4` container with id `what_if_box`, so it matches the input panel. Update the `<output>` live while dragging. Add a `save-output` target and action to `simulation-form` only if `simulation_form_controller.js` stays small; otherwise use a separate tiny controller.

- [ ] **Step 4: Run the tests to verify they pass**
  Run: `bin/rails test test/controllers/dashboards_controller_test.rb`
  Expected: all pass.

- [ ] **Step 5: Commit**
  ```bash
  git add app/views/dashboards/_what_if.html.erb app/views/dashboards/show.html.erb app/javascript/controllers test/controllers/dashboards_controller_test.rb
  git commit -m "Add the What-If panel to the dashboard"
  ```

---

### Task 5: Dashed what-if series on the charts

**Files:**
- Modify: `app/javascript/utils/chart_theme.js`
- Modify: `app/javascript/controllers/chart_controller.js`
- Modify: `app/javascript/controllers/income_chart_controller.js`
- Modify: `app/javascript/controllers/disclosure_controller.js` (only if Review Focus item 5 fails)

**Interfaces:**
- Consumes: the data attributes from Task 3.
- Produces: `export const WHAT_IF_COLOR = "#e5e7eb"` and `export const WHAT_IF_DASH = 6` in `chart_theme.js`.

There are no JavaScript tests in this repo. The verification is manual.

- [ ] **Step 1: Net Worth chart.** Add `whatIfAccountData: { type: Array, default: [] }`. When it's non-empty, filter it by the selected person exactly as `getFilteredData` filters `accountDataValue`, sum it per period, and append `{ name: "What-if", type: "line", data }`. Extend `strokeWidths`, `fillOpacities` (0), `fillTypes` ("solid") and `colors` (`WHAT_IF_COLOR`). Add `dashArray` with 0 for existing series and `WHAT_IF_DASH` for the what-if one. Set `stackOnlyBar: true` on the chart so the what-if line isn't stacked onto the bars.

- [ ] **Step 2: Income chart.** Add `whatIfIncomeData` and `whatIfRealIncomeData` (`{ type: Object, default: {} }`). Split `getFilteredData` so the filtering runs on a given income-data object. When the what-if data for the current mode is non-empty, compute its filtered total the same way (gross or net, all or one person). In `createSummaryChart`, append `{ name: "What-if", data }` with `WHAT_IF_COLOR` and the `WHAT_IF_DASH` dash. The breakdown chart is unchanged.

- [ ] **Step 3: Disclosure state.** Check that `disclosure_controller.js` doesn't close `#what_if_panel` when it renders with `open` while a saved "closed" state exists. If it does, skip restoring a saved state when the element arrives with `open` and has `data-disclosure-force-open-value="true"`, and set that value in the partial when active.

- [ ] **Step 4: Manual check.** Ask the user to run `bin/dev` in their own shell. Then check, with the Playwright MCP tools if available, at `http://localhost:3000`:
  1. Retire +2, then save +$500. A dashed "What-if" line appears on both charts, the headline shows "↑ … vs plan", and the URL updates.
  2. Switch the person filters, Gross/Net and Today's $. The what-if line follows each one.
  3. Retire −2. The income chart starts earlier, and the plan line shows a gap rather than a drop to 0.
  4. Edit an account balance and save. The levers and the what-if line survive.
  5. Reset. Everything returns to the plan view.

- [ ] **Step 5: Commit**
  ```bash
  git add app/javascript
  git commit -m "Draw the what-if projection as a dashed line on the dashboard charts"
  ```

---

### Task 6: Full verification

- [ ] **Step 1:** Run `bin/rails test`. Expected: 0 failures, 0 errors.
- [ ] **Step 2:** Run `bin/rubocop`. Expected: no offenses. (`bin/rubocop -a` for autocorrectable ones; commit any fixes with "Fix RuboCop offenses".)
- [ ] **Step 3:** Run `bin/brakeman -q --no-pager`. Expected: no new warnings.
