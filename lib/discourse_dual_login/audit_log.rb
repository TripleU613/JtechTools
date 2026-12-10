# frozen_string_literal: true

module DiscourseDualLogin
  # Core's staff action log. custom_staff entries are admin-only in core, so
  # moderators never see who is paired. Never records a password or token.
  module AuditLog
    def self.record!(type, acting_user:, target_user:, ip: nil, **details)
      UserHistory.create!(
        action: UserHistory.actions[:custom_staff],
        custom_type: type,
        acting_user_id: acting_user.id,
        target_user_id: target_user&.id,
        ip_address: ip&.to_s,
        details: details.map { |key, value| "#{key}: #{value.to_s.truncate(500)}" }.join("\n"),
      )
    end
  end
end
