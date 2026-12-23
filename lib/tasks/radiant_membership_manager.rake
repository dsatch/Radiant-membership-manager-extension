# The weekly payment sync, for the site's cron job, as before
# (radiant:extensions:nzffa:synchronize_xero_payments, Sundays at 7:02):
#
#   2 7 * * 0  cd /path/to/site && bin/rails radiant_membership_manager:xero:sync_payments
#
# It marks orders paid from payments recorded in Xero since the last sync
# (see XeroInvoicing#sync_payments), and says how many it matched.
namespace :radiant_membership_manager do
  namespace :xero do
    desc "Synchronize Xero payments to mark orders completed"
    task sync_payments: :environment do
      puts "Synchronizing payments from Xero"
      sync = RadiantMembershipManager::XeroInvoicing.new.sync_payments
      puts "Matched #{sync.xero_order_syncs.size} payments to orders"
    rescue RadiantMembershipManager::XeroApi::Error => e
      abort "The payment synchronisation stopped: #{e.message}"
    end
  end
end

# The yearly renewal reminder, as before
# (radiant:extensions:nzffa:subscription_email_warnings). It's sent when
# someone runs the task, or by the site's cron job, on 14 November before:
#
#   42 0 14 11 *  cd /path/to/site && bin/rails radiant_membership_manager:renewal_reminders:send
#
# Running it twice reminds people twice, so list who would get it first.
namespace :radiant_membership_manager do
  namespace :renewal_reminders do
    desc "List who would be sent the yearly renewal reminder, without sending it"
    task list: :environment do
      due = RadiantMembershipManager::RenewalReminderRun.new.due
      due.each { |reader, sub| puts "#{reader.name || reader.preferred_name} <#{reader.email}>, subscription ends #{sub.expires_on}" }
      puts "#{due.size} to remind"
    end

    desc "Email the yearly renewal reminder to members whose subscriptions end this year"
    task send: :environment do
      result = RadiantMembershipManager::RenewalReminderRun.new.deliver { |reader| puts "Emailed subscription renewal to #{reader.email}" }
      puts "#{result.sent.size} reminded"
      abort "#{result.failed.size} couldn't be sent: #{result.failed.map { |reader, error| "#{reader.email} (#{error.message})" }.join(', ')}" if result.failed.any?
    end
  end
end
