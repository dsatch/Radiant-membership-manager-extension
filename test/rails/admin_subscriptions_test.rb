require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"
require_relative "../support/admin_compared"

module RadiantMembershipManager
  # The admin subscription pages: the list compared with the old one, and
  # what each page does.
  class AdminSubscriptionsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages
    include AdminCompared

    setup do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      stnz_pricing
      Radiant::Config["membership.features.levels?"] = "true"
      @today = Date.current
      admin_sign_in
    end

    def running(**choices)
      paid_subscription(begins_on: @today.beginning_of_year, expires_on: @today.end_of_year, paid_on: @today.beginning_of_year,
                        level: "medium", groups: [@fft.id], **choices)
    end

    def unpaid
      # Next year's: what's left of this one may cost nothing.
      year = Term.year(@today.year + 1)
      paid_subscription(begins_on: year.begins_on, expires_on: year.expires_on, paid_on: nil, level: "small").tap do |sub|
        assert_not sub.paid?, "an unpaid subscription to test with"
      end
    end

    def choices(level: "large", **extra)
      { subscription: { level:, group_ids: [@fft.id.to_s], begins_on: @today.to_s,
                        expires_on: @today.end_of_year.to_s }.merge(extra) }
    end

    test "the list matches the old one, a page of 30 newest first, with page links" do
      sub = running
      other = unpaid
      new, old = both_ways { admin_sign_in; get "/admin/subscriptions" }
      assert_equal 200, new.first
      assert_same_page new, old

      get "/admin/subscriptions"
      assert_select "#subscriptions tbody tr:first-child td.name a", other.id.to_s
      assert_select "#subscriptions tbody tr:last-child a[href='/admin/subscriptions/#{sub.id}/edit']", "Upgrade"
      assert_select "#subscriptions tbody tr:first-child a", { text: "Upgrade", count: 0 }
      assert_select "#subscriptions tbody tr:last-child td", "medium"
      assert_select ".pagination", 0

      31.times { Subscription.create!(reader: @ann, begins_on: @today, expires_on: @today) }
      new, old = both_ways { admin_sign_in; get "/admin/subscriptions?page=2" }
      assert_same_page new, old
      get "/admin/subscriptions?page=2"
      assert_select "#subscriptions tbody tr", 3
      assert_select ".pagination a[href=?]", "/admin/subscriptions?page=1", "1"
      assert_select ".pagination em.current", "2"
    end

    test "an empty list says so" do
      new, old = both_ways { admin_sign_in; get "/admin/subscriptions" }
      assert_same_page new, old
      assert_includes new.last, "No subscriptions"
    end

    test "a subscription's page lists its choices and actions" do
      sub = running
      get "/admin/subscriptions/#{sub.id}"
      assert_response :success
      assert_select "a[href='/admin/readers/#{@ann.id}/edit']", "Ann Smith"
      assert_select "a[href='/admin/orders/#{sub.order.id}']", sub.order.id.to_s
      assert_select "p", /Listing in Farm Forestry Timbers Marketplace\?\s*Yes/
      assert_select "a[href='/admin/subscriptions/#{sub.id}/edit']", "Upgrade"
      assert_select "a[href='/admin/subscriptions/#{sub.id}/renew']", "Renew this subscription"
      assert_select "a", { text: /Print receipt/i, count: 0 }
      assert_select ".unpaid", 0
    end

    test "an unpaid subscription can be cancelled or paid from its page" do
      sub = unpaid
      get "/admin/subscriptions/#{sub.id}"
      assert_select ".unpaid form[action='/admin/readers/#{@ann.id}/subscriptions/#{sub.id}/cancel'][data-turbo-confirm='Really cancel this?']"
      assert_select ".unpaid a[href='/admin/orders/#{sub.order.id}/edit']", "mark as paid"
      assert_select "a", { text: "Upgrade", count: 0 }

      post "/admin/readers/#{@ann.id}/subscriptions/#{sub.id}/cancel", headers: { "HTTP_REFERER" => "/admin/subscriptions/#{sub.id}" }
      assert_redirected_to "/admin/subscriptions/#{sub.id}"
      assert_equal @today, sub.reload.cancelled_on
    end

    test "a paid subscription can't be cancelled" do
      sub = running
      post "/admin/readers/#{@ann.id}/subscriptions/#{sub.id}/cancel"
      assert_equal "You cannot cancel a paid subscription.. only modify it", flash[:error]
      assert_nil sub.reload.cancelled_on
    end

    test "a new subscription for a reader: the form, its quote for that reader, and creating goes to the order" do
      get "/admin/readers/#{@ann.id}/subscriptions/new"
      assert_response :success
      assert_select "form.new_subscription[action='/admin/readers/#{@ann.id}/subscriptions'][method=post]"
      assert_select "span#credit_card_fee", 0
      assert_select "script", /quote_new/
      assert_includes response.body, "/admin/readers/#{@ann.id}/subscriptions/quote_new"

      # Next year's, which has a price: Ann's, with her group levies waived.
      ReaderSpecialCase.create!(reader: @ann, special_case: SpecialCase.create!(name: "No levies", free_levies: true))
      year = Term.year(@today.year + 1)
      post "/admin/readers/#{@ann.id}/subscriptions/quote_new",
           params: choices(begins_on: year.begins_on.to_s, expires_on: year.expires_on.to_s)
      expected = Pricing.new.quote(@ann.reload, MemberSubscriptions::Form.new(begins_on: year.begins_on, expires_on: year.expires_on,
                                                                              choices: { level: "large", groups: [@fft.id] }))
      assert_operator expected.total, :>, 0
      assert_not_equal Pricing.new.quote(RadiantReader::Reader.new, MemberSubscriptions::Form.new(begins_on: year.begins_on, expires_on: year.expires_on,
                                                                                                    choices: { level: "large", groups: [@fft.id] })).total,
                       expected.total, "Ann's price differs"
      assert_equal ActiveSupport::NumberHelper.number_to_currency(expected.total), response.parsed_body["price"]
      assert_equal "$0.00", response.parsed_body["credit_card_fee"]

      assert_difference -> { Subscription.count } => 1, -> { Order.count } => 1 do
        post "/admin/readers/#{@ann.id}/subscriptions", params: choices.merge(products: { "#{@book.id}_amount" => "2" })
      end
      order = Order.unscoped.order(:id).last
      assert_redirected_to "/admin/orders/#{order.id}/edit"
      assert_equal "large", order.subscription.level
      assert_equal @ann, order.subscription.reader
      assert_equal [30.0], order.order_lines.select { _1.particular.to_s.include?("Pruning guide") }.map { _1.amount.to_f }
      assert_not order.order_lines.any? { _1.particular.to_s.match?(/surcharge|card/i) }, "no card surcharge"
    end

    test "a reader with a running subscription goes to its upgrade form" do
      sub = running
      get "/admin/readers/#{@ann.id}/subscriptions/new"
      assert_redirected_to "/admin/subscriptions/#{sub.id}/edit"
    end

    test "a form with errors is shown again with them" do
      post "/admin/readers/#{@ann.id}/subscriptions", params: choices(level: "")
      assert_response :unprocessable_entity
      assert_select "form.new_subscription"
      assert_select "#errorExplanation, .errorExplanation, p", /error/i
    end

    test "upgrading: the form from today, the quote's credit from this subscription, and saving goes to the order" do
      sub = running
      get "/admin/subscriptions/#{sub.id}/edit"
      assert_response :success
      assert_select "form.edit_subscription[action='/admin/subscriptions/#{sub.id}']"
      assert_includes response.body, "/admin/subscriptions/#{sub.id}/quote_upgrade"

      post "/admin/subscriptions/#{sub.id}/quote_upgrade", params: choices
      assert_response :success
      assert_match(/\A\$\d/, response.parsed_body["credit"])
      assert_equal "$0.00", response.parsed_body["credit_card_fee"]

      put "/admin/subscriptions/#{sub.id}", params: choices
      order = Order.unscoped.order(:id).last
      assert_redirected_to "/admin/orders/#{order.id}/edit"
      assert_equal sub.id, order.old_subscription_id
      assert_equal "large", order.subscription.level
    end

    test "an unpaid subscription can't be upgraded" do
      sub = unpaid
      get "/admin/subscriptions/#{sub.id}/edit"
      assert_redirected_to "/admin/subscriptions/#{sub.id}"
      assert_equal AdminSubscriptions::NOT_PAID, flash[:error]
      put "/admin/subscriptions/#{sub.id}", params: choices
      assert_redirected_to "/admin/subscriptions/#{sub.id}"
    end

    test "renewing gives the next year's form with the same choices" do
      sub = running
      get "/admin/subscriptions/#{sub.id}/renew"
      assert_response :success
      assert_select "form.new_subscription[action='/admin/readers/#{@ann.id}/subscriptions']"
      assert_select "input[name='subscription[begins_on]'][value='#{@today.year + 1}-01-01']"
      assert_select "input[type=radio][name='subscription[level]'][value=medium][checked]"
    end

    test "the printed forms are the member's own" do
      sub = running
      admin_pages = %w[print print_renewal].map { get "/admin/subscriptions/#{sub.id}/#{_1}"; [response.status, canonical(response.body)] }
      get "/admin/logout"
      sign_in
      member_pages = ["/subscriptions/print?id=#{sub.id}", "/subscriptions/print_renewal"].map { get _1; [response.status, canonical(response.body)] }
      assert_equal 200, admin_pages.first.first
      assert_same_page admin_pages.first, member_pages.first
      assert_same_page admin_pages.last, member_pages.last
      assert_includes admin_pages.last.last, "#{@today.year + 1}"
    end

    def batch_reader(name, postcode:, email: nil, opted_out: false, paid: true, next_year: false)
      reader = RadiantReader::Reader.create!(forename: name, surname: "Grower", email: email || "#{name.downcase}@example.nz",
                                             password: "Pinewood7", password_confirmation: "Pinewood7", post_line1: "1 Road",
                                             post_city: "Rotorua", postcode: postcode.presence || "0000", disallow_renewal_mails: opted_out)
      # A reader from before postcodes were needed.
      reader.update_column(:postcode, postcode) if postcode.empty?
      [[@today.beginning_of_year, @today.end_of_year, paid]].tap { _1 << [Term.year(@today.year + 1).begins_on, Term.year(@today.year + 1).expires_on, true] if next_year }
        .each do |begins_on, expires_on, is_paid|
        sub = Subscription.new(reader:, begins_on:, expires_on:)
        sub.choices = { level: "medium" }
        sub.save!
        order = Order.new(subscription: sub)
        order.lines_from(Pricing.new.quote(reader, MemberSubscriptions::Form.new(begins_on:, expires_on:, choices: sub.choices)).lines)
        order.update!(paid_on: is_paid ? begins_on : nil, payment_method: is_paid ? "Cheque" : nil)
      end
      reader
    end

    test "the renewal batches: readers to post to, by postcode, and each batch's forms for next year" do
      Radiant::Config["membership.placeholder_email_domain"] = "trees.example.nz"
      batch_reader("Bo", postcode: "3010", email: "1234@trees.example.nz")
      batch_reader("Cy", postcode: "3010", opted_out: true)
      batch_reader("Di", postcode: "0110", opted_out: true)
      batch_reader("Ed", postcode: "", opted_out: true)
      batch_reader("Fa", postcode: "3010") # has an email address
      batch_reader("Gu", postcode: "3010", opted_out: true, next_year: true) # has paid for next year
      batch_reader("Hu", postcode: "3010", opted_out: true, paid: false)

      get "/admin/subscriptions/batches_to_print"
      assert_response :success
      assert_select "select[name=expiring_on] option[selected]", @today.end_of_year.iso8601
      assert_select "select[name=expiring_on] option", Date.new(@today.year - 1, 12, 31).iso8601
      assert_select "th.info p", /memberid@trees\.example\.nz/
      assert_equal [["No postcode", "1"], ["0110", "1"], ["3010", "2"]],
                   css_select(".subscriptions_batches tbody tr").map { |tr| tr.css("td").map { _1.text.strip } }
      assert_select "a[href=?]", "/admin/subscriptions/print_batch?expiring_on=#{@today.end_of_year.iso8601}&postcode=3010"

      get "/admin/subscriptions/print_batch", params: { expiring_on: @today.end_of_year.iso8601, postcode: "3010" }
      assert_response :success
      assert_equal 2, css_select(".page-break").size
      assert_includes response.body, "Bo Grower"
      assert_includes response.body, "Cy Grower"
      assert_not_includes response.body, "Fa Grower"
      assert_includes response.body, "January #{@today.year + 1} - December #{@today.year + 1}"
      assert_equal 1, css_select("link[href='/css/subscription-form.css']").size
      assert_not_includes response.body, I18n.t("radiant_membership_manager.print.amend"), "as the old batch, not the renewal page"
      get "/admin/subscriptions/#{Subscription.where(reader: RadiantReader::Reader.find_by(forename: "Bo")).first.id}/print_renewal"
      assert_includes response.body, I18n.t("radiant_membership_manager.print.amend")

      get "/admin/subscriptions/print_batch", params: { expiring_on: @today.end_of_year.iso8601, postcode: "" }
      assert_includes response.body, "Ed Grower"
    end

    test "without a placeholder domain, only those who opted out are posted to" do
      batch_reader("Bo", postcode: "3010", email: "1234@trees.example.nz")
      batch_reader("Cy", postcode: "3010", opted_out: true)
      get "/admin/subscriptions/batches_to_print"
      assert_select "th.info p", /Only readers that have 'disallow renewal emails' checked/
      assert_select ".subscriptions_batches tbody td", "1"
    end

    test "the renewal batches are there on the last day of the year, and the day after" do
      year = @today.year
      travel_to Time.utc(year, 12, 31, 12)
      @today = Date.current
      batch_reader("Cy", postcode: "3010", opted_out: true)
      batch_reader("Gu", postcode: "3010", opted_out: true, next_year: true)
      get "/admin/subscriptions/batches_to_print"
      assert_equal [%w[3010 1]], css_select(".subscriptions_batches tbody tr").map { |tr| tr.css("td").map { _1.text.strip } }

      travel_to Time.utc(year + 1, 1, 1, 12)
      get "/admin/subscriptions/batches_to_print", params: { expiring_on: "#{year}-12-31" }
      assert_equal [%w[3010 1]], css_select(".subscriptions_batches tbody tr").map { |tr| tr.css("td").map { _1.text.strip } }
    end

    test "a new subscription needs a reader" do
      get "/admin/subscriptions/new"
      assert_redirected_to "/admin/readers"
      assert_equal "reader_id required", flash[:error]
    end

    test "only administrators, and it's in the Readers tab" do
      get "/admin/readers"
      assert_select "a[href='/admin/subscriptions']", "Subscriptions"
      assert_select "a[href='/admin/subscriptions/batches_to_print']", "Print Subscriptions"
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      get "/admin/subscriptions"
      assert_redirected_to "/admin/pages"
    end
  end
end
