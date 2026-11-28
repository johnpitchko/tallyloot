module WhatIfHelper
  # A "↑ $42,000 vs plan" line under a dashboard number while a what-if is shown.
  def what_if_money_change(id, delta)
    return tag.p('same as your plan', id:, class: 'is-size-7 has-text-grey') if delta.zero?

    tag.p("#{delta.positive? ? '↑' : '↓'} #{number_to_currency(delta.abs, precision: 0)} vs plan",
          id:, class: "is-size-7 #{delta.positive? ? 'has-text-success' : 'has-text-danger'}")
  end

  # Retiring later isn't better or worse, so years are shown without a colour.
  def what_if_years_change(id, delta)
    text = delta.zero? ? 'same as your plan' : "#{format('%+d', delta)} #{'year'.pluralize(delta.abs)} vs plan"
    tag.p(text, id:, class: 'is-size-7 has-text-grey')
  end
end
