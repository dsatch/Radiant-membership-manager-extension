require "test_helper"
require "json"
require "open3"
require "rbconfig"

class ProductsNoticeTest < Minitest::Test
  include RadiantMembershipManager
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  N = ProductsNotice

  ORG = { "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz",
          "membership.secretary_group_id" => "219", "membership.back_office_emails" => "admin@nzffa.org.nz, office@nzffa.org.nz",
          "membership.member_id_label" => "Membership ID" }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def organisation = Organisation.from_settings(ORG)

  def product(id, name, quantity, price = 10) = Line.new(kind: :product, key: id, description: name, quantity:, unit_amount: price)

  # Renders NZFFA's old view (a copy in test/legacy/nzffa) in a separate
  # Ruby, with ERB as ActionMailer ran it, on an order whose product lines
  # are named as the old Order named them: "2x Timber guide (3)".
  def old_body(products, name:, membership_id:, order_id:, address:)
    script = <<~'RUBY'
      require "erb"
      require "json"
      data = JSON.parse(ARGV[1])
      Product = Struct.new(:id, :name) do
        def self.find(id) = new(id.to_i, $products.fetch(id.to_s))
      end
      $products = data["products"].to_h { |id, name, _| [id.to_s, name] }
      Line = Struct.new(:kind, :particular)
      Order = Struct.new(:id, :extra_product_order_lines)
      Reader = Struct.new(:name, :nzffa_membership_id, :postal_address)
      @order = Order.new(data["order_id"], data["products"].map { |id, name, qty| Line.new("extra_product", "#{qty}x #{name} (#{id})") })
      @reader = Reader.new(data["name"], data["membership_id"], data["address"])
      print ERB.new(File.read(ARGV[0]), trim_mode: "-").result(binding)
    RUBY
    data = { products:, name:, membership_id:, order_id:, address: }
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, File.join(OLD, "back_office_mailer/order_with_extra_products_paid.erb"),
                                      JSON.generate(data))
    assert status.success?, err
    out
  end

  def notice(products, **details)
    N.new(organisation:, products: products.map { |id, name, qty| product(id, name, qty) }, **details)
  end

  def test_the_body_matches_the_old_view
    details = { name: "Ann Smith", membership_id: "1234", order_id: 77, address: "12 Main Road\nRotorua 3010" }
    [[[3, "Timber guide", 2]], [[3, "Timber guide", 1], [5, "Map of New Zealand", 4]]].each do |products|
      old, new = old_body(products, **details), notice(products, **details).body
      assert_equal old.inspect, new.inspect, products.inspect
    end
  end

  def test_the_email
    n = notice([[3, "Timber guide", 2]], name: "Ann Smith", membership_id: "1234", order_id: 77, address: "")
    assert_equal ["admin@nzffa.org.nz", "office@nzffa.org.nz"], n.to
    assert_equal "NZFFA <noreply@nzffa.org.nz>", n.from
    assert_equal "An order with extra products has just been paid", n.subject
    old = File.read(File.join(OLD, "back_office_mailer.rb"))
    assert_includes old, %(subject    "An order with extra products has just been paid"\n    recipients ['admin@nzffa.org.nz'])
    label = Organisation.from_settings(ORG.merge("membership.member_id_label" => "Member number"))
    assert_includes N.new(organisation: label, products: [], name: "A", membership_id: "9", order_id: 1, address: "").body, "\nMember number: 9\n"
  end

  def test_only_product_lines_are_listed_and_a_notice_is_due_only_with_them
    level = Line.new(kind: :level, key: "small", description: "Small", unit_amount: 50)
    lines = [level, product(3, "Timber guide", 2)]
    assert N.due?(lines)
    refute N.due?([level])
    body = N.new(organisation:, products: lines, name: "A", membership_id: "1", order_id: 1, address: "").body
    assert_equal ["  2 x Timber guide"], body.lines.grep(/ x /).map(&:chomp)
    assert_includes File.read(File.join(OLD, "order.rb")), "    if has_extra_products?\n      BackOfficeMailer.deliver_order_with_extra_products_paid"
  end

  # The old view read each line's quantity and product id back out of its
  # name with a pattern that takes one digit of each: it misread 12 copies
  # as 2, and failed on product 10 or above. Lines now carry both.
  def test_quantities_and_product_ids_above_nine
    assert_includes File.read(File.join(OLD, "back_office_mailer/order_with_extra_products_paid.erb")), 'r=Regexp.new /(\d)x.*\((\d)\)/'
    assert_includes old_body([[3, "Timber guide", 12]], name: "A", membership_id: "1", order_id: 1, address: ""), "  2 x Timber guide"
    assert_raises(Minitest::Assertion) { old_body([[10, "Poster", 1]], name: "A", membership_id: "1", order_id: 1, address: "") }
    body = notice([[3, "Timber guide", 12], [10, "Poster", 1]], name: "A", membership_id: "1", order_id: 1, address: "").body
    assert_equal ["  12 x Timber guide", "  1 x Poster"], body.lines.grep(/ x /).map(&:chomp)
  end
end
