require "test_helper"

class MagazineTest < Minitest::Test
  include MembershipFixtures

  def tiers
    [MagazineTier.new(key: "new_zealand", name: "New Zealand", price_per_copy: 40, current_account_code: "4-3500", group_id: 11, position: 0),
     MagazineTier.new(key: "australia", name: "Australia", price_per_copy: 55, current_account_code: "4-3500", group_id: 12, position: 1),
     MagazineTier.new(key: "rest_of_world", name: "Rest of world", price_per_copy: 60, current_account_code: "4-3500", group_id: 13, position: 2)]
  end

  def magazine(**changes)
    Magazine.new(name: "Tree Grower", tiers:, member_price: 30, member_account_codes: { current: "4-1500" }, **changes)
  end

  def calc(magazine)
    Levels.new([Level.new(key: "member", name: "Membership", annual_price: 80, current_account_code: "4-1400"),
                Level.new(key: "admin", name: "Admin levy", annual_price: 34, current_account_code: "4-1000",
                          kind: :add_on, required: true, waived_for_life_members: true)],
               magazine:).calculator
  end

  def choice(tier, copies = 1) = Magazine::Choice.new(tier:, copies:)
  def year = Term.year(2027)

  def magazine_lines(draft) = draft.lines.select { |l| l.key.start_with?("magazine") }.map { |l| [l.key, l.description, l.quantity, l.amount] }

  def test_new_organisations_start_with_three_tiers_to_fill_in
    assert_equal ["New Zealand", "Australia", "Rest of world"], Magazine.default_tiers.map(&:name)
    assert_equal %w[new_zealand australia rest_of_world], Magazine.default_tiers.map(&:key)
  end

  def test_the_tiers_name_their_groups
    assert_equal [11, 12, 13], magazine.magazine_group_ids
  end

  # Dean, 31 December 2026: no tiers, and the members' price for everyone.
  def test_an_electronic_magazine
    optional = magazine(electronic: true, member_pricing: :optional, tiers: [], group_id: 9)
    assert_equal [[9], [optional.name]], [optional.magazine_group_ids, optional.offered_tiers.map(&:name)]
    assert_empty magazine_lines(calc(optional).quote(term: year))
    [choice("electronic"), choice("australia", 3)].each do |chosen|
      assert_equal [["magazine-electronic", "Tree Grower", 1, BigDecimal(30)]], magazine_lines(calc(optional).quote(term: year, magazine: chosen))
    end
    assert_equal ["electronic", nil], [optional.tier_for("australia").key, optional.tier_for(nil)]
    assert_nil optional.for_every_member
    %i[flat tier].each do |pricing|
      all = magazine(electronic: true, member_pricing: pricing)
      assert_equal [["magazine", "Tree Grower", 1, BigDecimal(30)]], magazine_lines(calc(all).quote(term: year, magazine: all.for_every_member))
      assert_equal [11, 12, 13], all.magazine_group_ids, "to take people out of them"
    end
    assert_includes Magazine.errors(name: "M", tiers: [], electronic: true, member_pricing: :optional).map(&:last), "needs the members' price"
  end

  def test_an_electronic_magazine_alone
    alone = magazine(electronic: true, without_membership: true, tiers: [])
    draft = calc(alone).quote(term: year, magazine_only: true, magazine: choice("electronic"))
    assert_equal [["magazine-electronic", 30]], draft.lines.map { [_1.key, _1.amount.to_i] }
  end

  # NZFFA's way: one copy at the members' price, wherever they live.
  def test_flat_pricing
    draft = calc(magazine).quote(term: year)
    assert_equal [["magazine", "Tree Grower", 1, BigDecimal(30)]], magazine_lines(draft)
    assert_equal({ current: "4-1500" }, draft.lines.find { |l| l.key == "magazine" }.account_codes)
    draft = calc(magazine).quote(term: year, magazine: choice("australia"))
    assert_equal [["magazine", "Tree Grower", 1, BigDecimal(30)]], magazine_lines(draft), "the tier only says where it goes"
    assert_raises(PriceCalculator::InvalidChoice) { calc(magazine).quote(term: year, magazine: choice("australia", 2)) }
  end

  def test_tier_pricing
    m = magazine(member_pricing: :tier)
    draft = calc(m).quote(term: year, magazine: choice("australia", 2))
    assert_equal [["magazine-australia", "Tree Grower - Australia", 2, BigDecimal(110)]], magazine_lines(draft)
    assert_raises(PriceCalculator::InvalidChoice) { calc(m).quote(term: year) }
  end

  def test_optional_pricing
    m = magazine(member_pricing: :optional)
    assert_empty magazine_lines(calc(m).quote(term: year))
    assert_equal [["magazine-new_zealand", "Tree Grower - New Zealand", 1, BigDecimal(40)]],
                 magazine_lines(calc(m).quote(term: year, magazine: choice("new_zealand")))
  end

  def test_part_years_scale_the_price
    draft = calc(magazine(member_pricing: :tier)).quote(term: Term.new(begins_on: d("2026-06-20"), expires_on: d("2026-12-31")),
                                                        magazine: choice("new_zealand", 3))
    assert_equal [["magazine-new_zealand", "Tree Grower - New Zealand", 3, BigDecimal(60)]], magazine_lines(draft)
  end

  def test_complimentary_readers
    assert_equal BigDecimal(30), magazine_lines(calc(magazine).quote(term: year, base_subscription_free: true))[0][3], "only the base subscription"
    assert_equal BigDecimal(0), magazine_lines(calc(magazine).quote(term: year, complimentary_magazine: true))[0][3]
  end

  def test_magazine_only_has_no_level_or_admin_levy
    m = magazine(without_membership: true)
    draft = calc(m).quote(term: year, magazine_only: true, magazine: choice("rest_of_world", 2))
    assert_equal [["magazine-rest_of_world", "Tree Grower - Rest of world", 2, BigDecimal(120)]],
                 draft.lines.map { |l| [l.key, l.description, l.quantity, l.amount] }
    assert_raises(PriceCalculator::InvalidChoice) { calc(m).quote(term: year, magazine_only: true) }
    assert_raises(PriceCalculator::InvalidChoice) { calc(m).quote(term: year, magazine_only: true, level: "member", magazine: choice("australia")) }
    assert_raises(PriceCalculator::InvalidChoice) { calc(m).quote(term: year, magazine_only: true, add_ons: ["admin"], magazine: choice("australia")) }
  end

  def test_magazine_only_must_be_offered
    assert_raises(PriceCalculator::InvalidChoice) { calc(magazine).quote(term: year, magazine_only: true, magazine: choice("australia")) }
  end

  def test_no_magazine_no_magazine_choices
    assert_raises(PriceCalculator::InvalidChoice) { calc(nil).quote(term: year, magazine: choice("australia")) }
    assert_empty magazine_lines(calc(nil).quote(term: year))
  end

  def test_tiers_no_longer_offered
    m = magazine(member_pricing: :tier, tiers: tiers.map { |t| t.key == "australia" ? t.with(active: false) : t })
    assert_raises(PriceCalculator::InvalidChoice) { calc(m).quote(term: year, magazine: choice("australia")) }
  end

  def test_checks
    errors = Magazine.errors(name: " ", tiers: [MagazineTier.new(key: "NZ", name: "")], member_pricing: :flat)
    assert_includes errors, ["magazine", "needs a name"]
    assert_includes errors, ["magazine", "needs the members' price"]
    assert_includes errors, ["magazine", "needs an account code for the members' price"]
    assert_includes errors, ["NZ", "must be lower-case letters, digits, - and _"]
    assert_includes errors, ["NZ", "needs a name"]
    assert_includes Magazine.errors(name: "M", tiers:, member_pricing: :sometimes), ["magazine", "members' pricing must be one of flat, tier, optional"]
    assert_includes Magazine.errors(name: "M", tiers: [], member_pricing: :tier), ["magazine", "at least one delivery tier must be offered"]
  end

  # Tier prices are only needed when tiers are priced.
  def test_tier_prices_needed_only_when_used
    unpriced = Magazine.default_tiers
    flat = { name: "M", member_price: 30, member_account_codes: { current: "4-1500" } }
    assert_empty Magazine.errors(tiers: unpriced, **flat)
    errors = Magazine.errors(tiers: unpriced, without_membership: true, **flat)
    assert_includes errors, ["australia", "needs a price per copy of 0 or more"]
    assert_includes errors, ["australia", "needs an account code"]
    refute_empty Magazine.errors(name: "M", tiers: unpriced, member_pricing: :optional)
  end
end
