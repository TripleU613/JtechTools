# frozen_string_literal: true

module ::DiscourseDualLogin
  class AdminController < ::Admin::AdminController
    include DiscourseDualLogin::RenderErrors

    requires_plugin "jtech-tools"

    before_action :rate_limit_dual_login_admin, only: %i[create destroy]

    # Works with the module off, so the tab can show what's there.
    def index
      render json: Presenter.admin_index
    end

    def create
      raise Error.new(:module_off) unless DiscourseDualLogin.enabled?

      usernames = Array(params.require(:usernames)).map(&:to_s)
      raise Discourse::InvalidParameters.new(:usernames) if usernames.size != 2

      a, b = usernames.map { |name| User.find_by_username(name) }
      raise Discourse::NotFound if a.nil? || b.nil?
      raise Error.new(:same_user) if a.id == b.id

      [a, b].each do |user|
        if (reason = Eligibility.reason(user))
          raise Error.new(:ineligible, username: user.username, reason: reason)
        end
      end

      User.transaction do
        User.where(id: [a.id, b.id].sort).order(:id).lock.pluck(:id)
        Grant.create_pair!(a, b, by: current_user)
        AuditLog.record!(
          "jtech_dual_login_grant",
          acting_user: current_user,
          target_user: a,
          first: "#{a.username} (#{a.id})",
          second: "#{b.username} (#{b.id})",
        )
      end

      render json: Presenter.admin_index
    end

    # Removal only, so it works with the module off. Ends this link and,
    # in each browser, whatever its account in use can't reach without it;
    # every other link of both accounts stays.
    def destroy
      grant = Grant.find_by(id: params[:id])
      raise Discourse::NotFound if grant.nil?
      a_id, b_id = grant.user_id, grant.partner_user_id

      User.transaction do
        User.where(id: [a_id, b_id].sort).order(:id).lock.pluck(:id)
        raise Discourse::NotFound unless Grant.pair_exists?(a_id, b_id)

        Grant.delete_pair!(a_id, b_id)
        a, b = User.where(id: [a_id, b_id]).index_by(&:id).values_at(a_id, b_id)
        AuditLog.record!(
          "jtech_dual_login_revoke",
          acting_user: current_user,
          target_user: a,
          first: "#{a&.username} (#{a_id})",
          second: "#{b&.username} (#{b_id})",
        )
      end

      # After the commit, with no locks held: each end takes its own users'
      # locks in id order. Switching across the link already stopped above,
      # since every switch checks the grant under the same users' locks.
      Ender.prune_for_users!([a_id, b_id], log: false)

      render json: Presenter.admin_index
    end

    private

    def rate_limit_dual_login_admin
      RateLimiter.new(current_user, "jtech-dual-login-admin", 30, 1.minute).performed!
    end
  end
end
