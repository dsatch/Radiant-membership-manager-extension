require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/admin_compared"

module RadiantMembershipManager
  # The products admin pages, compared with the old ones, and what they do.
  class AdminProductsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include AdminCompared

    setup do
      admin_sign_in
      @guide = ProductRecord.create!(name: "Pruning guide", price: 25, xero_account: "4-3010")
      @book = ProductRecord.create!(name: "Eucalypt book", price: 49.95, xero_account: "4-3020")
    end

    # "Xero account" is now "Account code", whatever the accounting system.
    def old_wording(page) = [page.first, page.last.gsub("Xero account", "Account code")]

    test "the pages match the old ones" do
      { "list" => "/admin/products", "new" => "/admin/products/new", "edit" => "/admin/products/#{@book.id}/edit" }.each do |name, path|
        new, old = both_ways { admin_sign_in; get path }
        assert_equal 200, new.first, name
        assert_same_page new, old_wording(old)
      end
    end

    test "an empty list matches the old one" do
      ProductRecord.delete_all
      @guide = @book = nil
      new, old = both_ways { admin_sign_in; get "/admin/products" }
      assert_includes new.last, "No products"
      assert_same_page new, old_wording(old)
    end

    test "a product without a name is refused, the field marked, as the old form would mark it" do
      new, old = both_ways { admin_sign_in; post "/admin/products", params: { product: { name: "", price: "5" } } }
      assert_equal 422, new.first
      assert_includes new.last, "error-with-field"
      assert_same_page new, old_wording(old)
    end

    test "the list shows each product, in the order added, with its price and account" do
      get "/admin/products"
      assert_select "#products tbody tr", 2
      assert_select "#products tbody tr:first-child td.name a[href='/admin/products/#{@guide.id}']", "Pruning guide"
      assert_select "#products tbody tr:last-child td", "$49.95"
      assert_select "a[data-turbo-method=delete][href='/admin/products/#{@book.id}']"
    end

    test "a product's page goes to its edit page" do
      get "/admin/products/#{@guide.id}"
      assert_redirected_to "/admin/products/#{@guide.id}/edit"
    end

    test "creating, changing and removing a product" do
      post "/admin/products", params: { product: { name: "Field day", price: "15.50", xero_account: "4-3030", id: 99 } }
      assert_redirected_to "/admin/products"
      day = ProductRecord.find_by!(name: "Field day")
      assert_equal [15.5, "4-3030"], [day.price.to_f, day.xero_account]
      assert_not_equal 99, day.id

      put "/admin/products/#{day.id}", params: { product: { price: "17" } }
      assert_equal 17, day.reload.price

      delete "/admin/products/#{day.id}"
      assert_not ProductRecord.exists?(day.id)
    end

    test "only administrators can manage products, and it's in the Readers tab" do
      get "/admin/readers"
      assert_select "a[href='/admin/products']", "Products"
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      get "/admin/products"
      assert_redirected_to "/admin/pages"
    end
  end
end
