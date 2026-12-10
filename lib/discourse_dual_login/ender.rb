# frozen_string_literal: true

module DiscourseDualLogin
  # Ends links. Destroying the dormant token is what ends one: the row goes
  # with it through its foreign key, and the token was the only way back into
  # that account. The account in use stays signed in.
  module Ender
    # Each link in its own short transaction (or the caller's), so a job never
    # holds many users' row locks at once. Locks users → token → link, the same
    # order as an exchange.
    def self.end_links!(links, reason:, actor: nil)
      ended = 0
      links.each do |link|
        User.transaction do
          User
            .where(id: [link.active_user_id, link.dormant_user_id].sort)
            .order(:id)
            .lock
            .pluck(:id)
          token = UserAuthToken.lock.find_by(id: link.dormant_token_id)
          current = Link.lock.find_by(id: link.id)
          next if current.nil? || current.dormant_token_id != link.dormant_token_id

          token ? token.destroy! : current.destroy!
          ended += 1

          if reason
            AuditLog.record!(
              "jtech_dual_login_end",
              acting_user: actor || Discourse.system_user,
              target_user: User.find_by(id: link.dormant_user_id),
              reason: reason,
            )
          end
        end
      end
      ended
    end

    def self.end_pair_for!(user_id, reason:)
      partner_id = Grant.partner_id(user_id)
      return 0 if partner_id.nil?

      User.transaction do
        User.where(id: [user_id, partner_id].sort).order(:id).lock.pluck(:id)
        ended = end_links!(Link.for_pair(user_id, partner_id).to_a, reason: nil)
        Grant.delete_pair!(user_id, partner_id)
        AuditLog.record!(
          "jtech_dual_login_end",
          acting_user: Discourse.system_user,
          target_user: User.find_by(id: user_id),
          reason: reason,
          partner_user_id: partner_id,
          links_ended: ended,
        )
        ended
      end
    end
  end
end
