module RadiantMembershipManager
  module Admin
    # Products members can buy with a subscription, from the old
    # Admin::ProductsController: the list, new, edit and remove. For
    # administrators, as the reader's admin pages are (the old controller let
    # any signed-in user in). A product's page goes to its edit page, as
    # Radiant's did. The list isn't paged: the old one called will_paginate
    # on a list that wasn't paged.
    class ProductsController < ::Admin::ResourceController
      include RadiantReader::AdminPages

      model_class ProductRecord

      private

      # @product, params[:product] and admin_product_path, as before.
      def model_name = "Product"

      def load_models = self.models = ProductRecord.order(:id).to_a

      def permitted_resource_params = params.require(:product).permit(:name, :price, :xero_account)
    end
  end
end
