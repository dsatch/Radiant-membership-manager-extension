$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "radiant_membership_manager"
require "minitest/autorun"

module MembershipFixtures
  include RadiantMembershipManager

  # Specialty Timbers' current set-up, expressed as fees.
  def stnz_fees
    [
      Fee.new(key: "small", name: "Small business", annual_price: 50, account_codes: { current: "4-1400", advance: "2-3350" }),
      Fee.new(key: "medium", name: "Medium business", annual_price: 100, account_codes: { current: "4-1402", advance: "2-3350" }),
      Fee.new(key: "large", name: "Large business", annual_price: 200, account_codes: { current: "4-1403", advance: "2-3350" }),
      Fee.new(key: "admin", name: "Admin levy", annual_price: 34, kind: :add_on, required: true,
              waived_for_life_members: true, account_codes: { current: "4-1000", advance: "2-3300" }),
      Fee.new(key: "marketplace", name: "Marketplace listing", annual_price: 60, kind: :add_on,
              account_codes: { current: "4-1500", advance: "2-3360" })
    ]
  end

  def calculator(proration: Proration::Quarterly.new)
    PriceCalculator.new(fees: stnz_fees, proration:)
  end

  def amounts(draft)
    draft.lines.to_h { |line| [line.key, line.amount] }
  end

  def d(string) = Date.parse(string)
end
