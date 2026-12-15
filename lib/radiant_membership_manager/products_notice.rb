module RadiantMembershipManager
  # The office's email when an order with shop products is paid, so they
  # can post them. Ported from NZFFA's
  # BackOfficeMailer#order_with_extra_products_paid and its view
  # (bf0b6f3). It goes to the back-office addresses in Settings, from the
  # sender, where the old one went to and from admin@nzffa.org.nz.
  #
  # products: the order's product lines (Line, kind :product), whose
  # description is the product's name.
  class ProductsNotice
    attr_reader :organisation, :order_id, :name, :membership_id, :address, :products

    # A notice is due when a paid order has product lines, as before.
    def self.due?(lines) = lines.any? { |line| line.kind == :product }

    def initialize(organisation:, order_id:, name:, membership_id:, address:, products:)
      @organisation, @order_id, @name, @membership_id, @address = organisation, order_id, name, membership_id, address
      @products = products.select { |line| line.kind == :product }
    end

    def to = organisation.back_office_emails
    def from = organisation.sender
    def subject = t(:subject)

    # The plain-text body, laid out as the old view was, with a blank line
    # before each product.
    def body
      name_line, id_line, address_line = PaymentNotice.details(organisation, name:, membership_id:, address:)
      lines = [t(:intro), "", name_line, id_line, t(:order_id, order_id:), address_line, "", t(:products)]
      lines += products.flat_map { |line| ["", "  #{t(:product, quantity: line.quantity, name: line.description)}"] }
      "#{lines.join("\n")}\n"
    end

    private

    def t(key, **values) = I18n.t("radiant_membership_manager.back_office.products_paid.#{key}", **values)
  end
end
