# frozen_string_literal: true

module ::Jobs
  # The backstop. Every switch re-checks everything under lock, so nothing
  # here is needed to keep a pair safe; it tidies up links nobody can use any
  # more, so the dormant tokens leave the accounts' device lists.
  class DualLoginSweep < ::Jobs::Scheduled
    every 15.minutes

    def execute(_args)
      links = DiscourseDualLogin::Link

      # While off, it only removes.
      unless DiscourseDualLogin.enabled?
        DiscourseDualLogin::Ender.end_links!(links.all.to_a, reason: "disabled")
        return
      end

      unless DiscourseDualLogin.local_logins?
        DiscourseDualLogin::Ender.end_links!(links.all.to_a, reason: "local_logins_off")
        return
      end

      # Signed out through core: nobody can reach the dormant account.
      DiscourseDualLogin::Ender.end_links!(links.where(active_token_id: nil).to_a, reason: nil)

      # The other account's session ran out, as any idle login does.
      expired = links.where.not(dormant_token_id: UserAuthToken.unexpired.select(:id))
      DiscourseDualLogin::Ender.end_links!(expired.to_a, reason: "expired")

      no_grant =
        links.where(
          "NOT EXISTS (SELECT 1 FROM jtech_dual_login_grants g
            WHERE g.user_id = jtech_dual_login_links.active_user_id
              AND g.partner_user_id = jtech_dual_login_links.dormant_user_id)",
        )
      DiscourseDualLogin::Ender.end_links!(no_grant.to_a, reason: "no_grant")

      remaining = links.all.to_a
      return if remaining.empty?

      users = User.where(id: remaining.flat_map { |l| [l.active_user_id, l.dormant_user_id] }.uniq)
      reasons = DiscourseDualLogin::Eligibility.reasons(users.to_a)
      remaining.each do |link|
        reason = reasons[link.active_user_id] || reasons[link.dormant_user_id]
        DiscourseDualLogin::Ender.end_links!([link], reason: "ineligible:#{reason}") if reason
      end
    end
  end
end
