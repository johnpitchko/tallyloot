# Dashboard What-If Panel — Design

**Date:** 2026-11-28
**Status:** Draft, pending approval

## Intent

Bring back the "What If?" feature, but on the main dashboard and in a much
simpler form. The user moves a few general, household-wide levers ("retire two
years later", "save $500 a month more", "take CPP at 70") and sees right away
how the projection changes against their plan. Nothing is saved.

The old What-If page (`/what_if`) still works but its menu link is hidden.
Each person had their own set of levers on that page. That's more control than
this feature wants: the dashboard is a single page, and approachability comes
first (see CLAUDE.md, "Design Philosophy").

## Goals

- A **What If?** panel in the left column, directly below `#workspace_inputs`.
- Four household-wide levers: retirement shift, monthly savings change, CPP
  start age, OAS start age.
- The results show on the existing dashboard: a dashed what-if line on the Net
  Worth and Income charts, and the what-if values plus their change vs. the
  plan in the headline and summary cards.
- Lever changes update the results without a full page reload.
- An active what-if survives saving an input-panel edit, a browser refresh,
  Back, and bookmarking.

## Non-goals

- Per-person levers. All four levers apply to everyone in the household.
- DB pension timing, work-in-retirement end age, glidepath or income-goal
  levers. They stay on the old page.
- Saving a what-if, or turning a what-if into the plan.
- Changes to the Crossover Point chart.
- Removing the old `/what_if` page or its route. Whether to delete it is a
  separate decision.
- The "What's driving this?" insights from the old page.

## Anti-goals

- **The panel must not turn into the old page.** If it needs a section per
  person or more than four controls, the design has failed.
- **It must not bring up a blank chart and an error.** A combination of levers
  the engine can't model gets resolved and explained (see "CPP/OAS before
  retirement"), not refused.
- **No second copy of the financial math.** All numbers come from the existing
  projection engine on the server.

## Approaches

1. **Levers in the URL; the results column reloads in a Turbo Frame (chosen).**
   The panel is a GET form to the dashboard. Its values become query
   parameters, e.g. `/?retire=2&save=500&cpp=70&oas=`. A translator turns
   them into the per-person parameters `WhatIf` already accepts. The dashboard
   computes a second projection and passes the charts a what-if series. The
   input panel's saves end in `turbo_stream.refresh`, which reloads the
   current URL, so the levers carry over for free.
2. **Computing in the browser.** Rejected: the projection engine is Ruby, so
   this would mean a JavaScript copy of the financial math.
3. **A separate endpoint that streams replacement charts.** Rejected: more
   moving parts for the same result. It also loses the levers when an input
   save refreshes the page.

The user chose approach 1.

## Design

### The panel

```
What If?                                   ▾
  Retire     [ −2 ] [ −1 ] [ Plan ] [ +1 ] [ +2 ]  years
  Save       [ −$500 ──●────── +$500 ]  $0/month
  CPP at     [ Plan ] [ 60 ] [ 65 ] [ 70 ]
  OAS at     [ Plan ] [ 65 ] [ 70 ]
  [Reset]
```

- It's a `<details>` section in the same style as the input panel's sections
  (`workspace-section`, `disclosure` controller). It's collapsed by default
  unless a lever is active, in which case it renders open.
- **Retire:** a segmented button group of −2, −1, Plan, +1, +2 years. It shifts
  every person's retirement age by that many years.
- **Save:** a change to the household's monthly savings, from −$500 to +$500
  in steps of $50. The current value shows next to the control.
- **CPP at:** Plan, 60, 65, 70. **OAS at:** Plan, 65, 70. "Plan" keeps each
  person's own start age. A number sets that start age for everyone who has
  that benefit. If nobody in the household has CPP (or OAS), that row is
  hidden.
- **Reset** links to the bare dashboard URL.
- A change to any lever submits the form, with the same short debounce as the
  old page's `simulation-form` controller. The form targets a Turbo Frame
  around `#workspace_results` and advances the URL
  (`data-turbo-action="advance"`), so the address bar always matches the
  levers.
- Every element gets an `id` (global rule), e.g. `what_if_panel`,
  `what_if_retire_shift`, `what_if_save_delta`, `what_if_cpp_age`,
  `what_if_oas_age`, `what_if_reset`.

### Translating household levers

A new plain Ruby class (working name `HouseholdWhatIf`) takes the household and
the four lever values. It builds the `users`/`benefits` parameter hash `WhatIf`
already accepts, then delegates to `WhatIf`. `WhatIf` and `Simulation` stay
unchanged.

- **Retire shift:** each person's `retirement_age` becomes their planned age
  plus the shift. *(Designer's call:)* the shift skips anyone already retired
  this year, and an earlier shift never moves a retirement before the
  person's current age. Without these rules, +2 would put a retired person
  back to work, and −2 could put a retirement year in the past, which breaks
  the headline's lookup. If everyone in the household is already retired, the
  Retire row is hidden.
- **Save:** the user agreed to treat this as a household total, split evenly
  between people. Each person's share becomes their `monthly_savings_delta`,
  and `WhatIf` then spreads it across that person's contributing accounts, as
  it already does. *(Designer's call:)* the split covers only people who have
  at least one account, because `WhatIf` drops the change for anyone without
  one. If nobody has an account, the Save row is hidden. Rounding is the
  builder's call, but the shares must add up to the household amount.
  Contributions never go below zero; `WhatIf` already enforces that.
- **CPP/OAS:** a chosen age is set as `start_age` on every CPP (or OAS)
  benefit in the household.

#### CPP/OAS before retirement

`WhatIf#warnings` refuses a benefit start age that comes before that person's
retirement age, and the old page then showed only a warning. Here, the
translator avoids the conflict instead:

- If a **chosen** CPP/OAS age is before a person's what-if retirement age, that
  person's benefit starts at their what-if retirement age instead, capped at
  the benefit's latest start age (70 for both).
- A short note says so, e.g. *"Jane's CPP starts at 62, when she retires."*
  One note per adjusted benefit, id `what_if_note_benefit_<benefit id>`.
  *(Designer's call:)* the notes go at the top of the results column, inside
  the Turbo Frame, because only that frame reloads when a lever changes.
  Reloading the panel itself would interrupt a slider drag.
- "Plan" ages are never adjusted. That matches what the user agreed to, and
  it's the same behaviour as the old page.
- If capping at 70 still leaves the age before retirement (someone retiring
  after 70), the builder can let it through rather than adding a warning.
  `WhatIf#warnings` would still flag it, so the translator must hand `WhatIf`
  only the conflicts it can't resolve. In that case, show the old warning
  text in place of a note (same spot, top of the results column) and draw no
  what-if line.

### Parameters

| Param | Values | Absent or invalid means |
|---|---|---|
| `retire` | -2..2 | 0 (plan) |
| `save` | -500..500, multiple of 50 | 0 |
| `cpp` | 60, 65, 70 | plan |
| `oas` | 65, 70 | plan |

Values outside these sets are ignored (treated as the plan), not clamped. A
what-if is **active** when any lever differs from the plan. When no lever is
active, the dashboard renders exactly as it does today, with no second
projection.

### Dashboard results

`DashboardsController#show` reads the levers. When a what-if is active, it
runs the what-if projection and builds the what-if data from its periods, in
the same shape as the plan data. The existing data-building methods should be
reused for both projections rather than duplicated.

- **Net Worth chart:** the stacked account bars stay as the plan. A dashed
  "What-if" net worth line is added. The chart's person filter must work on
  it, so pass the what-if account data per account (with `user_id`) and sum
  it the same way the plan line is summed.
- **Income chart:** the plan bars and line stay. A dashed "What-if" total
  income line is added, and it follows the Gross/Net, Future/Today's $ and
  person-filter toggles. The chart covers full retirement onward (CLAUDE.md,
  "Income Projection Scope"). A retire shift moves that start year, so the
  x-axis becomes the union of the plan's and the what-if's years, as in
  `WhatIfsController#build_income_chart_data`. Years one side doesn't cover
  show as gaps, not zeros.
- **Headline** (net worth when the first person retires): shows the what-if
  value at the what-if retirement year, with a change line such as
  "↑ $42,000 vs plan". The sentence's year follows the what-if.
- **Summary cards:** Years to Retirement and Avg. Retirement Income show the
  what-if value and the change. Net Worth Today and Income Goal can't change,
  so they stay as they are.
- A what-if colour and dashed style is added to `utils/chart_theme`, used by
  both charts.

### Interaction with the input panel

Saving any input-panel edit refreshes the page at the current URL, so the
what-if carries over and is recalculated against the updated plan. Nothing
else is needed.

## Testing

- Model tests for the translator: the retire shift (including skipping
  retired people and the current-age floor, using the `retired` fixtures),
  the even savings split (including odd amounts, a one-person household, and
  a person with no accounts), CPP/OAS set across the
  household, the before-retirement adjustment and its note, the cap at 70,
  ignoring invalid params, and "no lever active".
- Controller/integration tests for the dashboard: no what-if when there are
  no params; the what-if data, headline change and notes when levers are set;
  invalid params treated as the plan.
- No new system tests (global rule: system tests are smoke tests only).

## Left to the builder

- Markup and Bulma classes for the segmented buttons and the slider.
- Whether the what-if chart data goes in new Stimulus values or extends the
  existing ones.
- Rounding of the savings split.
- The exact wording of the notes and of the change lines.
