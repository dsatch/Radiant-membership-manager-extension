require_relative "member_pages"

module RadiantMembershipManager
  # The old admin views, for comparing the new admin pages with: copied
  # from the old extension (legacy/app/views/admin), with the changes a
  # Rails 8 page needs, each listed (CHANGES), and drawn by the new
  # controllers.
  module AdminCompared
    include ComparedPages

    OLD_VIEWS = %w[products/index.html.haml products/new.html.haml products/edit.html.haml
                   products/_form_fields.html.haml subscriptions/index.html.haml subscriptions/_index_table.html.haml
                   orders/index.html.haml orders/_index_table.html.haml orders/show.html.haml orders/edit.html.haml
                   orders/_form.html.haml].freeze

    CHANGES = {
      # Rails 2's form_for wrote its own output; the model has its own name.
      "products/new.html.haml" => [["- form_for [:admin, @product] do |f|",
                                    "= form_for @product, :as => :product, :url => admin_products_path do |f|"]],
      "products/edit.html.haml" => [["- form_for [:admin, @product] do |f|",
                                     "= form_for @product, :as => :product, :url => admin_product_path(@product) do |f|"]],
      "products/index.html.haml" => [
        # Rails 8 has no script for links that delete: Radiant's admin
        # pages use Turbo's.
        ["method: 'delete', confirm: \"Are you sure you want to delete this product?\", :class => 'action'",
         ":class => 'action', :data => {:turbo_method => :delete, :turbo_confirm => \"Are you sure you want to delete this product?\"}"],
        # The old list wasn't paged, and will_paginate takes only a paged one.
        ["  = will_paginate @products\n", ""]
      ],
      "subscriptions/index.html.haml" => [
        [%r{render :partial => 'admin/subscriptions/index_table'}, "render :partial => 'radiant_membership_manager/admin/subscriptions/index_table'"],
        # The old list named the wrong list for its page links, so had none.
        # Fix (page links), decided 17 December 2026.
        ["  = will_paginate @readers", "  - if @list[:pages] > 1\n    %p.pagination\n      - (1..@list[:pages]).each do |page|\n        - if page == @list[:page]\n          %em.current= page\n        - else\n          = link_to page, admin_subscriptions_path(:page => page)"]
      ],
      "subscriptions/_index_table.html.haml" => [
        # A subscription's level, from the set-up, where Specialty Timbers'
        # had its membership type (decided 21 December 2026).
        ["%th type", "%th level"], ["%td=sub.membership_type", "%td= level_name(sub.level) if sub.level.present?"]
      ],
      "orders/index.html.haml" => [
        [%r{render :partial => 'index_table'}, "render :partial => 'radiant_membership_manager/admin/orders/index_table'"],
        # No new-order page (decided 21 December 2026).
        ["  %ul\n    %li= link_to image('plus') + \" new order\", new_admin_order_url, :class => 'action_button'\n", ""],
        # pagination_for draws nothing for a list that isn't paged.
        ["  = pagination_for(@orders)\n", ""]
      ],
      "orders/_index_table.html.haml" => [
        ["admin_order_path(order), :method => :delete, :confirm => 'This will delete the order and the subscription, proceed?')",
         "admin_order_path(order), :data => {:turbo_method => :delete, :turbo_confirm => 'This will delete the order and the subscription, proceed?'})"],
        ["order.is_deletable?", "order.deletable?"],
        # Rails 2.3's money, as AdminOrders.money gives it ($-12.50).
        ["number_to_currency(order.amount)", "RadiantMembershipManager::AdminOrders.money(order.amount)"]
      ],
      "orders/show.html.haml" => [
        # The old description: the membership type (now the level), then
        # the dates.
        ["=@order.subscription.description",
         "=[(level_name(@order.subscription.level) if @order.subscription.level.present?), \"Begins: \#{@order.subscription.begins_on}\", \"Expires: \#{@order.subscription.expires_on}\"].compact.join(', ')"],
        ["=number_to_currency @order.amount", "=RadiantMembershipManager::AdminOrders.money(@order.amount)"],
        ["=number_to_currency(line.amount)", "=RadiantMembershipManager::AdminOrders.money(line.amount)"]
      ],
      "orders/edit.html.haml" => [["=render :partial => 'form'", "=render :partial => 'radiant_membership_manager/admin/orders/form'"]],
      "orders/_form.html.haml" => [
        ["-form_for([:admin, @order]) do |f|", "= form_for @order, :as => :order, :url => admin_order_path(@order), :method => :put do |f|"],
        ["Order::PAYMENT_METHODS", "RadiantMembershipManager::OrderPayment::METHODS"],
        # Rows numbered in order: the old numbers were Ruby object ids.
        ["-@order.order_lines.each do |ol|", "-@order.order_lines.each_with_index do |ol, i|"],
        [/\#\{ol\.object_id\}/, "\#{i}"]
      ],
      # A price as entered, with the browser's checks for money.
      "products/_form_fields.html.haml" => [
        ["f.object.price, {type: \"number\", size: 4, name: \"product[price]\"}",
         "f.object.price&.to_s('F'), {type: \"number\", size: 4, name: \"product[price]\", step: \"0.01\", min: \"0\"}"]
      ]
    }.freeze

    def self.old_admin_views
      @old_admin_views ||= begin
        dir = Dir.mktmpdir("old_admin_views")
        Minitest.after_run { FileUtils.remove_entry(dir) }
        OLD_VIEWS.each do |view|
          source = File.read(File.expand_path(File.join("../../legacy/app/views/admin", view), __dir__))
          source = CHANGES.fetch(view, []).reduce(source) do |text, (from, to)|
            changed = from.is_a?(Regexp) ? text.gsub(from, to) : text.sub(from) { to }
            raise "#{view}: #{from.inspect} not found" if changed == text

            changed
          end
          path = File.join(dir, "radiant_membership_manager/admin", view)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, source)
        end
        dir
      end
    end

    def self.old_admin_controllers = [Admin::ProductsController, Admin::SubscriptionsController, Admin::OrdersController]

    # The old partial was named form_fields and given f; the new one is form.
    def with_old_views
      controllers = AdminCompared.old_admin_controllers
      saved = controllers.to_h { [_1, _1._view_paths] }
      Haml::RailsTemplate.set_options(escape_html: false)
      controllers.each { _1.prepend_view_path(AdminCompared.old_admin_views) }
      yield
    ensure
      saved&.each { |controller, paths| controller._view_paths = paths }
    end
  end
end
