# HouseholdWhatIf is the dashboard's simple what-if: four household-wide levers
# translated into the per-person params WhatIf already understands.
#
#   retire — shift every working person's retirement age by -2..2 years
#   save   — change the household's monthly savings by -500..500 (steps of 50),
#            split evenly between the people who have an account
#   cpp    — start every CPP benefit at 60, 65 or 70
#   oas    — start every OAS benefit at 65 or 70
#
# Any other value means "plan" for that lever. Retired people keep their age,
# and a shift never moves a retirement before the person's current age.
#
# Benefits already being paid can't be re-timed, so the CPP/OAS levers only
# touch benefits that start in a future year.
#
# WhatIf refuses a benefit that starts before retirement. When a chosen CPP/OAS
# age would do that (or is below the person's current age), the benefit starts
# at the later of the two instead, capped at the benefit's latest start age, and
# #notes explains the change. Conflicts the cap can't resolve are left for
# WhatIf#warnings.
class HouseholdWhatIf
  RETIRE_SHIFTS = (-2..2)
  SAVE_LIMIT = 500
  SAVE_STEP = 50
  CPP_AGES = [60, 65, 70].freeze
  OAS_AGES = [65, 70].freeze

  # reason is :retirement (moved to the what-if retirement age) or :current_age
  # (the person is already past the chosen age).
  Note = Data.define(:benefit, :start_age, :reason) do
    def text
      name = benefit.user.name
      when_text = reason == :current_age ? "#{name}'s age now" : 'at retirement'
      "#{name}'s #{benefit.name} starts at #{start_age}, #{when_text}."
    end
  end

  attr_reader :retire_shift, :save_delta, :cpp_age, :oas_age

  def initialize(household, params)
    @household = household
    parse_levers(params.to_h.with_indifferent_access)
  end

  def active?
    retirement_changed? || savings_changed? || benefits_changed?
  end

  def retire_lever? = working_users.any?
  def save_lever? = savers.any?
  def cpp_lever? = adjustable_benefits.any? { |b| b.is_a?(Benefit::Cpp) }
  def oas_lever? = adjustable_benefits.any? { |b| b.is_a?(Benefit::Oas) }

  def retirement_age_for(user)
    return user.retirement_age unless working_users.include?(user)

    [user.retirement_age + retire_shift, user.age_in_year(current_year)].max
  end

  def earliest_retirement_year
    users.map { |u| u.birth_year + retirement_age_for(u) }.min
  end

  def what_if_params
    @what_if_params ||= {
      users: users_params,
      benefits: benefit_overrides.transform_values { |age| { start_age: age } },
    }
  end

  def notes
    @notes ||= benefit_overrides.filter_map do |id, age|
      benefit = household_benefits.find { |b| b.id.to_s == id }
      next unless age > chosen_age(benefit) && age >= earliest_benefit_age(benefit.user)

      Note.new(benefit:, start_age: age, reason: note_reason(benefit.user))
    end
  end

  delegate :warnings, :projection, to: :what_if

  private

  def parse_levers(params)
    @retire_shift = parse(params[:retire]) { |v| RETIRE_SHIFTS.cover?(v) } || 0
    @save_delta = parse(params[:save]) { |v| v.abs <= SAVE_LIMIT && (v % SAVE_STEP).zero? } || 0
    @cpp_age = parse(params[:cpp]) { |v| CPP_AGES.include?(v) }
    @oas_age = parse(params[:oas]) { |v| OAS_AGES.include?(v) }
  end

  def parse(value)
    number = Integer(value.to_s, exception: false)
    number if number && yield(number)
  end

  def what_if
    @what_if ||= WhatIf.new(@household, what_if_params)
  end

  def current_year = Time.zone.now.year
  def users = @users ||= @household.users.to_a
  def working_users = @working_users ||= users.reject { |u| u.retired_as_of?(current_year) }
  def savers = @savers ||= users.select { |u| u.accounts.any? }
  def household_benefits = @household_benefits ||= @household.benefits.includes(:user).to_a
  def current_age(user) = user.age_in_year(current_year)

  # A benefit already being paid can't be re-timed, so only future starts are levers.
  def adjustable_benefits
    @adjustable_benefits ||= household_benefits.select { |b| b.start_year > current_year }
  end

  def note_reason(user) = current_age(user) > retirement_age_for(user) ? :current_age : :retirement

  # A benefit can't start before retirement or before the person's current age.
  def earliest_benefit_age(user) = [retirement_age_for(user), current_age(user)].max

  def retirement_changed?
    working_users.any? { |u| retirement_age_for(u) != u.retirement_age }
  end

  def savings_changed? = save_delta.nonzero? && save_lever?

  def benefits_changed?
    benefit_overrides.any? { |id, age| household_benefits.find { |b| b.id.to_s == id }.start_age != age }
  end

  def users_params
    shares = savings_shares
    users.each_with_object({}) do |user, h|
      params = {}
      params[:retirement_age] = retirement_age_for(user) if retirement_age_for(user) != user.retirement_age
      params[:monthly_savings_delta] = shares[user] if shares[user]
      h[user.id.to_s] = params if params.any?
    end
  end

  # Even split; the remainder goes to the first savers so the shares add up.
  def savings_shares
    return {} if save_delta.zero? || savers.empty?

    base, remainder = save_delta.divmod(savers.size)
    savers.each_with_index.to_h { |user, i| [user, base + (i < remainder ? 1 : 0)] }
  end

  def benefit_overrides
    @benefit_overrides ||= adjustable_benefits.each_with_object({}) do |benefit, h|
      age = chosen_age(benefit)
      next unless age

      earliest = earliest_benefit_age(benefit.user)
      h[benefit.id.to_s] = age < earliest ? [earliest, benefit.latest_start_age].min : age
    end
  end

  def chosen_age(benefit)
    case benefit
    when Benefit::Cpp then cpp_age
    when Benefit::Oas then oas_age
    end
  end
end
