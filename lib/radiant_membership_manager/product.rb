module RadiantMembershipManager
  # Something sold once alongside a subscription, such as a book.
  Product = Data.define(:id, :name, :price, :account_code) do
    def initialize(id:, name:, price:, account_code:)
      super(id:, name:, price: RadiantMembershipManager.amount(price), account_code:)
    end
  end
end
