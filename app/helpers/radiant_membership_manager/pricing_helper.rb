module RadiantMembershipManager
  # The prices, for the subscription's part of the reader's account page.
  # The subscription pages give their views their own.
  module PricingHelper
    def pricing = @pricing ||= Pricing.new
  end
end
