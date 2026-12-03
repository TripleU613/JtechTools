# frozen_string_literal: true

module ::Jobs
  class MemberSubdomainsRevokeUser < ::Jobs::Base
    def execute(args)
      return unless DiscourseMemberSubdomains.enabled?
      return unless SiteSetting.member_subdomains_revoke_on_suspend

      user_id = args[:user_id]
      return if user_id.blank?

      user = User.find_by(id: user_id)
      return if user && !user.suspended? && !user.silenced?

      DiscourseMemberSubdomains::Subdomain
        .where(user_id: user_id)
        .find_each do |subdomain|
          DiscourseMemberSubdomains::Manager.destroy!(subdomain: subdomain)
        rescue StandardError => e
          Rails.logger.error(
            "#{DiscourseMemberSubdomains::LOG_TAG} failed revoking #{subdomain.label} for user #{user_id}: #{e.message}",
          )
        end
    end
  end
end
