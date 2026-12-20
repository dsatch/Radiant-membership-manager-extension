module RadiantMembershipManager
  # Something members can buy with a subscription, such as a book, with its
  # price (dollars and cents) and Xero account, stored in the old products
  # table. The pricing rules take it as a Product (to_rule); the model has
  # its own name since Product is that rule's record.
  class ProductRecord < ActiveRecord::Base
    self.table_name = "products"

    validates :name, presence: true

    def to_rule = Product.new(id:, name:, price:, account_code: xero_account)
  end
end
