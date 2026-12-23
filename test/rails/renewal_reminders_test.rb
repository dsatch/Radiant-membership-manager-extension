require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  class RenewalRemindersPagesTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    def pay(reader, year)
      subscribe(reader, year)
      sub = reader.subscriptions.reload.max_by(&:id)
      order = sub.order || Order.create!(subscription: sub, amount: 50)
      order.update_columns(paid_on: Date.new(2026, 1, 5))
      sub
    end

    setup do
      Subscription.where(expires_on: Date.new(2026, 12, 31)).destroy_all
      travel_to Time.zone.local(2026, 11, 14, 9)
      settings("membership.website" => "https://www.example.org", "membership.short_name" => "Growers")
      pay(@bo, 2026)
      pay(@noemail, 2026)
    end

    test "the reminder, with links that sign the member in" do
      result = RenewalReminderRun.new.deliver
      assert_equal [[@bo], []], [result.sent, result.failed]
      mail = sent.sole
      assert_equal ["bo@example.nz"], mail.to
      assert_equal "Your Growers subscription will expire in 47 days", mail.subject
      assert_match "text/html", mail.content_type
      body = Nokogiri::HTML5(mail.body.decoded)
      assert_includes body.text, "Dear Bo Grower,"
      links = body.css("a").map { _1["href"] }
      assert_equal %w[/subscriptions/renew /subscriptions/print_renewal], links.map { URI(_1).path }
      assert(links.all? { _1.start_with?("https://www.example.org/") })
      get URI(links.first).request_uri
      assert_response :success
      assert_select "form"
    end

    test "nobody whose renewal is free, and one failure doesn't stop the rest" do
      cy = @cy.tap { pay(_1, 2026) }
      run = RenewalReminderRun.new
      quote = run.pricing.method(:quote)
      run.pricing.define_singleton_method(:quote) { |reader, form| reader == cy ? Struct.new(:total).new(BigDecimal(0)) : quote.call(reader, form) }
      assert_equal [@bo], run.due.map(&:first)

      run = RenewalReminderRun.new
      assert_equal [@bo, cy].sort_by(&:id), run.due.map(&:first)
      run.due.find { |reader, _| reader == @bo }.first.define_singleton_method(:email) { raise "no address" }
      result = run.deliver
      assert_equal [[cy], [@bo]], [result.sent, result.failed.map(&:first)]
    end
  end
end
