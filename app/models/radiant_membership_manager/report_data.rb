module RadiantMembershipManager
  # The records the admin reports read, in the shapes the reports take
  # (Reports, Members, Payments, Allocations).
  module ReportData
    module_function

    def subscriber(reader)
      cases = reader.reader_special_cases.select { _1.on?(Date.current) }.map(&:special_case)
      Reports::Subscriber.new(
        id: reader.id, membership_id: reader.member_number, forename: reader.forename, surname: reader.surname,
        postal_address: reader.postal_address, post_line1: reader.post_line1, post_line2: reader.post_line2,
        post_city: reader.post_city, post_province: reader.post_province, post_country: reader.post_country,
        postcode: reader.postcode, phone: reader.phone, mobile: reader.mobile, email: reader.email,
        group_ids: reader.group_ids, fax: reader.fax, special_cases: cases.filter_map(&:code).join(" "), special_case_ids: cases.map(&:id),
        bank_account_number: reader.bank_account_number, disallow_renewal_mails: reader.disallow_renewal_mails, name: reader.name
      )
    end

    def subscription(sub, subscriber = sub.reader && subscriber(sub.reader))
      Reports::Subscription.new(
        id: sub.id, begins_on: sub.begins_on, expires_on: sub.expires_on, cancelled_on: sub.cancelled_on,
        paid_on: sub.order&.paid_on, magazine: sub.receive_magazine, copies: sub.magazine_copies || 1,
        subscriber:, group_ids: sub.chosen_group_ids
      )
    end

    # Every subscription, by id, with its reader.
    def subscriptions
      readers = {}
      Subscription.includes(:order, :group_subscriptions, reader: [:memberships, { reader_special_cases: :special_case }]).order(:id).map do |sub|
        subscription(sub, sub.reader && (readers[sub.reader_id] ||= subscriber(sub.reader)))
      end
    end

    # Every reader (Members::Member), or those given, in the reader
    # extension's order, with their subscriptions and the one active on the
    # day. magazine: to count its group among the active subscription's,
    # as re-applying the groups does.
    def members(on: Date.current, readers: nil, magazine: nil)
      subs = Subscription.includes(:order, :group_subscriptions).order(:id)
      subs = subs.where(reader_id: readers.unscope(:order).select(:id)) if readers
      subs = subs.group_by(&:reader_id)
      (readers || RadiantReader::Reader).includes(:memberships, reader_special_cases: :special_case).map do |reader|
        theirs = subs.fetch(reader.id, [])
        active = theirs.find { |s| s.active?(on) }
        Members::Member.new(
          reader: subscriber(reader),
          active_subscription: active && Members::ActiveSubscription.new(main_group_id: active.main_group_id,
                                                                          group_ids: [*active.chosen_group_ids, *magazine&.tier_for(active.magazine_tier)&.group_id]),
          subscriptions: theirs.map { |s| subscription(s, nil) }
        )
      end
    end

    def readers = RadiantReader::Reader.includes(:memberships, reader_special_cases: :special_case).map { |r| subscriber(r) }

    # Every paid order, as the payments and allocations reports take it.
    def paid_orders
      Order.unscoped.where.not(paid_on: nil).includes(:order_lines, subscription: :reader).order(:id)
    end

    def payment(order)
      Payments::Order.new(id: order.id, subscription_id: order.subscription_id, amount: order.amount, paid_on: order.paid_on,
                          payment_method: order.payment_method, membership_id: order.reader&.member_number)
    end

    def allocation(order)
      sub = order.subscription
      Allocations::Order.new(
        id: order.id, subscription_id: order.subscription_id, paid_on: order.paid_on, payment_method: order.payment_method,
        membership_id: order.reader&.member_number, subscription_begins_on: sub&.begins_on,
        subscription_expires_on: sub&.expires_on,
        lines: order.order_lines.map { |l| Allocations::Line.new(id: l.id, kind: l.kind, particular: l.particular, amount: l.amount) }
      )
    end
  end
end
